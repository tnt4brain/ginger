# ADR-0032: inline `{% for ... if ... %}` loop filter

## Status
Accepted (2026-10-25). First of the "advisor-ranked remaining gaps"
list after ADR-0031 to be addressed (`recursive`/`loop.depth` is next,
ADR-0033, deliberately deferred — see Consequences); the other items
on that list (`test_lexnparse.py`'s remaining whitespace cases,
`{{ self.blockname() }}`, macro visibility) are untouched by this ADR.

## Context
Real Jinja's `{% for %}` accepts an optional trailing `if Test` clause
that filters the iterable *before* `loop.*` is built — ground-truthed
against upstream's `parser.py::parse_for` and `compiler.py::visit_For`
(fetched live), not assumed:

```python
def parse_for(self) -> nodes.For:
    target = self.parse_assign_target(extra_end_rules=("name:in",))
    self.stream.expect("name:in")
    iter = self.parse_tuple(with_condexpr=False, extra_end_rules=("name:recursive",))
    test = None
    if self.stream.skip_if("name:if"):
        test = self.parse_expression()
    recursive = self.stream.skip_if("name:recursive")
    ...
```

Two things fall out of this that matter for Ginger's implementation:

1. **The iterable is parsed with `with_condexpr=False`.** Ginger's
   expression grammar already supports a Python-style ternary
   (`a if b else c`, no restriction at all — see `GingerParser.pas`'s
   `ParseExpression`). Before this ADR, `ParseFor` fed the *entire*
   remainder of the header (iterable + `if test` + `recursive`, all
   together) through the unrestricted parser. For
   `{% for item in [1,2,3] if item is odd %}`, that meant the whole
   thing parsed *successfully*, silently, as one ternary iterable —
   `[1,2,3] if (item is odd) else <nothing>` — with no loop filter at
   all. `item` isn't bound yet at that point (the iterable is evaluated
   before the loop assigns its target), so the test always saw
   `item` = Undefined, was always `False`, and with no `else` branch
   the whole iterable came out Undefined — the loop rendered nothing,
   for any input, regardless of what the body says. This is a real,
   silent misparse bug, not a hypothetical one — pinned by
   `TestForLoopFilterMisparseRegressionNoLongerTreatsBareIfAsTernary`,
   which asserts the *old* behavior no longer happens.
2. **`test` is parsed by a second, independent call** —
   `self.parse_expression()`, full ternary allowed again — and
   `recursive` is checked as a single `skip_if` against whatever token
   the stream is sitting on *after* that. Both of these are
   straight-line recursive-descent: at no point does upstream need to
   *search* for the keywords "if"/"recursive" anywhere in a token
   range. This matters because "recursive" is not a reserved word
   everywhere in Jinja's grammar — it's only a structural keyword in
   this exact position, right after the test is already fully
   consumed. A design that instead pre-scanned the already-tokenized
   header for the first top-level `if` or `recursive` (the same
   technique `FindTopLevelIn`/`FindTopLevelName` already use for
   `in`/`as`/`import`) would be *wrong* here: it can't tell the
   structural `recursive` flag from a test expression that's just the
   bare identifier `recursive` (e.g. a boolean variable so named) —
   `{% for item in items if recursive %}` is unambiguous to a real
   recursive-descent parser (nothing else follows `recursive` so it's
   plainly the test, not the flag) but genuinely ambiguous to a blind
   keyword scan over the same tokens.

## Decision
Parse the header exactly the way upstream does — left to right, by
actually running the real expression parser over each piece in turn
and asking it where it stopped — rather than pre-scanning tokens for
keywords, which is only safe for `in`/`as`/`import` because those are
never themselves valid standalone expressions in this position.

