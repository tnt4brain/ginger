# ADR-0023: `{% autoescape %}` tag and an `Environment`-level default

## Status
Accepted (2026-10-25). The dynamic, shared-`Ctx` inheritance this ADR
keeps (Context, point 2) fails open under `{% autoescape false %}` for
macro bodies, `caller()` bodies, block/`super()` links, and
`{% include %}` - each renders under whatever `Ctx.Autoescape` is live
right now instead of the mode in effect where it was *written*, the
way upstream's compile-time model works. See Consequences for the
four pinned cases; **fixed by ADR-0024** (2026-10-25), which closes
all seven deviations named below exactly, not just the four dangerous
ones - every one of the seven pinned tests below has since been
updated to its upstream-matching output.

## Context
ADR-0021/0022 built autoescape's core mechanism but left it opt-in only
through `Ctx.Autoescape := True`, set once by the caller before any
render. Two follow-ups remained, both flagged in ADR-0021's
Consequences as natural, small, and deferred: a `{% autoescape %}`
block tag for turning escaping on/off for part of a template, and an
`Environment`-level default so a Flask-style app can set it once
instead of on every shared `Ctx`.

Two design questions needed settling before writing any code
(advisor-flagged):
1. **Does the tag need its own scope?** Checked against upstream's
   `parser.py::parse_autoescape`, which returns
   `nodes.Scope([ScopedEvalContextModifier(...)])` - yes. A `{% set %}`
   inside `{% autoescape %}` must not leak out, the same shape as
   `{% with %}`.
2. **What should `{% include %}`/`{% import %}` see?** Ginger already
   decided this in ADR-0021: `{% include %}` shares the caller's `Ctx`
   directly, so `Ctx.Autoescape` carries over for free; `{% import %}`
   copies it explicitly onto its throwaway `ModuleCtx`
   (`ImportModuleNamespace`). This ADR keeps that dynamic,
   render-time-shared-`Ctx` model rather than switching to upstream's
   per-template-name, compile-time decision (`select_autoescape`-style)
   - Ginger has no separate compile phase to hang that decision on, and
   the dynamic model is simpler to reason about for a tree-walking
   interpreter. Documented here as the deliberate deviation it is -
   **but this deviation fails open**: under `{% autoescape false %}`,
   anything that reads the live `Ctx.Autoescape` at render time rather
   than a value captured where it was written (macro bodies, `caller()`
   bodies, block/`super()` chains, `{% include %}`) can render
   *unescaped* content that upstream's compile-time model would still
   escape. See Consequences for all four pinned cases and ADR-0024.

## Decision
New `TGingerTplAutoescape` node (`Expr`, `Body`), parsed from
`{% autoescape Expr %} Body {% endautoescape %}`. `Expr` is evaluated
fresh at render time via `GingerIsTruthy` - not restricted to a
literal, which gives upstream's "volatile" case
(`{% autoescape foo %}`) for free, since Ginger never bakes escaping
decisions into a compiled form the way upstream's eval-context-aware
codegen does.

