# ADR-0034: `self.blockname()`

## Status
Accepted (2026-10-25). Closes the first of the three gaps ADR-0033 left
open.

## Context
Real Jinja's `self.blockname()` calls a block's final/most-derived
override from anywhere in the resolved template -- the same chain
`super()` walks, started from the top instead of wherever a `super()`
call currently sits. Four things, each ground-truthed directly against
a real `jinja2.Environment()`, turned out to matter:

1. **Lexical, not dynamic, binding.** `self` is bound to whatever
   template *defines* the reference to it, not wherever it is
   dynamically called from -- ground-truthed with an imported macro:
   calling it from a completely different template still resolves
   `self.x()` to the *imported module's own* blocks
   (`'MAIN-AMACBASE-A'`-shaped output, not the caller's blocks). It
   also does not cross `{% include %}`: an included template's own
   `self` sees only its own blocks (`UndefinedError` when it defines
   none by that name). This is the same deviation class ADR-0014 fixed
   for `caller`/`varargs`/`kwargs`/`loop` leaking through a macro's
   otherwise-dynamic scoping.
2. **A `{% call %}` body's `self` is the call site's, not the invoked
   macro's.** Ground-truthed with an imported `wrap()` macro that
   itself calls `self.modblock()` (its own module) and also calls
   `caller()`, whose body (written at the call site, in `main.html`)
   calls `self.a()`: output `'MAIN-AMODBLOCK-MAIN-A'` -- `wrap()`'s own
   `self.modblock()` sees its module, while the `caller()` body sees
   `main`'s blocks. `TGingerCallerCallable`'s existing
   `HideFramesAbove(CallSiteDepth)` (ADR-0014) already gives this for
   free: hiding the macro's own frame (where its `UsesSelf` binding
   would live) leaves only the call site's own binding visible to
   ordinary dynamic `GetVar('self')` lookup. No change to
   `TGingerCallerCallable` was needed at all.
3. **Recursion is a real, unbounded hazard.**
   `{% block a %}{{ self.a() }}{% endblock %}` raises a bare
   `RecursionError` upstream -- the same class of hazard ADR-0011/0014's
   `PushLoad`/`MaxLoadDepth` budget already covers for macro/include/
   extends/import/recursive-for (ADR-0033) recursion.