`GingerParser.pas` gains:
- `ParseExpression`/`ParseTupleOrExpr` take a new `WithCondExpr:
  Boolean = True` parameter (default preserves every existing call
  site's behavior unchanged). `False` makes `ParseExpression` return
  right after `ParseOr`, without checking for a trailing `if` at all —
  the token stays unconsumed for the caller to see. A *nested* ternary
  (inside parens, a call, a list/dict literal, …) is unaffected, since
  those recurse into a fresh `ParseExpression` call that uses the
  default `True` — matches upstream, where `with_condexpr` is only
  ever threaded into the one top-level call site that needs
  restricting.
- Two new exported entry points, both partial-consumption (they do
  *not* require the whole token array to be used up, unlike
  `GingerParseExprTokens`/`ParseTop`) and both report how many tokens
  they consumed via an `out EndPos: Integer` parameter:
  `GingerParseIterableTokens` (tuple-or-expr, `WithCondExpr=False` —
  for the iterable) and `GingerParseExprTokensPartial` (single
  expression, caller-chosen `WithCondExpr` — for the `if` test).
  `TParser` gained a `CurrentPos` getter so these can report `EndPos`
  without exposing the private `Pos` field itself.

`GingerTemplateParser.pas`'s `ParseFor` now:
1. Parses the iterable via `GingerParseIterableTokens`, gets back
   `EndPos`.
2. Looks at the very next token (not a scan — literally
   `AfterIterable[0]`, since `EndPos` already points exactly there). If
   it's `if`, parses the test via `GingerParseExprTokensPartial(...,
   True, EndPos)` the same way, again just looking at the very next
   token afterward.
3. If that next token is `recursive`, fails with a clear
   `'"{% for ... recursive %}" is not yet supported'` error rather than
   silently ignoring it or letting it fall through to "unexpected
   trailing token." Otherwise, anything other than end-of-header there
   is itself a parse error (matches upstream's behavior for e.g. a
   stray `else` with no matching `if`, ground-truthed: real Jinja also
   raises `TemplateSyntaxError` for
   `{% for item in seq if item else other %}` — the second half has
   nothing to attach to).

`GingerTemplateAst.pas`'s `TGingerTplFor` gains a `Test: TGingerNode`
field (nil when absent), freed in the destructor, included in
`ToSExpr` as `(if <test>)` right after the iterable when present.

`GingerRender.pas` filters `Items` **eagerly, before any `loop.*`
state is built** — matches upstream, where the generated Python wraps
a filtering generator around the raw iterable *before* `LoopContext`
ever sees it, so `index`/`first`/`last`/`revindex`/`cycle`/etc. all
reflect the *filtered* sequence's shape, not the original one's
(ground-truthed and pinned:
`TestUpstreamForLoopFilter`'s second assertion). The filter pass binds
only the loop target(s) — via a new, shared `BindForLoopTargets`
helper, factored out of the existing per-iteration bind logic so both
call sites can't drift apart — in a dedicated scratch frame
(push/pop'd in `try/finally`, the ADR-0016 bug class), and does **not**
set `loop` at all: matches upstream's separate `test_frame`, which
never has `loop` declared as a parameter.

`recursive` itself is out of scope for this ADR (see Consequences) —
rejected with a clear error instead of parsed into a field nothing
reads yet.

## Consequences
- **One real, documented deviation from upstream, and it's deliberate,
  not an oversight:** real Jinja raises `UndefinedError` for
  `{% for item in [1,2,3] if loop.index == 0 %}`, because `loop`
  genuinely isn't bound in the test's scope and upstream's default
  `Undefined` raises on most operations. Ginger has **no** raising
  `Undefined` variant anywhere in the project at all — every other
  `Undefined` access elsewhere (attribute, item, filter argument, …)
  is already lenient (truthy=`False`, string=`''`), established long
  before this ADR. Adding a raising `Undefined` just for this one case
  would be inconsistent with the rest of the codebase and well beyond
  this ADR's scope (it would mean threading a strict/lenient mode
  through the entire evaluator). So `loop` inside the filter test is
  plain Undefined, `loop.index` is also Undefined, any comparison
  against it is `False`, and the template renders empty rather than
  raising — pinned by
  `TestForLoopFilterReferencingLoopGivesUndefinedNotUpstreamsRaise`,
  with the deviation spelled out in both the test and
  `TGingerTplFor.Test`'s own doc comment so it doesn't get rediscovered
  as a "bug" later.
- `recursive` is explicitly deferred to ADR-0033. Rejecting it now
  with a named error (rather than leaving it to misparse as "unexpected
  trailing token" or silently falling through) means a template author
  gets a clear, on-topic message today, and ADR-0033 only has to add a
  field and remove this one `Fail` call — it doesn't have to also
  retroactively fix a confusing error message.
- The `WithCondExpr` parameter threading is the only change to
  `GingerParser.pas`'s existing public behavior, and it's additive:
  every pre-existing call site (`ParseTop`, the parenthesized-grouping
  call) keeps the default `True` and is untouched. The two new
  partial-consumption entry points are purpose-built for this one
  template-layer need, same pattern as the existing
  `GingerParseExprTokens` (already purpose-built for the `in` split) —
  not a general "parse some of this" API surface.
- Tuple-unpacking targets (`{% for a, b in items if a > 1 %}`, ADR-0019)
  work with the filter for free, since the filter pass reuses
  `BindForLoopTargets` — the same function, same tuple-mismatch error —
  rather than a second, parallel binding implementation.
- **Known, narrow gap for ADR-0033 to also close, not this one:**
  upstream's `parse_tuple(..., extra_end_rules=("name:recursive",))`
  checks `extra_end_rules` only right after a comma is consumed
  (confirmed by reading `parser.py::parse_tuple`/`is_tuple_end`
  directly), so a trailing comma immediately before the bare word
  `recursive` stops the tuple there instead of parsing `recursive` as
  one more tuple item — e.g. `{% for x in 1, 2, recursive %}` is
  `iter=(1, 2), recursive=True` upstream. **`if` is not part of this
  rule at all** — ground-truthed directly: `{% for x in 1, 2, if x %}`
  raises a real upstream `TemplateSyntaxError` (not accepted as
  `iter=(1, 2), test=x`), because `extra_end_rules` only ever contains
  `"name:recursive"` — `if` is never a tuple-stopping keyword here,
  comma or no comma. `GingerParseIterableTokens`
  has no equivalent check (`AtTupleEnd` only recognizes end-of-tokens),
  so today this exact shape parses `recursive` as a third tuple item
  (an ordinary, undefined name) instead of hitting this ADR's
  `recursive`-rejection error at all — the loop would just silently run
  over `(1, 2, Undefined)`. Left open because `recursive` is rejected
  outright either way, and the distinction only matters once ADR-0033
  makes `recursive` do something real; ADR-0033 should add the same
  comma-aware check (stop the tuple when the token right after a comma
  is exactly `recursive` — not `if`) as part of implementing `recursive`
  properly, not patch this ADR after the fact.
