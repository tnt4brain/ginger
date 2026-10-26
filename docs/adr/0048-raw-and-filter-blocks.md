# ADR-0048: `{% raw %}` and block-form `{% filter %}`

## Status
Accepted (2026-10-26).

## Context
A gap-inventory pass over Jinja2 tag-level features (checked against
the existing `docs/adr/` listing, which had no ADR for either) found
two remaining tag-level gaps: `{% raw %}...{% endraw %}` and
block-form `{% filter Chain %}...{% endfilter %}`. Both were
ground-truthed against a real `jinja2 3.1.6` install (`E:\Python`),
reading `jinja2.lexer`/`jinja2.compiler` source directly rather than
guessing, before any Pascal was written.

## Decision

### `{% raw %}`: handled at the lexer level, not the parser
Ground-truthing `lexer.py` showed `raw` is special-cased in the
tokenizer itself, not parsed as an ordinary block tag with a body.
`GingerLexer.pas` special-cases `Trim(Inner) = 'raw'` in the main `{%`
branch: it scans character-by-character for the exact shape of an
`{% endraw %}` closer (`TryMatchEndRaw`), treating everything in
between as one literal text span -- raw does not nest, and any other
`{%...%}`-looking text before the real `endraw` is just content.

**Ground-truthed whitespace-control asymmetry**: `trim_blocks` does
**not** apply to `{% raw %}`'s own closer (its `%}` branch has no
`block_suffix_re`, unlike every other tag), but it **does** apply
normally to `{% endraw %}`'s closer. Manual `-`/`+` markers and
`lstrip_blocks` apply symmetrically to both tags' leading whitespace.
This asymmetry is implemented as-is, not smoothed over, since real
Jinja templates exercise it.

### Block-form `{% filter %}`: implicit operand via a reserved name
Ground-truthing `compiler.py`'s `visit_FilterBlock` showed the body's
rendered text becomes the filter chain's first operand, and the
filtered result is written **raw, with no finalize/escape step at
all** -- regardless of autoescape. Only expressions inside the body
go through ordinary `{{ }}` escaping, unaffected by the filter block
itself.

Rather than add a new AST node type (which would pull a
`GingerAst.pas` -> `GingerValue.pas` dependency), `TGingerTplFilterBlock`
reuses the existing `TGingerNameNode` with the name `'$filter'` --
unproducible from template source, since the lexer's identifier
grammar excludes `$` -- as the filter chain's implicit leading
operand. `GingerParser.ParseFilterChain` parses the tag header's
filter-chain syntax (dotted name, optional call args, `|`-chained
further filters -- the same grammar as a `|filter` expression
continuation) with that placeholder node pre-bound as the chain's
input.

At render time, `GingerRender.pas` renders the body first, pushes a
throwaway frame binding `'$filter'` to the rendered text (wrapped via
the existing `GingerTextResult` helper, the same Safe-marking
convention block-form `{% set %}` and macro bodies already use),
evaluates the filter chain through the existing `GingerEvalExpr`, pops
the frame, and appends the result via `GingerToDisplayString` with
**no** additional escaping -- matching the ground-truthed always-raw
behavior exactly.

`TGingerTplFilterBlock` was wired into every AST walker that
`{% with %}`/`{% autoescape %}` already participate in: block-override
registration (`RegisterOwnBlocks`), name-reference analysis
(`TplNodesReferenceName`), and duplicate-block-name detection plus
`extends`/`block` collection (`Walk`/`CollectBlocks` in
`GingerTemplateParser.pas`) -- found via a full-codebase grep for
`TGingerTplWith` usage sites, so no silent gap in any of the four.

## Verification
Ground-truthed per behavior against a real Jinja render: raw-tag
lexing (body-as-literal-text, no nesting, manual whitespace control,
the `trim_blocks` asymmetry, `lstrip_blocks` on both tags, unterminated
`raw` raising) -- 6 lexer tests. Filter-block parsing (single filter,
chained filters with call args) -- 2 template-parser tests. Filter-block
rendering (body-text-as-operand, left-to-right chaining, a filter
argument, always-raw-never-reescaped under autoescape, body expressions
still escaping normally) -- 6 render tests. 14 new tests total.

Full suite: 572 tests, 0 unfreed memory blocks.

## Consequences
- Two tag-level Jinja2 gaps are closed: `{% raw %}` and block-form
  `{% filter %}`.
- The `'$filter'` reserved-name mechanism is a reusable pattern for
  any future construct needing an implicit single operand bound from
  rendered body text, without a new AST node type.
- Still open, out of scope for this ADR: `*args`/`**kwargs` call-site
  unpacking, extended string escapes (`\xHH`/`\uXXXX`), tuple-target
  `{% set a, b = ... %}`, plain `{% print %}` (low-value, `{{ }}`
  already covers it), and `lipsum()` (backlogged indefinitely,
  non-deterministic).
