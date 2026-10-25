# ADR-0019: `loop.*`, tuple unpacking, per-iteration scoping, dict methods

## Status
Accepted (2026-10-25). Amended by ADR-0020 (2026-10-25).

## Context
`{% for %}` only ever bound a single loop variable, gave the loop body
no way to learn its own position (`loop.index`, `loop.first`,
`loop.last`, ...), and shared one frame across every iteration, so a
`{% set %}` inside the body leaked into the next pass instead of being
reset. Real Jinja templates lean on all three of these constantly:

- `{% for key, value in d.items() %}` - tuple unpacking plus a dict
  "method call", neither of which existed.
- `{{ loop.index }}`/`loop.first`/`loop.last`/... for numbering,
  zebra-striping, and "is this the last item" checks - the single most
  common reason real templates reach for `loop` at all.
- `loop.cycle(a, b, ...)` for alternating CSS classes row-by-row.
- `loop.previtem`/`loop.nextitem` for "show a divider between unequal
  neighbors" patterns.
- Jinja's own `test_intended_scoping_with_set` regression test: a
  `{% set %}` inside a loop body must not leak into the next iteration,
  which Ginger's single shared loop-frame got wrong.

## Decision
- `{% for a, b, c in iterable %}` now accepts one or more
  comma-separated names (`TGingerTplFor.VarNames`, replacing the old
  singular `VarName`). A single name still binds the whole item, same
  as before; two or more require each item to be a list of exactly
  that many values, raising otherwise. `loop` itself is rejected as a
  loop variable name at parse time (`{% for loop in seq %}` is a
  syntax error), matching upstream's `test_loop_unassignable`.
- Each iteration now runs in its own frame, nested inside one outer
  frame that lives for the whole loop. A `{% set %}` in the body only
  ever writes into that iteration's own frame, so it cannot survive
  into the next pass - fixing `test_intended_scoping_with_set`.
- Every iteration binds `loop` to a dict with `index`/`index0`/
  `revindex`/`revindex0`/`first`/`last`/`length`/`previtem`/`nextitem`/
  `cycle`. `previtem`/`nextitem` are `Undefined` at the respective
  boundary, meant to be read through `|default(...)` the same way
  upstream's own `test_lookaround` does. `cycle` is a callable backed
  by a small per-loop helper object; it picks
  `args[loop.index0 mod length(args)]`, matching real Jinja's own
  `LoopContext.cycle` exactly - keyed off the loop's *position*, not a
  count of how many times `cycle()` itself has been called, so two
  `cycle()` calls in the same iteration give the same value. The
  helper object still has to survive the whole loop rather than being
  recreated per-iteration, since it is the thing the `cycle` callable
  closes over; it carries no state of its own besides the current
  `index0` the "for" case writes into it each pass, and is owned by
  the loop's *outer* frame, freed when the whole loop finishes.
  Because `cycle` is bound through the same `TGingerCallableFunc`
  mechanism as macros/`super()`/`caller()`, at the time this ADR was
  written it returned rendered *text*, not the original value -
  `{{ loop.cycle(1, 2) }}` printed a string even when the cycled
  values were ints. **Amended by ADR-0020:** `TGingerCallableFunc` now
  returns a real `TGingerValue`, so `cycle` hands back the original
  value unchanged.
- `loop` is **not** bound at all in `{% else %}` - that branch never
  enters the per-iteration path, so `{{ loop }}` there is simply
  undefined (renders as nothing), matching upstream's
  `test_loop_errors`.
- Dynamic scoping (ADR-0009) means a macro called from inside a loop
  body would otherwise see that loop's ambient `loop` binding leak
  through, the same risk ADR-0014 already fixed for `caller`/
  `varargs`/`kwargs`. Unlike those three, there is no way to hand a
  macro a real `loop` of its own, so whenever a macro's body
  references `loop` at all (`TGingerMacroCallable`'s `UsesLoop`,
  computed at definition time via `TplNodesReferenceName`), it is
  unconditionally rebound to `Undefined` in the macro's own frame. A
  macro *defined* inside a loop body that reads `loop` is no
  different - it still gets `Undefined` when called, since dynamic
  scoping has no lexical closure over the loop's frame the way real
  Jinja would. A `{% call %}`'s `caller()` body is unaffected: its
  frame chain runs back to the call site, not the macro's, and
  `HideFramesAbove` only hides frames *above* that call site, so a
  loop's own frame - sitting below, where the `{% call %}` itself was
  made - and the `loop` bound in it stay visible.