4. **The autoescape wrap decision reads the call site's live, dynamic
   field -- not a `BlockBaseline`-pinned one.** This is upstream
   parity, already on record: `BlockReference.__call__` reads
   `context.eval_ctx.autoescape`, the live, dynamic value -- ADR-0024
   noted this exact fact for `super()`. It is *not* explained by any
   "same eval moment, so the two mechanisms are provably equivalent"
   argument -- that argument is false, and the discriminating case
   below proves it false by producing *different, observable* output
   under the two mechanisms, not just agreeing by construction.

   Ground-truthed the discriminating case directly:
   `{% macro m() %}{{ self.a() }}{% endmacro %}{% block a %}{{ "<u>" }}
   {% endblock %}` under `Ctx.Autoescape = True` (so `m`'s `LexicalMode`
   is `True`, and `BlockBaseline` is also `True`), then
   `{% autoescape false %}{{ m() }}{% endautoescape %}` -- upstream
   really does double-escape here (`'&lt;u&gt;&amp;lt;u&amp;gt;'`):
   `self.a()` renders block `a`'s content once, escaped per
   `BlockBaseline` (`'&lt;u&gt;'`), then `GingerTextResult` reads the
   *call site's* live dynamic field (`False`, since `m()` is called
   from inside the false region) and marks the result *not* Safe; `m`'s
   own `{{ self.a() }}` output site, pinned to `m`'s `LexicalMode`
   (`True`), then escapes that already-escaped text a second time.
   A `BlockBaseline`-pinned wrap (reading `BlockBaseline`, `True`,
   instead of the call site) would mark it Safe and skip the second
   escape, giving `'&lt;u&gt;&lt;u&gt;'` -- mutation-confirmed (see
   Decision's Tests section): forcing the wrap to read `Ctx.BlockBaseline`
   instead of `Ctx.Autoescape` makes exactly this test fail, along with
   `TestSelfBlockNameWrapFollowsCallSiteAutoescapeMirror` (and *only*
   those two -- `TestSelfBlockNameWrapFollowsCallSiteAutoescape`, its
   non-mirror pair, does not discriminate the two mechanisms at all:
   its call site sits inside a nested `{% autoescape false %}`, whose
   output site never escapes regardless of the Safe flag either
   mechanism would produce). A second mutation -- reading
   `Ctx.EffectiveAutoescape` *after* `RenderCurrent` restores the
   lexical pin, instead of `GingerTextResult`'s `Ctx.Autoescape` -- only
   fails the macro-call test above, confirming that one specifically
   isolates the dynamic-vs-restored-lexical distinction.

   The two existing `super()` scratch probes from this investigation
   (now `TestSuperWrapFollowsCallSiteAutoescape[Mirror]`, renamed --
   the original "FollowsBlockBaseline" name was itself the wrong
   conclusion) are not both coincidental: the Mirror one *does*
   discriminate `GingerTextResult` from a `BlockBaseline`-pinned wrap
   (same mechanism as above, one level simpler); only the non-mirror
   one doesn't, for the reason given above.

Blocks that are not `scoped` (`{% block x %}`, not `{% block x scoped %}`)
render against the live `Ctx` either way -- `self.blockname()` reuses
`TGingerSuperChain.RenderCurrent` unchanged, so it inherits whatever
scoping behavior ordinary blocks and `super()` already have (ADR-0012's
"`{% block x scoped %}` parses as a no-op -- Ginger blocks already see
current scope unconditionally" decision, not a new deviation introduced
here): a block called via `self.x()` from inside a macro or `{% for %}`
body sees that macro's parameters or that loop's `loop`/target
variables, the same as if it were reached via a plain `super()` call
from the same position.

## Decision

### `GingerRender.pas`
- A new `TGingerSelfBlockCallable` class, one instance per finalized
  override name (`BlockName`, `Overrides`, `Ctx`, `Lookup` fields,
  reusing the *same* `Overrides` array every block/macro/callable in a
  render already shares). `Call`:
  1. Raises `'Ginger: self.<name>() does not take arguments'` for any
     positional or keyword argument (ground-truthed: both
     `self.a(1,2)` and `self.a(x=3)` raise upstream).
  2. `Ctx.PushLoad('self.' + BlockName + '()')`/`PopLoad` around the
     whole call -- point 3 above.
  3. `FindBlockOverride(Overrides, BlockName, FullChain)` (always
     succeeds -- the dict is only ever built from names already known
     to have an override), then a fresh `TGingerSuperChain` at
     `Index := 0` (not `super()`'s own `Index + 1`), wrapped exactly
     the same way `RenderSuperHook` already wraps its own re-entry:
     `GingerTextResult(Chain.RenderCurrent, Ctx)` -- point 4 above.
     `TGingerSuperChain` needed no changes at all; this is its
     existing `RenderCurrent`/`BlockBaseline`-lexical-pin machinery,
     entered from a different starting index.
- A new `BuildSelfDict` function: one `TGingerSelfBlockCallable`
  (`Ctx.OwnObject`'d) per name in the finalized `Overrides`, each bound
  as an ordinary `gvCallable` dict entry (`self.blockname` is attribute
  access to a *named, distinct* callable per key -- unlike `loop`'s
  ADR-0033 dict-that-is-also-callable trick, this needed no new
  `GingerEval.pas` dispatch branch at all: `TGingerCall`'s existing
  `V.Kind = gvCallable` check already handles it).
- `GingerRenderTemplate`: `self` is (re)bound right after
  `RegisterOwnBlocks` finalizes `Overrides`, before `RenderBody` runs
  the preambles -- on **every** entry, not just the outermost
  (`Ctx.RenderEntryDepth = 0`) one, since an `{% include %}`/
  `{% import %}` re-entry needs its own fresh `self` (point 1 above).
  Saved via `Ctx.GetVar('self')` and restored in the existing `finally`
  block, the same shape as `SavedLexical`/`SavedAutoescapeEntry`/
  `SavedBlockBaseline` right beside it.
- `TGingerMacroCallable` gains `UsesSelf: Boolean` (via
  `TplNodesReferenceName(Body, 'self')`, exactly like the existing
  `UsesLoop`) and `SelfVal: TGingerValue`, both captured at definition
  time (`Ctx.GetVar('self')`, same moment `LexicalMode` is captured),
  rebound inside the macro's own frame on every call
  (`if UsesSelf then Ctx.SetVar('self', SelfVal)`) -- point 1 above.
  `TGingerCallerCallable` needed **no** equivalent field -- point 2
  above.
- `ImportModuleNamespace`: the harvested `DumpFrame(0)` dict has the
  `'self'` key filtered out before being returned as the module's
  namespace (`GingerRenderTemplate`'s own entry binds `self` into frame
  0, same frame `ModuleCtx.PushFrame` creates right before it, so
  `DumpFrame(0)` would otherwise export a spurious `ns.self`). The
  `Taken`-object `Ctx`-rebind loop gains a
  `TGingerSelfBlockCallable` branch alongside the existing
  `TGingerMacroCallable` one, for the same reason: a self-callable's
  `Ctx` field would otherwise dangle once `ModuleCtx` is freed, the
  first time anyone calls it after import.
- Missing block (`self.nope()`): falls through to `GingerEval.pas`'s
  existing generic `'Ginger: function calls are not supported yet'`
  error with **zero** extra code. `self` is a plain `gvDict`;
  `GingerDictGet` finds no `'nope'` key, `GingerCallDictMethod`
  recognizes no built-in method by that name either, and the callee
  evaluates to `GingerUndefined` (not `gvCallable`), landing on the
  same fallback every other unsupported call already uses.

### Tests (`TestGingerRender.pas`)
Renamed the two `super()` scratch probes
(`TestSuperWrapFollowsCallSiteAutoescape[Mirror]`, corrected name --
see point 4 above) and added their `self.a()` twins
(`TestSelfBlockNameWrapFollowsCallSiteAutoescape[Mirror]`), both called
from a block *other than* the one being re-entered (calling `self.a()`
from inside `a`'s own override would itself be the unbounded recursion
point 3 covers, not an autoescape-direction test). Plus: basic
same-template call; across-`{% extends %}` (called from an
unoverridden, inherited block, still resolving to the final override);
cross-block call within one template; combined with `super()` (two
independent chains, one per block, not interfering); missing block
raises; extra-argument raises (both the positional and keyword shapes,
each ground-truthed separately upstream); recursion-cap raises cleanly
(guard left in place -- not mutation-tested by removing it, which
would crash the test runner with a real stack overflow); does not
cross `{% include %}` (raises); a same-template macro's `self`
survives being called from inside an `{% include %}` (still sees its
own module's blocks, not the include's); an imported macro sees its
own module; a `{% call %}` body sees the call site, not the invoked
(possibly imported) macro; a macro call double-escaping like upstream
(`TestSelfBlockNameMacroCallDoubleEscapesLikeUpstream`, point 4
above's discriminator, mutation-confirmed both ways); an imported
module's namespace not exposing a spurious `self` key
(`TestSelfBlockNameImportNamespaceDoesNotExposeSelf`, checked by
iterating the namespace's own keys -- `ns.self is defined` alone can't
tell the filter apart from its absence, since `GingerRenderTemplate`'s
own `finally` rebinds `self` back to Undefined after `DumpFrame(0)`
already ran either way).

## Consequences
- `self.blockname()` and `super()` now share
  `TGingerSuperChain`/`GingerTextResult` entirely -- no behavioral
  divergence between them beyond the starting `Index`, by construction.
- Blocks without `scoped` see the live, dynamic `Ctx` through
  `self.blockname()` exactly as they already do through `super()` and
  plain block rendering -- an existing, documented decision (ADR-0012),
  not a new one.
- Not implemented (genuinely out of scope, no upstream gap found while
  ground-truthing this ADR): nothing.

## Corrections to ADR-0033 (ground-truthing errors caught during this
## ADR's own review, not new findings)
- **Context point 3** named the wrong discriminating case: the
  naive "inherit whatever's live at the call site" model is actually
  wrong on the **site-true/wrap-false** combination (predicting
  `'A<li>'` where the real answer is `'A&lt;li&gt;'`), not the
  site-false/wrap-true combination the prose singled out (both models
  agree there).
- **Decision's `TGingerLoopCallable` paragraph** claimed a mutation
  check "confirmed pushing [`PushLoad`] on every level instead would
  roughly double `TestMacroRecursionNearDepthCapThroughForWithFilterSucceeds`'s
  effective chain length." That mutation was never actually run, and
  that specific test uses a non-recursive `for`, so `RenderForLevel`
  never executes in it at all -- it cannot discriminate this placement
  decision one way or the other. Only the lexical-pin mutation (step 1
  of `RenderForLevel`) was actually run and confirmed.
- **"8 real upstream tests ported"** (an earlier status note, not in
  this file) overcounts: only `TestUpstreamRecursiveFor` and
  `TestUpstreamRecursiveForLookaround` are verbatim upstream ports; the
  rest of ADR-0033's tests are hand-written and ground-truthed, not
  direct ports.
