# ADR-0041: brace-depth-aware tag closer search, and the parse-error-path leak it had been masking

## Status
Accepted (2026-10-26).

## Context
ADR-0040 found, while verbatim-porting upstream's `test_tests.py::test_in`,
that `{{ "foo" is in {"foo": 1}}}` (a dict literal's own closing `"}"`
sitting one character away from the output tag's `"}}"` closer, no
space) raised `EGingerParseError: expected "," but found ""` in Ginger,
even though real `jinja2 3.1.6` (`E:\Python`) renders it fine. That same
template also leaked memory (8 unfreed heap blocks, confirmed via
heaptrc) -- the first real parse-error-path leak logged since the
ADR-0016 class of bugs. Both were logged in ADR-0040's Consequences and
deferred here rather than fixed blind, per the user's explicit
follow-up instruction to "address all the rest parser/lexer issues too
... backing them with tests."

## Decision

### 1. `GingerLexer.pas`: brace-depth-aware closer search
`GingerLex`'s `ParseTag`/`FindCloser` used a plain `Pos(Closer, Source,
FromPos)` substring search to find a tag's closing delimiter
(`"}}"`/`"%}"`/`"#}"`). This is correct for a flat tag, but wrong the
moment the tag's *content* itself contains a nested `{`/`[`/`(`
literal whose own closing character sits immediately before the real
closer -- `FindCloser` would stop one `"}"` too early, truncating the
dict literal and leaving the parser to choke on a half-built
expression.

Fixed by giving `FindCloser` a `BraceAware: Boolean` mode: it now walks
character-by-character, tracking an aggregate nesting depth across
`(`/`[`/`{` and `)`/`]`/`}` (not a typed stack matching each pair to
its own kind -- see Consequences), and skips over string-literal
contents (honoring backslash escapes) so a closer-looking substring
inside a string is never mistaken for the real one either. The closer
match is checked *before* updating depth for the current character, so
a `"}"` that is itself closing out the last open bracket is correctly
treated as expression content, not as the first half of a `"}}"`
closer match.

`"{{"`/`"{%"` pass `BraceAware := True`. `"{#"` (comments) passes
`BraceAware := False` and keeps the old plain-substring search
unconditionally -- comment contents are raw text, never parsed as an
expression, and real Jinja's own comment lexing is not brace-aware
either (ground-truthed: `{# "#}" #}` ends the comment at the first
literal `"#}"`, leaving `'" #}'` as plain text afterward, same both
upstream and in Ginger before and after this fix).

Ground-truthed against real Jinja for every case this fix needed to
get right, each pinned by its own `TTestGingerLexer` test:
- `{{ "}}" }}` -> `'}}'` (closer-lookalike inside a string).
- `{% set x = "%}" %}` -> token value `'set x = "%}"'` (same, for
  statement tags).
- `{{ "a\"}}" }}` -> `'a"}}'` (an escaped quote must not end
  quote-tracking early, or the literal `"}}"` right after it would
  wrongly look like the real closer).
- `{{{"a":1}}}` -> the actual ADR-0040 bug, a dict literal's own `"}"`
  one character from the tag's `"}}"`.
- `{{ {"a":1}-}}` -> manual `"-"` whitespace control immediately after
  a dict literal's own closing `"}"` is still recognized correctly
  (`StripAfter` now looks at the character before the *correct* `"}}"`,
  not the dict's own `"}"`).

Mutation-confirmed: reverting `FindCloser` to the old unconditional
`Pos(...)` search reproduced the exact original failure
(`EGingerParseError: expected "," but found ""` on the verbatim
`test_in` text) and the exact original 8-block heaptrc call trace, plus
4 of the 6 new lexer tests failing with the predicted `"token count"`
mismatch. Restoring the fix returns the suite to green and 0 unfreed.

### 2. `GingerParser.pas`/`GingerTemplateParser.pas`: free partially-built AST on every production's exception path

**The ownership convention.** A function that takes a `Node: TGingerNode`
(or similar already-parsed) parameter owns it from entry and is
responsible for freeing it on its own exception path -- the caller must
never also try to free it after handing it over. Two idioms make this
mechanical and avoid double-frees across nested calls:

- **Re-root immediately.** The moment a production wraps an
  already-held value into a new node (`Filter.Node := Result; Result :=
  Filter;`), do the `Result := Filter` reassignment *before* any further
  risky call (`ExpectName`, `ParseCallArgs`, ...). A single
  `try ... except Result.Free; raise; end` wrapped around the whole
  production then always frees exactly the right thing, cascading
  through the destructor chain to whatever operand is already attached
  -- one `except`, not a different one per branch.
- **Nil on handoff.** Before passing a value you hold into a callee that
  itself follows this convention for its own parameter (e.g.
  `ParsePostfix` calling `ParseSubscript(Result)`), drop your own
  reference first (`Tmp := Result; Result := nil; Result :=
  ParseSubscript(Tmp);`). If the callee raises, it has already freed
  `Tmp` on its own exception path; the caller's `Result` is `nil`, so
  its own `except Result.Free` is a no-op, not a double free.

This replaced an initial, narrower attempt (per-branch `except
<WrapperNode>.Free; raise; end` in `ParseFilterExpr`'s three branches,
plus one-off fixes to `ParseListLiteral`/`ParseDictLiteral`/
`ParseTupleOrExpr`/`ParseCallArgs`) that only covered the arguments
parsed *after* a branch's wrapper node already existed -- a sweep test
(below) found it missed the much larger shape of the bug: anything
parsed *before* the wrapper exists (`ExpectName` for a filter/test name,
a unary operator's operand, a binary chain's right-hand side, a
tuple/list/dict's own items, `ParsePostfix`'s inline call-argument
parsing, `ParseSubscript`'s index/attribute parsing, `ParseSubscribed`'s
slice parts, and `ParseTop`'s post-parse trailing-token check) can raise
just as easily and orphan whatever was already built. Every one of
those sites across `GingerParser.pas` now follows the convention above;
`ParseUnary`'s tail (`Node := ParsePostfix(Node); if WithFilter then
Node := ParseFilterExpr(Node);`) is *deliberately* left unwrapped,
since both callees already own and free `Node` on their own exception
paths -- wrapping it there too would double-free.

`GingerTemplateParser.pas`'s `ParseBody` already had a correct
`try/except FreeTplNodes(Nodes); raise` wrapper (from the ADR-0016
leak-class fix), but it only protects nodes already appended to
`Nodes`. The `tkOutput` case creates `OutputNode :=
TGingerTplOutput.Create` and only appends it *after*
`OutputNode.Expr := GingerParseExpr(Cur.Value)` succeeds, so a malformed
`{{ ... }}` expression left `OutputNode` itself orphaned; fixed with its
own `try ... except OutputNode.Free; raise; end`. `ParseFor` had the
same re-rooting gap one level up: `Body := ParseBody(['else',
'endfor'], StopKW);` succeeds and is held in a local var, but the
*following* `ElseBody := ParseBody(['endfor'], StopKW)` call (for the
`{% else %}` branch) can itself raise -- e.g. a template truncated right
after `{% else %}`, before `{% endfor %}` -- at which point `Body` was
still just a local variable the outer `except Node.Free` could never
reach. Fixed by re-rooting `Node.Body := Body` immediately after `Body`
parses successfully, before `ElseBody` is attempted.

### Tests
Two prefix sweeps, one per parsing layer, each iterating every
character-prefix of several dense inputs through the full pipeline and
asserting it either parses successfully (freeing the result) or raises
one of the expected typed exceptions -- never anything else (an
unexpected exception, e.g. from a double free, fails the test loudly
instead of being silently swallowed):
- `TestEveryPrefixOfDenseExpressionsParsesOrRaisesCleanly`
  (`TestGingerParser.pas`) over 5 expressions, through
  `GingerParseExpr`/`ParseTop`. First run (with only the original,
  narrower per-branch-only fixes in place) measured 1011 unfreed blocks
  / 31,261 bytes -- the sweep is what found the real size of the leak;
  code reading alone had only caught the original 7 sites.
- `TestEveryPrefixOfADenseTemplateParsesOrRaisesCleanly`
  (`TestGingerTemplateParser.pas`) over one template exercising
  for/else/recursive, macro defaults, call blocks, from-import-with-alias,
  a dict/tuple-literal `set`, `with`, if/elif/else, block, autoescape,
  include, and import, plus a second, separate extends-first template
  (`{% extends %}` is a structurally distinct entry point in
  `GingerParseTemplate`) -- a path the expression sweep never reaches,
  since it only goes through `GingerParseExpr`/`ParseTop`, never
  `GingerTemplateParser.pas`'s own header parsing. Found the `ParseFor`
  leak above (6 blocks / 116 bytes) after the expression-level sweep was
  already green; the if/elif/else/block/autoescape/include/import/extends
  productions, added afterward specifically because code reading alone
  had already missed the `ParseFor` bug once, turned up nothing further.

Both sweeps are 0 unfreed with every fix in place. 6 new
`TTestGingerLexer` cases pin the brace-depth fix per-branch, listed
above, plus a 7th pinning the unterminated-string message change noted
in Consequences (33 lexer tests total).
`TestMalformedDictLiteralInsideIsTestRaisesWithoutLeaking`
(`TTestGingerRender`) keeps exercising the `PARSEDICTLITERAL` error path
now that well-formed dict-before-`}}` templates no longer reach it.
`TestUpstreamInTest` (ADR-0040) reverted to the true verbatim (no-space)
upstream text now that it parses correctly. A fifth expression,
`'a if b if c else d'`, was added to the expression sweep specifically
to pin `ParseExpression`'s condexpr loop running a second iteration
against a truncated input -- confirmed already correct (its
`ThenExpr`/`TestExpr`/`ElseExpr` locals are nil'd fresh every loop
iteration, not just once before the loop), but previously untested.

458 total tests across the suite, 0 unfreed memory blocks.

The leak's real size, tracked across the stages of this fix, in blocks
/ bytes (heaptrc's own line is `N unfreed memory blocks : M` -- N is
the block count, M right after the colon is bytes, easy to misread as
a second block count):
- 1011 / 31,261 with only the original, narrow per-branch fixes (just
  `ParseListLiteral`/`ParseDictLiteral`/`ParseTupleOrExpr`/
  `ParseCallArgs`/`ParseFilterExpr`'s three branches/`ParseBody`'s
  `OutputNode`).
- 192 / 5,744 after also fixing the binary-operator chain
  (`ParseOr`/`ParseAnd`/.../`ParsePow`), `ParseNot`, `ParseUnary`,
  `ParseExpression`'s condexpr loop, and applying the full
  re-root/nil-on-handoff convention to `ParsePostfix`, `ParseFilterExpr`,
  `ParseSubscript`, `ParseSubscribed`, and `ParsePrimary`'s `(` branch --
  every remaining trace in this run ended at `PARSETOP, line 180`.
- 0 after fixing that one last site: `ParseTop`'s trailing-token check,
  the single production the original code-reading pass missed entirely
  and which alone held every one of the 192 remaining blocks.

Mutation-confirmed, each by reverting one fix, confirming the exact
predicted leak count/bytes reappeared, then restoring and reconfirming
green:
- `ParseDictLiteral` (the original ADR-0040 site): reverting just its
  `except` (keeping `try`, dropping the two `FreeNodeArray` calls)
  reproduced exactly 3 unfreed blocks through the predicted
  `PARSEDICTLITERAL` call trace.
- `ParsePostfix` (the re-root/nil-on-handoff convention itself):
  dropping its outer `except Result.Free` reproduced 219 unfreed
  blocks / 6216 bytes on the expression sweep; restoring returns it
  to 0.
- `ParseFor`'s `Node.Body := Body` re-root: reverting it to the
  original position (after `ElseBody` is parsed) reproduced exactly
  6 unfreed blocks / 116 bytes on the template sweep, in the exact
  three call-trace shapes predicted (the orphaned `OutputNode`, its
  `TGingerNameNode` `Expr` child, and that node's `Name` string);
  restoring returns it to 0.

### 3. `GingerLexer.pas`: typed exception class
The three "unterminated tag" raises used a bare `Exception`, not a
project-specific class, unlike every other lexer/parser/eval unit in
the codebase. Fixed: added `EGingerTagLexError = class(Exception)` to
`GingerLexer.pas` and raised it instead of bare `Exception` in all
three "unterminated" sites, pinned by `TestUnterminatedOutput` now
asserting this specific class.

This class is deliberately *not* named `EGingerLexError` (the obvious
choice, matching the file's own "lexer" role) because
`GingerExprLexer.pas` already declares a class with exactly that name
for the inner expression lexer, and `GingerTemplateParser.pas`'s own
`uses` clause imports *both* units (`SysUtils, GingerLexer,
GingerExprLexer, GingerAst, GingerParser, GingerTemplateAst`). Had both
units kept the same class name, an unqualified `on E: EGingerLexError
do` anywhere in `GingerTemplateParser.pas` would silently bind to
whichever unit's declaration the compiler resolves last in that uses
list, with no compile error -- a real, live collision risk in this
codebase, not merely a hypothetical naming clash between units that
happen to never be used together.

## Consequences
- The brace-depth tracker is a single aggregate counter across all
  three bracket kinds, not a typed stack matching each `(`/`[`/`{` to
  its own `)`/`]`/`}` the way real Jinja's lexer's own
  `balancing_stack` does. This means a genuinely mismatched-bracket
  template (e.g. `{{ [1, 2) }}`) is NOT caught by the lexer the way
  upstream catches it -- ground-truthed: upstream raises
  `TemplateSyntaxError: unexpected ')'` directly from the *lexer*,
  while Ginger's lexer happily treats depth 1 as balanced regardless of
  bracket kind and hands `[1, 2)` to the *parser*, which still raises
  (a real error either way, just from a different layer with a
  different message). Not fixed here -- doing so exactly would need a
  real stack, not a counter, and no test in the suite currently depends
  on the message coming from one layer over the other.
- `{{ "abc }}` (an unterminated string literal) now raises
  `EGingerTagLexError` ("unterminated `{{`") from the tag lexer rather
  than the expression lexer's own "unterminated string literal" --
  a real, user-visible message change, since the brace-aware closer
  search never finds a real `"}}"` while still inside the open quote
  and the tag itself is reported unterminated before the expression
  lexer ever sees it. Not considered a regression (both are correct
  parse failures on genuinely malformed input). Pinned by
  `TestUnterminatedStringInsideOutputTagRaisesUnterminatedTagNotString`.
- Other parser/lexer-level feature gaps surfaced while enumerating this
  ADR's scope (`*args`/`**kwargs` call unpacking, extended string
  escapes, `{% set a, b = ... %}` tuple-target set, `{% raw %}`, the
  lone-`"\r"`-as-newline gap ADR-0037 already logged) are deliberately
  NOT part of this ADR -- they are unimplemented syntax, not broken
  behavior of syntax that already exists, and each is its own
  prerequisite-free feature addition better scoped as its own ADR later
  rather than bundled under a "fix bugs" banner. Already tracked in the
  project's own backlog notes.