- Basic dict "method calls" - `d.items()`, `d.keys()`, `d.values()`,
  `d.get(key[, default])` - are implemented as a **key-first**
  dispatch: `GingerCallDictMethod` (`GingerEval.pas`) only runs when
  `GetAttr` on the dict found no key by that name. This is a
  documented deviation from real Jinja, which checks an object's
  attributes *before* its dict keys - chosen because Ginger has no
  separate attribute-lookup mechanism for dicts at all, and a module
  namespace (an `{% import %}`'s dict of bindings) commonly holds a
  macro that happens to be named `items`; key-first means that macro
  is always reachable as `ns.items()`, never silently shadowed by the
  builtin. `items()`/`keys()`/`values()` return real `TGingerValue`
  data (lists, `items()` of 2-element pairs), not rendered text, so
  this dispatch sits in `GingerEvalExpr`'s `TGingerCall` handling
  directly, ahead of the existing `gvCallable` path - at the time this
  ADR was written, `TGingerCallableFunc` (the mechanism behind macros/
  `super()`/`caller()`) always returned rendered text by design, which
  was wrong for these. (**Amended by ADR-0020:** that's no longer true
  in general - `TGingerCallableFunc` now returns a real `TGingerValue` -
  but the key-first dict-method dispatch still has to sit outside
  `gvCallable` regardless, since a dict's methods aren't a single bound
  callable value the way a macro/`super()`/`caller()` binding is.)

## Implementation
- `TGingerTplFor.VarNames: array of string` (`GingerTemplateAst.pas`),
  replacing `VarName: string`; `ToSExpr` comma-joins the names.
- `TTplParser.ParseFor` (`GingerTemplateParser.pas`) splits the
  variable-list tokens on top-level commas via the existing
  `SplitTopLevelCommas` (already used for macro params), requiring
  each segment to be exactly one bare name and rejecting `loop`.
- `RenderBody`'s `for` case (`GingerRender.pas`): an outer
  `Ctx.PushFrame` owns a new `TGingerLoopCallable` (via
  `Ctx.OwnObject`) for `loop.cycle()`'s persistent index; each
  iteration then does its own nested `Ctx.PushFrame`, binds the loop
  variable(s) (single name, or unpacks a `gvList` item across
  `VarNames`, raising on arity mismatch or a non-list item), builds
  and binds the `loop` dict, renders the body, then pops.
- `TGingerMacroCallable.UsesLoop` mirrors `UsesCaller`; `Call` binds
  `loop` to `Undefined` whenever set, for the leak-guard reason above.
- `GingerCallDictMethod` (`GingerEval.pas`), and the `TGingerCall`
  dispatch branch that tries it (via `GingerDictGet` reporting "not an
  existing key") before falling through to `gvCallable`.

## Test strategy
Ported directly from Jinja's `tests/test_core_tags.py::TestForLoop`
(adjusted only where Ginger has no Python-iterator or `*args`-splat
equivalent to loop over): `test_context_vars` (as
`TestUpstreamForContextVars`, simplified to one plain list), `test_cycling`
(`TestUpstreamForCycling`, keeping only the literal-args half - no
splat syntax), `test_lookaround` (`TestUpstreamForLookaround`),
`test_scoped_special_var` (`TestUpstreamForScopedSpecialVar` - nested
loops' `loop.first` must not cross-leak), `test_loop_errors`'s second
half (`TestUpstreamForLoopElseHasNoLoopVar`), `test_unpacking`
(`TestUpstreamForUnpacking`), `test_intended_scoping_with_set`
(`TestUpstreamForIntendedScopingWithSet`, both of upstream's variants),
and `test_loop_unassignable`
(`TestUpstreamForLoopVarNamedLoopIsUnassignable`). `TestUpstreamForCycling`
also adds a two-calls-per-iteration case beyond upstream's own single-call
template, pinning down the `index0`-keyed (not call-count-keyed) semantics.
Two more, Ginger-specific tests cover the `loop`-leak guard:
`TestMacroCalledFromForBodyDoesNotSeeAmbientLoop` (a plainly-called macro
must get `Undefined`) and `TestCallerBodyFromInsideForBodyStillSeesLoop`
(a `{% call %}`'s `caller()` body must still see the call site's `loop`).
Two further, Ginger-specific tests cover the dict-method addition:
`TestDictItemsKeysValuesGet` and
`TestImportedMacroNamedItemsWinsOverDictItemsMethod` (the key-first
discriminator: an imported macro literally named `items` must still be
reachable as `ns.items()`, while a plain dict's `.items()` still hits
the builtin).

## Consequences
Deferred, explicitly out of scope for this ADR: recursive loops
(`{% for ... recursive %}` / `loop(...)`), the inline `for ... if ...`
filter clause, and `loop.depth`/`loop.depth0`. (`loop.changed(...)` was
deferred here too, but landed immediately afterward as part of
ADR-0020 - it needed that ADR's value-returning callables to behave
correctly, so it made more sense to ship alongside the fix than to sit
deferred a second time.) None of these are needed for the Flask-style
templating this project targets as urgently as plain iteration
numbering, tuple-unpacked `.items()` loops, and alternating-row
`loop.cycle()` were; any of them can follow as its own small ADR
without disturbing this one's shape.