Rendering: push a frame (so a `{% set %}` inside is scoped, matching
finding #1 above), save the current `Ctx.Autoescape`, set it to the
evaluated `Expr`, render the body, then in a `finally` restore the
saved flag and pop the frame - the same push/try/restore-in-
finally/pop shape as `{% with %}`, and the same ADR-0016 bug class
guard (a raising body must not leave `Ctx.Autoescape` stuck on a `Ctx`
that may be reused).

`TGingerEnvironment` gains a `DefaultAutoescape: Boolean` property.
`RenderTemplate` saves `Ctx.Autoescape`, then sets it to
`Ctx.Autoescape or DefaultAutoescape` for the duration of the call, and
restores the saved value afterwards (same try/finally as the
render-scoped frame push ADR-0018 already added there). **The
environment's default can only turn escaping ON for that render, never
off** - a plain `Boolean` with a zero value of `False` means an unset
(default-constructed) `DefaultAutoescape` must never silently undo a
caller's own `Ctx.Autoescape := True`, the exact recipe ADR-0021
documented as how to turn escaping on at all; "environment always
wins" would mean a forgotten `Env.DefaultAutoescape := True` quietly
disables an XSS defense the caller explicitly asked for. A caller
wanting a *stronger* mode for one render (escaping on for just that
call) sets `Ctx.Autoescape` before calling `RenderTemplate`, or uses
`{% autoescape %}` inside the template itself; there's no supported
way to force escaping *off* for one call through an environment whose
`DefaultAutoescape` is `True` short of calling `GingerRenderTemplate`
directly (bypassing the environment).

The new node had to be added to every tree walker that already
handles `{% with %}` (the closest existing analogue - a scoped body
with its own frame), found by grepping every `TGingerTplWith` site:
`RenderBody`, `RegisterOwnBlocks`, `CollectBlocks`,
`CheckNoDuplicateBlockNames`'s `Walk`, `TplNodesReferenceName`, the
node's own destructor/`ToSExpr`, and the statement dispatcher/
end-keyword list in the parser. Missing one of these silently -
exactly the bug class that bit ADR-0012 (`CollectBlocks`) and ADR-0014
(`super()` through nested blocks) - is why tests specifically target
the deepest nesting each walker covers, not just the flat case: a
block nested inside `{% autoescape %}`, overridden through `extends`,
calling `super()` (exercises `RegisterOwnBlocks`/`CollectBlocks`/
`CheckNoDuplicateBlockNames`); a macro whose only `caller()` reference
sits inside an `{% autoescape %}` body (exercises
`TplNodesReferenceName`'s leak-guard wiring).

## Implementation
- `GingerTemplateAst.pas`: `TGingerTplAutoescape` (`Expr`, `Body`);
  destructor; `ToSExpr`; a branch in `TplNodesReferenceName`.
- `GingerTemplateParser.pas`: `ParseAutoescape` (mirrors `ParseWith`'s
  shape, minus the comma-separated bindings); dispatch on the
  `autoescape` keyword; `endautoescape` added to the "no matching
  opening tag" rejection list; branches in `CheckNoDuplicateBlockNames`'s
  `Walk` and in `CollectBlocks`. Not added to `ExtractPreamble` -
  `{% autoescape %}` is not top-level-preamble-eligible content any
  more than `{% with %}` is.
- `GingerRender.pas`: a branch in `RegisterOwnBlocks`; the
  `TGingerTplAutoescape` case in `RenderBody` (push/evaluate/render/
  restore-in-finally/pop, as decided above).
- `GingerLoader.pas`: `TGingerEnvironment.DefaultAutoescape: Boolean`;
  `RenderTemplate` saves/sets/restores `Ctx.Autoescape` around its
  existing render-scoped frame push.

## Test strategy
`TestAutoescapeTagVolatile`: the tag's argument is a variable, not a
literal, and the output escapes or doesn't depending on its value at
render time. `TestAutoescapeTagRestoresFlagWhenBodyRaises`: a macro
call missing a required argument raises `EGingerEvalError` from inside
the tag's body; `Ctx.Autoescape` and `Ctx.FrameDepth` are both back to
their pre-tag values afterwards (the `finally`'s two restores).

One discriminator per tree walker, each targeting the specific walker
it would catch a missing branch in rather than relying on one test to
cover all of them at once (a lesson from this same ADR's own first
draft, caught by review - see below):
- `TestNestedBlockInsideAutoescapeOverriddenThroughExtendsCallsSuper`:
  `RegisterOwnBlocks` - the wrapper sits in *base.txt*. Without this
  branch, `super()` would run off the end of the override chain.
- `TestAutoescapeWrappingAChildsOverrideIsCollectedByExtends`: `CollectBlocks`
  specifically - the wrapper sits in the *extending child's* own tree
  (which is what `CollectBlocks` actually walks; the previous test's
  base-side wrapper never reaches it). Deliberately asserts nothing
  about escaping, only that the override itself is found at all.
- `TestDuplicateBlockNameInsideAutoescapeRaises`: `CheckNoDuplicateBlockNames`'s
  `Walk` - one of the two same-named blocks sits inside the tag.
- `TestMacroInsideAutoescapeDoesNotSeeAmbientLoop` and
  `TestCallerInsideAutoescapeStillSeesLeakGuard`: `TplNodesReferenceName`
  - the macro's only `loop`/`caller` reference sits inside the tag.
  Verified by mutation: temporarily deleting the `TGingerTplAutoescape`
  branch from `TplNodesReferenceName` and rebuilding made *both* tests
  fail, not just the `loop` one - `UsesCaller`
  (`GingerRender.pas`'s macro-handling: `Macro.UsesCaller :=
  TplNodesReferenceName(Macro.Body, 'caller')`) came back `False`, so
  `caller` was never bound in the macro's frame at all (binding
  depends only on `UsesCaller`, not on whether a caller block was
  actually passed), and calling the resulting `Undefined` raised
  `EGingerEvalError`. Branch restored immediately after confirming
  both failures.
- `TestIncludeInsideAutoescapeEscapes`: confirms `{% include %}`'s
  existing "shares `Ctx` directly" design (ADR-0021) still holds
  through the tag's own frame push/pop, needing no special-casing -
  also the *safe* direction of the deviation
  `TestAutoescapeTagFailsOpenForIncludeInsideFalseRegion` below pins
  the dangerous direction of.

`TestEnvironmentDefaultAutoescapeAppliesPerRender`: the environment's
default can only turn escaping on, never off a caller's own
`Ctx.Autoescape := True`, and is restored on `Ctx` afterwards rather
than left stuck.

Seven deviation-pinning tests altogether, each asserting the
*current* output so ADR-0024's fix has a concrete, named list of
expected flips rather than a vague "some tests will change":

Four pin the **dangerous, fail-open direction** (Ginger fails to
escape where upstream would) - expected to flip to the escaped output
once ADR-0024 lands:
`TestAutoescapeTagFailsOpenForMacroDefinedOutsideCalledInsideFalseRegion`,
`TestAutoescapeTagFailsOpenForCallerBodyInsideFalseRegion`,
`TestAutoescapeTagFailsOpenForChildBlockOverrideInsideFalseRegion`,
`TestAutoescapeTagFailsOpenForIncludeInsideFalseRegion`.

Three pin the **safe direction** (Ginger escapes *more* than upstream,
never less) - expected to flip to the *unescaped* output once
ADR-0024 lands, since that fix makes Ginger match upstream's
definition-site/compile-time behavior exactly, not just "escape when
in doubt":
`TestNestedBlockInsideAutoescapeOverriddenThroughExtendsCallsSuper`,
`TestAutoescapeTagDefinedOutsideCalledInsideEscapesUnlikeUpstream`,
`TestIncludeInsideAutoescapeEscapes`.

Any *other* test failing while implementing ADR-0024 is a regression,
not progress.

`TestUpstreamAutoescapeScopedSetting` ports
`test_ext.py::TestAutoEscape.test_scoped_setting` verbatim (including
its own whitespace, compared word-by-word via the file's existing
`SplitOnWhitespace` helper, matching the upstream assertion's own
`.split() == [...]`). `TestUpstreamAutoescapeScoping` ports
`test_scoping` verbatim (no whitespace to normalize - the upstream
source itself has none between these tags); it doubles as a scoping
check, since it also prints `{% set x %}`'s value outside the tag.
`test_nonvolatile`/`test_volatile` are skipped - both depend on the
`|xmlattr` filter, which Ginger doesn't have; `TestAutoescapeTagVolatile`
above already covers "expression, not a literal" without needing it.

## Consequences
ADR-0021's two deferred items are both closed. The deviation named in
this ADR's Context (dynamic, shared-`Ctx` autoescape rather than
upstream's per-template-name compile-time decision) reaches further
than `{% include %}`/`{% import %}` alone: a macro body's own `{{ }}`
escaping, in `RenderBody`'s `TGingerTplOutput` case, always uses
whatever `Ctx.Autoescape` is active *when the macro is called*, not
whatever was active when it was *defined*. Checked against upstream's
actual compiler (`compiler.py`): a macro body compiles via
`macro_body`, which calls `frame.inner()` - and `Frame.inner()` shares
the *same* `eval_ctx` object as the enclosing frame, so a macro
textually inside `{% autoescape true %}` has its own `{{ }}` nodes
compiled with that mode baked in permanently, regardless of where the
macro is later *called* from. `Macro._invoke` (`runtime.py`) does wrap
the body's returned text as `Markup` when the *call site's*
`autoescape` is true (`if autoescape: rv = Markup(rv)` -
`_default_autoescape` is only the fallback when no eval context
reaches the call at all) - Ginger's `GingerTextResult` already matches
that half exactly. The actual deviation is narrower than "macro
escaping is call-site in Ginger, definition-site in upstream" - it's
specifically *where the body's internal `{{ }}` nodes decide whether
to escape*: definition-site (baked into compiled code) in upstream,
call-site (reading live `Ctx.Autoescape`) in Ginger. The call-time
`Markup`-wrapping of the overall return value is identical in both.

The concrete reachable case in Ginger is the reverse of "defined
inside, called outside" (that shape can't arise here at all: the tag
pushes its own frame, so a macro *defined* inside `{% autoescape %}`
is unbound again the moment `{% endautoescape %}` pops it, same as any
other `{% with %}`-scoped binding) - it's **defined outside, called
inside**:
```
{% macro m() %}{{ "<b>" }}{% endmacro %}{% autoescape true %}{{ m() }}{% endautoescape %}
```
renders `&lt;b&gt;` in Ginger (`m`'s body runs under whatever
`Ctx.Autoescape` is active at the call site, here `True`) but `<b>` in
upstream (`m`'s body was compiled outside any `{% autoescape %}` tag,
so its internal `{{ }}` escaping was fixed at `False` - the
*definition* site's mode - regardless of being called from inside one
later). Pinned by `TestAutoescapeTagDefinedOutsideCalledInsideEscapesUnlikeUpstream`.
This direction is safe (Ginger escapes *more* than upstream, never
less), so it's pinned as current behavior rather than fixed.

**The dangerous direction is the opposite one, and it is a real gap,
not just a deviation**: a macro *defined outside* any
`{% autoescape %}` tag (the ordinary case for a shared, imported
form-field macro) but *called inside* a `{% autoescape false %}`
region renders **unescaped** in Ginger, because the body's `{{ }}`
nodes read whatever `Ctx.Autoescape` is live right now - here, `False`
- while upstream's compiled body would still escape, since its
internal escaping was fixed at the *definition* site's `True` (the
page's normal, escaping-on baseline) and never un-bakes just because
the call happens to sit inside a `{% autoescape false %}` block
elsewhere on the page:
```
{% macro m(x) %}{{ x }}{% endmacro %}{% autoescape false %}{{ m("<b>") }}{% endautoescape %}
```
with `Ctx.Autoescape` already `True` before the tag (the realistic
baseline for a page that escapes by default) renders `<b>` in Ginger,
`&lt;b&gt;` in upstream. Pinned by
`TestAutoescapeTagFailsOpenForMacroDefinedOutsideCalledInsideFalseRegion`
as a **known, named gap** - fixing it (capturing `Ctx.Autoescape` at
each `{% macro %}`'s definition site and having `Call` render the body
under that captured value rather than whatever is live at the call
site) is ADR-0024, ranked first in the next advisor-priority pass:
this is an XSS-defense correctness gap, not a cosmetic difference.

`{% block %}` has the same deviation, confirmed the same way: upstream
compiles each named block as its own independent top-level function
(`visit_Template`, `compiler.py`), using `block_frame = Frame(eval_ctx)`
where `eval_ctx` is the *module-level* `EvalContext` captured once per
template (`eval_ctx = EvalContext(self.environment, self.name)`), not
whatever `frame.eval_ctx` was active at the block's lexical position -
so a block's own `{{ }}` escaping in upstream ignores any enclosing
`{% autoescape %}` tag entirely, using only the environment's
compile-time setting. Ginger has no such hoisting: a block nested
inside `{% autoescape %}` renders as part of the ordinary
`RenderBody` walk, under whatever `Ctx.Autoescape` the tag set.

The safe direction is pinned by
`TestNestedBlockInsideAutoescapeOverriddenThroughExtendsCallsSuper`
(`Base: &lt;b&gt;`, where upstream would render `Base: <b>` since the
block's compiled function ignores the base template's enclosing tag
entirely) - Ginger-specific behavior, not a parity check, kept as a
walker-correctness test (see Test strategy).

The dangerous, fail-open direction exists here too, for the same
reason as the macro case, and is the same ADR-0024 fix's
responsibility to close (record a baseline `Ctx.Autoescape` at render
entry - after the environment's default is applied - and render every
block-chain link under that one baseline, not whatever is live when
each link happens to execute): with `Env.DefaultAutoescape := True`
(the realistic escaping-on baseline) and a base template
`{% autoescape false %}{% block body %}{% endblock %}{% endautoescape %}`
whose child overrides that block with `{{ "<b>" }}`, Ginger renders
`<b>` - unescaped - because the override executes while the base's
`{% autoescape false %}` wrapper is still active on `Ctx`, while
upstream would render `&lt;b&gt;`, since the child's block function
compiles under its own module-level (escaping-on) eval context,
unaffected by anything in the base template's source. Pinned by
`TestAutoescapeTagFailsOpenForChildBlockOverrideInsideFalseRegion`.
`super()` (`TGingerSuperChain.RenderSuperHook`) fails open the same
way as blocks, for the same reason (a parent link renders under
whatever `Ctx.Autoescape` is live, not a captured baseline) - not
separately pinned here, but explicitly in scope for ADR-0024's fix,
which must cover `RenderSuperHook` alongside the block-chain rendering
path itself.

`caller()` fails open the same way as macros, confirmed the same way:
`visit_CallBlock` (`compiler.py`) compiles a `{% call %}` site's caller
body via the same `macro_body`/`frame.inner()`-shares-`eval_ctx`
mechanism a macro body uses, so its escaping is fixed where the
`{% call %}` tag itself is *written*, not where `caller()` is actually
invoked. With `Ctx.Autoescape` already `True` (the escaping-on
baseline) and
```
{% macro m() %}{% autoescape false %}{{ caller() }}{% endautoescape %}{% endmacro %}
{% call m() %}{{ "<b>" }}{% endcall %}
```
Ginger renders `<b>` (`caller()` runs inside `m`'s own
`{% autoescape false %}` region, reading that live value) where
upstream would render `&lt;b&gt;` (the caller body was compiled at the
`{% call %}` site, outside any `{% autoescape %}` tag, at the
escaping-on baseline). Pinned by
`TestAutoescapeTagFailsOpenForCallerBodyInsideFalseRegion`.

`{% include %}` fails open the same way, confirmed via
`visit_Include` (`compiler.py`): an included template renders through
`template.root_render_func`, its *own* independently-compiled root
function using that template's own per-name `eval_ctx` - entirely
unaffected by whatever `{% autoescape %}` region the `{% include %}`
tag sits inside in the including template. With
`Env.DefaultAutoescape := True` and
`{% autoescape false %}{% include "p.txt" %}{% endautoescape %}`
including a partial that is just `{{ "<b>" }}`, Ginger renders `<b>`
(the partial reads the including template's live, just-turned-off
`Ctx.Autoescape`) where upstream would render `&lt;b&gt;` (the
partial's own compiled root function never sees the including
template's `{% autoescape %}` tag at all). Pinned by
`TestAutoescapeTagFailsOpenForIncludeInsideFalseRegion` - arguably the
most realistic of the four cases, since "a trusted-HTML layout region
that includes a partial rendering user-supplied data" is an ordinary
page-composition pattern, not a contrived edge case.
`TestIncludeInsideAutoescapeEscapes` (Test strategy) pins the
*opposite*, safe direction of this same deviation: turning escaping
*on* around an include does reach it in Ginger (for free, via shared
`Ctx`) even in a case where upstream's independent per-template
compilation would not turn it on at all.

**ADR-0024's full scope**, so a later tick doesn't fix only macros and
blocks and call the class closed: each of the four bodies above needs
to render under the mode *lexically in effect where it was written*,
not whatever `Ctx.Autoescape` happens to be live when it executes.
- **Macro**: capture `Ctx.Autoescape` at the `{% macro %}` definition
  site; `Call` renders the body under the captured value, restoring
  the live one afterward (same save/set/render/restore-in-finally
  shape this ADR already uses for the tag itself).
- **`caller()`**: capture at the `{% call %}` call site, same shape.
- **Blocks, `super()` links, `{% include %}`**: these don't have a
  single "definition site" the way a macro does - they need a
  *render-entry baseline*, captured once (after the `Environment`
  default is applied, in `TGingerEnvironment.RenderTemplate`) and
  exposed on `Ctx` so `{% include %}` and a direct
  `GingerRenderTemplate` call can both reset to it rather than reading
  whatever `Ctx.Autoescape` a sibling `{% autoescape %}` region left
  behind.
- **`{% import %}`**: `ImportModuleNamespace` should copy that same
  render-entry baseline onto `ModuleCtx`, not `OwnerCtx`'s *live*
  `Ctx.Autoescape` (today's behavior, which inherits whatever
  `{% autoescape %}` state happens to be active at the `{% import %}`
  site - the same fail-open shape as everything else here).
