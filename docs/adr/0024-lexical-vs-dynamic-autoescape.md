# ADR-0024: lexical vs. dynamic autoescape (closing ADR-0023's fail-open gap)

## Status
Accepted (2026-10-25).

## Context
ADR-0023 shipped `{% autoescape %}` and `Environment.DefaultAutoescape`
on top of a single shared, mutable `Ctx.Autoescape : Boolean` - correct
for the plain case, but a macro body, a `caller()` body, a block body
(primary render or any `super()` link), and `{% include %}`/
`{% import %}` all read whatever `Ctx.Autoescape` happens to be *live
right now* instead of the mode in effect *where that body was written*.
Under `{% autoescape false %}`, that fails open: content upstream
would still escape renders raw. ADR-0023's Consequences section named
all four cases and pinned seven tests (four dangerous-direction, three
safe-direction) against the *current* behavior, with the full required
scope for this ADR already written down there.

Before writing any code, every claim in that scope was checked against
the actual upstream source (`compiler.py`/`runtime.py`, fetched fresh
via `curl`, not trusted from memory). Two assumptions formed from
memory before this check turned out wrong and were corrected before
any code was written: a first instinct that "swap one field for the
whole macro `Call`" would be enough (point 1 below - it isn't, it
breaks the macro's own filter calls), and a first instinct that the
`{% include %}`/`{% import %}` baseline could just be re-derived from
`Ctx.Autoescape`'s live value on every `GingerRenderTemplate` entry
(point 4 below - it can't, a nested include would capture the very
value the gap is about).

1. **Upstream is a two-field split, not one.** `frame.eval_ctx`
   (compile-time/lexical - what a `{{ }}`/`~` node bakes in) and
   `context.eval_ctx` (runtime/dynamic - what filters, and the
   macro/`caller()`/`super()` *return-value* Safe-wrap, read) are
   different things that happen to start equal and diverge only inside
   a `{% autoescape %}` region. `macro_def` writes
   `Macro(..., context.eval_ctx.autoescape)` - a definition-time
   snapshot - but `Macro.__call__`'s own docstring is explicit that the
   wrap decision is call-site, not definition-site: *"whether a macro
   is safe ... depends not on the escape mode when it was defined, but
   rather when it was used"* (`runtime.py`); the snapshot is only the
   fallback when no eval context reaches the call at all. A design that
   swaps a single field for a macro's whole `Call` would make the
   return-wrap decision see the *swapped* (definition-site) value
   instead of the call site's - breaking the exact case ADR-0023 pinned
   as `TestAutoescapeTagDefinedOutsideCalledInsideEscapesUnlikeUpstream`
   in the other direction. **Ginger needs two fields too**: the
   existing `Ctx.Autoescape` stays runtime/dynamic (filters, the
   macro/`caller()`/`super()` Safe-wrap, and the tag's own unconditional
   write), and a new `Ctx.LexicalAutoescape` governs only the two sites
   that correspond to upstream's `frame.eval_ctx` reads - `RenderBody`'s
   `TGingerTplOutput` case and `EvalBinary`'s `~` branch.
