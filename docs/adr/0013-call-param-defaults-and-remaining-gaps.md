# ADR-0013: `{% call(params) %}` defaults, nested `call`, and `set`-block nested `block`

## Status
Accepted (2026-10-25)

## Context
Three small items were left open after ADR-0010/0012: `{% call(params)
%}`'s own parameters could not have default values (unlike a macro's
own parameters, ADR-0009); nested `{% call %}` (one `{% call %}` block's
body containing another) was never specifically tested, so it was
unknown whether it actually composed correctly; and `CollectBlocks`
still did not look inside `{% set %}`'s block form
(`{% set x %}...{% endset %}`) for a nested `{% block %}`, unlike every
other body-carrying node kind it now walks (ADR-0012).

## Decisions

1. **`{% call(a, b=expr) %}` -- defaults for the caller's own
   parameters.** `TGingerTplCallBlock` gains `ParamDefaults:
   TGingerNodeArray`, parallel to `ParamNames`, same convention as
   `TGingerTplMacro` (a nil entry means required). The parser
   (`ParseCallBlock`) reuses the exact same per-segment parsing
   `ParseMacro` already does (name, optionally `=` and a default
   expression). `TGingerCallerCallable.Call`'s binding becomes
   positional-fill-left-to-right then defaults-in-order, same shape as
   `TGingerMacroCallable.Call` minus the keyword-argument step (a
   `{% call %}`-invoked macro calling `caller(...)` always does so
   positionally - there's no syntax for a macro to call `caller(x=1)`
   with named arguments, so keyword binding would be dead code). A
   caller invoked with fewer positional arguments than required
   (no-default) parameters now raises clearly instead of silently
   leaving that name `gvUndefined`.
   **Correction (ADR-0014):** the "no syntax for `caller(x=1)`" claim
   above was wrong - it parses fine, and silently dropping those
   keyword args was a real bug, fixed in ADR-0014, not here.
   `ToSExpr`'s param-list format changes from a bare name list to
   `(name default)` pairs, matching `TGingerTplMacro`'s own format
   (`none` for a required parameter) - existing AST-shape tests
   (`TestSimpleCallBlock`, `TestCallBlockWithParams`) are updated to the
   new format.

2. **Nested `{% call %}` already works; now it's tested.** Each
   `{% call %}` builds its own `TGingerCallerCallable` and captures its
   own call-site frame depth independently
   (`TGingerContext.FrameDepth` at the point that specific call block
   is rendered) - nothing in the implementation assumes only one
   `{% call %}` is ever active at a time, so a `{% call %}` block whose
   own body contains another `{% call %}` was already expected to
   compose. A render test confirms it rather than leaving it merely
   assumed.

3. **`CollectBlocks` now also descends into `TGingerTplSet`'s block
   form.** The same one-line addition already made for
   `TGingerTplBlock`/`if`/`for`/`with` (ADR-0008/0012), extended to
   `TGingerTplSet.Body` (only non-nil in the `{% set x %}...{% endset
   %}` form; the inline `{% set x = expr %}` form has no `Body` to
   walk). Closes the one node kind `CollectBlocks` still skipped.

4. **Test strategy**: AST-shape tests in
   `tests/TestGingerTemplateParser.pas` for a `{% call(a, b=1) %}`
   default; render tests in `tests/TestGingerRender.pas` for a caller
   default actually taking effect, a caller missing a required
   parameter raising, nested `{% call %}` blocks, and a `{% block %}`
   nested inside a `{% set %}...{% endset %}` body made overridable
   through `{% extends %}`.

## Consequences
`{% call(params) %}` parameter binding is now at full parity with macro
parameter binding (defaults included). `CollectBlocks` now descends
into every body-carrying template node kind Ginger has - no remaining
node kind silently hides a nested `{% block %}` from an `{% extends %}`
chain.