2. **The lexical field needs a third state, not two.** A non-literal
   `{% autoescape expr %}` marks upstream's frame `volatile`
   (`visit_EvalContextModifier`, `compiler.py:1978`), which disables
   constant-baking for everything nested inside, including a macro
   defined there - its body instead reads the live `context.eval_ctx`
   at *call* time, same as before this ADR. A tri-state
   `(laDefer, laTrue, laFalse)` captures this: a literal sets a
   concrete `laTrue`/`laFalse` (baked, independent of the call site);
   a non-literal sets `laDefer` (falls through to live
   `Ctx.Autoescape`, exactly today's ADR-0023 behavior). `laDefer` is
   also the zero value, so a `Ctx` that never sees `{% autoescape %}`
   at all behaves exactly as before this ADR, in every existing test.
3. **Blocks are wider than "child overrides ignore the base's tag".**
   `visit_Template` (`compiler.py:825-933`) creates one `EvalContext`
   per template, used as the root frame's `eval_ctx` *and* reused,
   unchanged, for every `block_<name>` frame - compiled in a second
   pass, *after* the root body (and any `ScopedEvalContextModifier`
   inside it) has already reverted. So **every** block body - a base
   template's own primary content, not only a child's override - bakes
   its `{{ }}`/`~` decisions from the template's root-level setting,
   never from whatever `{% autoescape %}` tag happens to lexically wrap
   its `{% block %}` tag. `TestNestedBlockInsideAutoescapeOverriddenThroughExtendsCallsSuper`
   (a *base* template's own autoescape-true wrapper around its own
   block) turned out to be in scope too, not just the child-override
   case ADR-0023's Consequences focused on.
4. **`{% include %}`/`{% import %}` need one outermost baseline, not a
   per-call snapshot.** `Context.__init__` (`runtime.py:176`) gives
   every template its own fresh `EvalContext` from
   `environment.autoescape(name)` - a function of (environment, name)
   alone, never of whatever the *including* template's `Ctx` state is
   at the moment the `{% include %}`/`{% import %}` tag fires. Re-deriving
   a "baseline" from `Ctx.Autoescape`'s live value on *every*
   `GingerRenderTemplate` entry (considered first) still leaks: an
   include nested inside `{% autoescape false %}` would capture
   `False` as its own baseline, exactly reproducing the gap. The
   baseline has to be captured **once**, at the outermost entry only,
   and reapplied unchanged on every nested re-entry - needing a
   dedicated depth counter, not `Ctx.LoadDepth`: `ImportModuleNamespace`
   calls `OwnerCtx.PushLoad` *before* `ModuleCtx.CopyLoadChainFrom`, so
   `ModuleCtx` would start life with `LoadDepth >= 1` even though it is,
   for its own baseline purposes, an outermost entry - a
   `LoadDepth = 0` guard would skip capturing the module's own baseline
   entirely.
5. **`visit_CallBlock` routes through `macro_body`** (`compiler.py:1345-1348`):
   a `{% call %}` site's caller body gets the identical
   `frame.inner()`-shares-`eval_ctx` treatment as a real macro, so it
   needs the exact same definition-site (here, call-tag-site) capture
   mechanism macros do - not the render-entry baseline blocks use.

One of ADR-0023's own claims, re-checked here, turned out to already
match upstream and need no fix: `GingerTextResult`'s existing use of
the live `Ctx.Autoescape` for the macro/`caller()`/`super()` return-wrap
decision (point 1 above) was already correct, and stays completely
untouched by this ADR - nothing in `TGingerMacroCallable.Call`/
`TGingerCallerCallable.Call` swaps `Ctx.Autoescape` at all, only the
new `Ctx.LexicalAutoescape`.

## Decision
Add to `TGingerContext` (`GingerContext.pas`):
- `TGingerLexicalAutoescape = (laDefer, laTrue, laFalse)` and a field
  `LexicalAutoescape` of that type - governs only `RenderBody`'s
  `TGingerTplOutput` case and `EvalBinary`'s `~` branch, via a new
  `Ctx.EffectiveAutoescape` method (`laTrue`/`laFalse` used as-is,
  `laDefer` falls through to `Ctx.Autoescape`).
- `BlockBaseline: Boolean` - what a block body (primary render or any
  `super()` link) resets `LexicalAutoescape` to, regardless of where
  its `{% block %}` tag sits.
- `OutermostBaseline: Boolean` and `RenderEntryDepth: Integer` - the
  baseline captured once, at the first `GingerRenderTemplate` call this
  `Ctx` ever makes (`RenderEntryDepth = 0`), and left alone by every
  nested one (`{% include %}`/`{% import %}`; `{% extends %}` never
  re-enters `GingerRenderTemplate` at all, so it never touches this).

`{% autoescape Expr %}` (`RenderBody`'s `TGingerTplAutoescape` case):
unconditionally writes `Ctx.Autoescape` (matching upstream's
unconditional `context.eval_ctx.autoescape = ...`), and additionally
sets `Ctx.LexicalAutoescape` to a concrete `laTrue`/`laFalse` only when
`Expr` is a literal `TGingerConst` of kind `ckBool` **and** the
pre-entry `LexicalAutoescape` was not already `laDefer` - a literal
nested inside an already-volatile region stays volatile (see
Consequences); otherwise `laDefer`. Both saved/restored in the
existing `finally`, alongside the frame pop ADR-0023 already had.

`TGingerMacroCallable`/`TGingerCallerCallable` each gain a `LexicalMode`
field, captured once at `Ctx.LexicalAutoescape`'s value at the
`{% macro %}`/`{% call %}` tag's own position (not at call time).
`Call` swaps *only* `Ctx.LexicalAutoescape` to `LexicalMode` for the
duration of rendering `Body` (and evaluating `ParamDefaults`, which are
part of the same lexical scope), restoring it afterward -
`Ctx.Autoescape` is never touched, so the return-value Safe-wrap
(`GingerTextResult`) and any filter the body calls (`join`, etc.) keep
seeing the call site's live value exactly as before this ADR.

`TGingerSuperChain.RenderCurrent` (covers both the primary block render
and every `super()` link, since both go through this one function)
resets `Ctx.LexicalAutoescape` to `Ctx.BlockBaseline` for the duration
of rendering that link's body, save/restored around the call.

`GingerRenderTemplate` captures `OutermostBaseline` from `Ctx.Autoescape`
only when `RenderEntryDepth = 0`, then - on *every* entry, nested or
not - resets `Ctx.Autoescape`, `Ctx.LexicalAutoescape` and
`Ctx.BlockBaseline` to that baseline for the duration of the call,
restoring all three (and the depth counter) in `finally`. Resetting
`Ctx.Autoescape` too, not just the lexical field, matters: an included/
imported template gets a genuinely fresh *runtime* `eval_ctx` in
upstream as well (`runtime.py:176`), so its own macro/`caller()`/
`super()` Safe-wraps and eval-ctx filters need the baseline, not the
includer's live value - otherwise a text producer inside the include
renders escaped against the (correctly reset) lexical value, comes
back not-Safe because `GingerTextResult` reads the includer's
still-live runtime value, and gets escaped a *second* time by the
includer's own surrounding `{% autoescape %}` tag. `RenderCurrent`
deliberately does *not* get this same runtime reset - upstream blocks
run on the *same* `Context` as everything else in their template, and
`BlockReference.__call__`'s own Safe-wrap reads the live
`context.eval_ctx.autoescape` (`runtime.py:388`), so `Ctx.Autoescape`
must stay live there, same as for macros and `caller()`.
`ImportModuleNamespace` seeds the fresh
`ModuleCtx.Autoescape` from `OwnerCtx.OutermostBaseline`, not
`OwnerCtx.Autoescape`'s live value - so `ModuleCtx`'s own (outermost,
for itself) `GingerRenderTemplate` call captures the *importing*
template's true baseline, not whatever `{% autoescape %}` region the
`{% import %}` tag happens to be dynamically inside.

## Implementation
- `GingerContext.pas`: `TGingerLexicalAutoescape`; `LexicalAutoescape`,
  `BlockBaseline`, `OutermostBaseline`, `RenderEntryDepth` fields;
  `EffectiveAutoescape` method.
- `GingerEval.pas`: `EvalBinary`'s `~` call site now passes
  `Ctx.EffectiveAutoescape`, not `Ctx.Autoescape`.
- `GingerRender.pas`:
  - `TGingerTplOutput` case reads `Ctx.EffectiveAutoescape`.
  - `TGingerTplAutoescape` case sets `Ctx.LexicalAutoescape` per the
    literal/volatile rule above, alongside the existing
    `Ctx.Autoescape` write.
  - `TGingerMacroCallable`/`TGingerCallerCallable`: `LexicalMode` field,
    captured at the `{% macro %}`/`{% call %}` site; swapped (lexical
    field only) around `Call`'s body.
  - `TGingerSuperChain.RenderCurrent`: resets `Ctx.LexicalAutoescape`
    (only) to `Ctx.BlockBaseline`.
  - `GingerRenderTemplate`: captures/propagates `OutermostBaseline`
    guarded by `RenderEntryDepth`; resets `Ctx.Autoescape` alongside
    the lexical field and `BlockBaseline`.
  - `ImportModuleNamespace`: seeds `ModuleCtx.Autoescape` from
    `OwnerCtx.OutermostBaseline`.

## Test strategy
Each of the seven tests ADR-0023 pinned against the pre-fix behavior
was re-derived by hand against the design above *before* running
anything, then checked against the actual test run - all seven flipped
exactly as predicted, in the predicted direction, with no other test
affected (228/228 passing, 0 unfreed heaptrc blocks, after the four
new tests below and one round of advisor-caught fixes):
- `TestAutoescapeTagClosedForMacroDefinedOutsideCalledInsideFalseRegion`,
  `TestAutoescapeTagClosedForChildBlockOverrideInsideFalseRegion`,
  `TestAutoescapeTagClosedForCallerBodyInsideFalseRegion`,
  `TestAutoescapeTagClosedForIncludeInsideFalseRegion` (renamed from
  `...FailsOpenFor...`): all four now escape, matching upstream.
- `TestNestedBlockInsideAutoescapeOverriddenThroughExtendsCallsSuper`,
  `TestIncludeInsideAutoescapeEscapes`,
  `TestAutoescapeTagDefinedOutsideCalledInsideUsesDefinitionSiteEscaping`
  (renamed from `...EscapesUnlikeUpstream`): all three now render the
  *unescaped* output, since the "escapes more than upstream" deviation
  they documented is fully closed, not just narrowed - these are no
  longer kept deviations, they're full matches.

Four new tests target the design points above that the renamed/flipped
tests don't individually discriminate:
- `TestAutoescapeIncludeResetsRuntimeTooNotJustLexical`: a first
  implementation reset only `Ctx.LexicalAutoescape` on
  `GingerRenderTemplate` entry, which double-escapes a text producer
  (macro/`caller()`/`super()`/an eval-ctx filter) inside an included
  template, since its `GingerTextResult` Safe-wrap still read the
  includer's live `Ctx.Autoescape` - a macro inside `p.txt` would
  render `&lt;b&gt;` from its own (correctly reset) lexical escaping,
  come back not-Safe, and get escaped a second time by `main.txt`'s
  surrounding `{% autoescape false %}` tag into `&amp;lt;b&amp;gt;`.
  Caught by `advisor` before commit; fixed by resetting `Ctx.Autoescape`
  in `GingerRenderTemplate` too (Decision/Implementation above).
- `TestAutoescapeJoinInFalseRegionMacroEscapesWhenCalledFromTrueContext`:
  point 1 - a macro defined inside `{% autoescape false %}` whose body
  calls `|join` must still have `join` see the call site's *live*
  `Ctx.Autoescape`, not the swapped lexical value, or a Safe/non-Safe
  mix inside the macro escapes wrong. A single-field design (swapping
  `Ctx.Autoescape` itself) fails this one.
- `TestAutoescapeNonLiteralFlagMacroUsesCallSiteNotDefinitionSite`:
  point 2 - a macro defined inside a non-literal `{% autoescape flag %}`
  (`flag` evaluates `False` at definition time) called from an
  autoescape-true region must still escape, because its captured mode
  is `laDefer`, not a baked `False`. The payload is a macro parameter
  (`{{ x }}`, a `Name` lookup), not a string literal - a `TGingerConst`
  output could in principle fold to a value independent of volatility
  the way upstream's `Const.as_const` does, which would make this
  particular template's expected output ambiguous; a `Name` always
  goes through the runtime check under a volatile frame, so only a
  `Name` output cleanly discriminates `laDefer` from a baked `laFalse`
  here.
- `TestAutoescapeImportClosedForFalseRegionWithExplicitCtxTrue`: the
  `{% import %}` counterpart to the include test above, with a
  caller-explicit `Ctx.Autoescape := True` (not `DefaultAutoescape`) so
  the baseline being exercised is unambiguously the render's own.

All three new macro/caller tests nest the call *inside* the same
`{% autoescape %}` scope that defines the macro (as a sibling statement,
one level further in) rather than after it - `{% autoescape %}` pushes
its own frame (ADR-0023, scoped like `{% with %}`), so a macro defined
inside it is unbound again the moment that scope's `PopFrame` runs,
same as any other `{% with %}`-scoped binding.

## Consequences
ADR-0023's fail-open gap is closed completely - not just the four
dangerous-direction cases, but the three "safe direction" ones too,
which turned out to be fully fixable rather than permanent, documented
deviations. Ginger's autoescape model now matches upstream Jinja's
lexical/dynamic split exactly for macros, `caller()`, blocks/`super()`,
and `{% include %}`/`{% import %}`, without needing a real compile
phase or a per-template-name environment policy - `OutermostBaseline`
plays the role of `environment.autoescape(name)` precisely because
Ginger's own `DefaultAutoescape` is a single environment-wide `Boolean`,
not a per-name callable; if a future ADR ever added per-name policy,
each level of an `{% extends %}` chain would need its own baseline
(today they correctly share one, since there is only one policy to
share).

**"Matches upstream exactly" was initially a claim resting on hand
traces against read source, not an actual rendered comparison - and
one of the hand traces missed something.** A follow-up pass (same day,
before commit) ran all 11 templates (the 7 originally-pinned tests
plus the 4 new ones) through a real `jinja2.Environment` - `E:\Python`
has a real interpreter; `pip install jinja2 markupsafe` there rather
than reasoning from source alone, next time an autoescape/filter
question is in doubt. All 11 matched the hand-traced predictions
exactly - but advisor, reviewing the design rather than any specific
trace, separately spotted a real gap the hand traces never exercised:
a *literal* `{% autoescape %}` tag nested *inside* an already-volatile
(non-literal `Expr`) one was re-baking a concrete `laTrue`/`laFalse`
instead of staying deferred. Checked against `compiler.py:1969-1981`:
`visit_EvalContextModifier` only ever sets `frame.eval_ctx.volatile =
True` for a non-constant value - nothing in that function, or anywhere
else, ever clears `volatile` back to `False` on a later *literal* tag.
Once a non-literal ancestor makes a lexical subtree volatile, it stays
volatile for everything nested inside, no matter how many literal
`{% autoescape %}` tags appear further down, until the outermost
volatile tag's own scope ends. Confirmed as a real behavioral gap (not
just a theoretical one) via the harness: with `Ctx.Autoescape` starting
`False` and
```
{% set flag = true %}{% autoescape flag %}
  {% autoescape false %}{% macro m(x) %}{{ x }}{% endmacro %}
    {% autoescape true %}{{ m("<b>") }}{% endautoescape %}
  {% endautoescape %}
{% endautoescape %}
```
the pre-fix code rendered `<b>` (baked `laFalse` at the inner literal
tag, ignoring that the outer `flag` tag had already made this subtree
volatile) where upstream, and the fixed code, both render `&lt;b&gt;`.
Fixed with one added condition in the `TGingerTplAutoescape` case:
bake a concrete value only when `Expr` is a literal **and** the
pre-entry (inherited) `LexicalAutoescape` was not already `laDefer`;
otherwise set `laDefer` regardless of whether `Expr` is itself a
literal. Pinned by
`TestAutoescapeLiteralNestedInsideVolatileStaysVolatile`. No other
test's output changed (230/230 passing, 0 unfreed blocks) - the fix
only matters for a literal tag nested inside a volatile one, a shape
no existing test exercised.

One known, narrower simplification remains, inherent to not having a
real compile phase: a child template's block *override*, when rendered
through `{% extends %}`, executes via the exact same structural walk as
the base template's `{% block %}` tag position, so there is no
separate "where the child wrote this override" lexical position to
capture - `BlockBaseline` (one baseline per render, shared by every
level of the chain) is the only baseline available, and is correct for
Ginger's single-environment-wide-default model today.
