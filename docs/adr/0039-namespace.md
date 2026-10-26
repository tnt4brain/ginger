# ADR-0039: namespace() and `{% set ns.attr = value %}`

## Status
Accepted (2026-10-26).

## Context
ADR-0038 implemented `range`/`dict`/`cycler`/`joiner` from Jinja's default
global namespace and deliberately left `namespace()` out: it needs a real
mutable-*reference* value (every alias of `ns` must see the same
mutation) plus a brand-new `{% set %}` assignment-target syntax Ginger's
`ParseSet` didn't have at all (`ParseSet` only accepted a single bare
name -- confirmed by reading it). This is the one Jinja global whose
whole purpose is surviving a `{% for %}`/`{% if %}` frame pop on purpose,
via `{% set ns.attr = value %}`.

All behavior below was ground-truthed against a real `jinja2.Environment()`
(`E:\Python`) before writing any code.

## Decision

### New syntax: `{% set VarName.AttrName = Expr %}` / `{% set VarName.AttrName %}...{% endset %}`
`TGingerTplSet` gains an `AttrName: string` field (empty = the existing
plain form, byte-identical `ToSExpr`/behavior). `ParseSet`
(`GingerTemplateParser.pas`) now looks for an optional single `.AttrName`
segment after the leading name -- exactly one dot level, ground-truthed:
upstream itself rejects `{% set ns.a.b = 2 %}` as a **parse-time** error
too, so Ginger matches rather than being narrower.

### `TGingerNamespaceObject` (`GingerValue.pas`) -- the one reference value
A new `gvNamespace` kind, with a `NamespaceVal: TGingerNamespaceObject`
field holding a real class instance (forward-declared the same way
`CallableVal`'s `TMethod` chicken/egg problem was already solved).
Attributes are a parallel-array association list (`Keys`/`Vals`), same
shape as `gvDict`'s own `DictKeys`/`DictVals` -- but living on a shared
object, not copied into the value record, so every alias of `ns`
(`{% set ns2 = ns %}`, a macro parameter, a namespace attribute holding
another namespace) mutates the exact same storage. This is Ginger's
first value kind with genuine reference semantics; lists/dicts remain
copy-on-write.

Ground-truthed behavior wired into the existing per-Kind dispatch points:
- **Truthiness**: always `True`, even for an empty `namespace()` --
  unlike an empty dict. `jinja2.utils.Namespace.__mro__` is just
  `(Namespace, object)` (checked directly, not assumed) -- a plain
  class, so it gets `object`'s default truthiness, never anything keyed
  off attribute count.
- **Equality**: identity (`A.NamespaceVal = B.NamespaceVal`) --
  `namespace(a=1) == namespace(a=1)` is `False` (distinct objects, same
  content); an alias of the same object is `True`.
- **Display/repr**: `"<Namespace {'a': 1}>"`, the dict-style repr of its
  attributes inside upstream's own `Namespace.__repr__` wrapper.
- **Attribute read (`GetAttr`/`GetItem`)**: a miss renders Undefined
  (empty), same lenient shape as a dict GetAttr miss, not a raise.
  `ns['a']` falls back to the same lookup as `ns.a` -- ground-truthed:
  `Namespace` has no `__getitem__` of its own, so `Environment.getitem`
  falls back to `getattr` upstream too.
- **Self-reference**: `{% set ns.me = ns %}{{ ns }}` renders
  `"<Namespace {'me': <Namespace {...}>}>"` upstream, not a
  `RecursionError` -- Python's dict-repr detects re-entry into the same
  object. Namespace is the first Ginger value kind that can form a
  cycle (lists/dicts are copy-on-write, so they can't alias themselves
  this way). A unit-level `NamespaceDisplayStack` in `GingerValue.pas`
  tracks which `TGingerNamespaceObject`s `GingerToDisplayString` is
  currently inside, printing `"{...}"` on re-entry instead of recursing
  without bound.

### `namespace([mapping, ]**kwargs)` (`GingerGlobals.pas`)
A sixth method on the existing `TGingerGlobalBinder`, mirroring `dict()`'s
merge order (an optional single positional mapping, then kwargs; kwargs
win on a key collision).

### Rendering `{% set ns.attr = ... %}` (`GingerRender.pas`)
When `AttrName <> ''`, the target name is resolved via `Ctx.GetVar` (not
the globals fallback) and must already be `gvNamespace` -- ground-truthed:
assigning an attribute on a non-namespace value, or an unbound name,
raises `TemplateRuntimeError("cannot assign attribute on non-namespace
object")` at **render** time upstream (the target can't be known to be
wrong until it's actually evaluated), not parse time. On success,
`NamespaceVal.SetAttr` mutates the shared object directly -- this mutation
is NOT a new binding in whatever frame the `{% set %}` runs in, so,
ground-truthed, it is NOT scoped by `{% with %}` the way a plain
`{% set %}` would be: the mutation persists after `{% endwith %}`.

### Lifetime: `Ctx.OwnObjectAtRoot` and `RenderRootFrame`
`namespace()`'s whole point is outliving the frame it was created in, so
tying its lifetime to "whatever frame is innermost when the global is
resolved" (ADR-0038's `Ctx.OwnObject`) is wrong by construction: any
`cycler()`/`joiner()`/`namespace()` object assigned onto an outer
namespace's attribute from inside a shorter-lived `{% for %}`/`{% with %}`
body (or passed into a macro and assigned there) would dangle the moment
that body's frame pops.

`GingerGlobals.pas`'s `TGingerGlobalBinder` is now owned via a new
`Ctx.OwnObjectAtRoot`, which owns into `Ctx.RenderRootFrame` -- the frame
the **outermost** caller of `GingerRenderTemplate` for this render
actually pushed (captured once, when `RenderEntryDepth` transitions from
0, as `Ctx.FrameDepth - 1`, clamped to 0 for a brand-new `ModuleCtx` that
hasn't pushed any frame yet). This is deliberately **not** frame 0
unconditionally: a caller that does `Ctx.SetVar(...)` (populating context
variables, the common real-usage shape) before calling
`TGingerEnvironment.RenderTemplate` has already auto-pushed a persistent
frame 0 of its own, and every render's Binders piling up there instead of
on the render's own scoped frame would be a real regression for a
long-lived, reused `Ctx` (ADR-0016's stated case).

`ImportModuleNamespace`'s harvest loop (`GingerRender.pas`) now re-owns
every object it takes from a finished `ModuleCtx` via
`OwnerCtx.OwnObjectAtRoot` too, not `OwnerCtx.OwnObject` -- an
`{% import %}`/`{% from import %}` reached from inside a `{% for %}`/
`{% with %}` body can re-export a module-level cycler/joiner/namespace
Binder that then gets assigned onto something outliving that body,
exactly the same hazard the direct-creation path had. This is applied to
every harvested object, not just Binders -- as a side effect, it also
closes ADR-0009's own "macro defined inside a for-loop" lifetime gap for
an *imported* macro, at no cost a real template would notice.

## Tests
All in `TestGingerRender.pas`, 27 new cases (385 -> 412):
- Core semantics: survives a `{% for %}` frame pop (the canonical idiom),
  setting a new attribute not given at construction, reading an unset
  attribute (Undefined), accumulating across nested `{% for %}`s,
  block-form `{% set ns.attr %}...{% endset %}`, two independent
  namespace instances, nested-attribute-target (`ns.a.b = x`) as a
  parse-time error (asserted via `GingerParseTemplate` directly, not
  `RenderOf`, so it actually pins the raise to parse time), setting an
  attribute on a non-namespace value or an unbound name raising at
  render time, `{% with %}` NOT scoping the mutation, the positional-
  mapping constructor form, an RHS self-reference (`ns.x = ns.x + 1`),
  truthiness (always `True`, even empty), identity-based equality, the
  repr format, `ns['a']` falling back to attribute access, a macro
  mutating a namespace passed in as an argument (visible after the call
  returns -- reference, not copy-in/copy-out, semantics), and a
  namespace exported through `{% import %}` surviving its `ModuleCtx`
  being freed.
- **Lifetime-escape, 4 cases, each advisor-caught before this shipped**
  (see Consequences below): a namespace created inside a `{% for %}`
  body and assigned onto an outer namespace's attribute; a `cycler()`
  assigned the same way through `{% with %}`; a `cycler()` re-exported
  through `{% from import %}` from inside a `{% for %}` body and
  assigned the same way; a `cycler()` passed into a macro and assigned
  onto a namespace there (built at the call site, during argument
  evaluation -- this does not exercise a global resolved *inside* a
  macro's own body).
- **Macro-body creation, 3 cases**, added after the lifetime-escape
  tests above were found to only cover a global resolved at the macro's
  call site, not inside the callee: a `cycler()` created inline inside
  a macro body and assigned onto a namespace, surviving the macro's
  return; the same via an *imported* macro; and the same again with a
  caller-persistent frame 0 (`Ctx.SetVar` before rendering), to confirm
  `caller()`'s `HideFramesAbove` mechanism (the only place in the
  codebase that hides frames, used solely for `{% call %}`) can never
  hide `RenderRootFrame` -- confirmed both by reading `HideFramesAbove`'s
  one call site and by these tests passing.
- A Binder-accumulation regression test discriminating the
  `RenderRootFrame` fix from the simpler (wrong) "always frame 0" fix --
  `Ctx.SetVar` before rendering, then asserting `Ctx.TakeOwnedObjects(0)`
  comes back empty after the render.
- A self-referential-namespace repr test (`{% set ns.me = ns %}`),
  pinning the `NamespaceDisplayStack` re-entry guard.
- **Mutation-confirmed, three times**: reverting `Ctx.OwnObjectAtRoot`
  back to `Ctx.OwnObject` in `GingerLookupGlobal` reproduced
  `EAccessViolation` in exactly the two direct-creation lifetime-escape
  tests, as predicted; reverting `RenderRootFrame`'s resolution back to
  a hardcoded frame 0 reproduced the Binder-accumulation regression
  test's failure (`expected: <0> but was: <1>`), as predicted; reverting
  `ImportModuleNamespace`'s re-own step back to `OwnerCtx.OwnObject`
  reproduced `EAccessViolation` in `NEXTFN` (GingerGlobals.pas:107) in
  `TestImportedCyclerAssignedOntoNamespaceSurvivesImportingForFramePopping`,
  as predicted. All three were restored and the full suite re-confirmed
  green afterward.
- Full suite: 412 tests, 0 unfreed memory blocks.

## Consequences
- `namespace()` now works for the idioms real templates actually use it
  for: accumulating a value across a `{% for %}` loop, and the
  mutable-reference-parameter pattern through a macro call.
- **ADR-0038's documented lifetime deviation is now stricter than it
  needs to be, and partially superseded**: ADR-0038 said a
  cycler/joiner bound inside a loop is freed when that loop's own frame
  pops, matching the already-accepted macro-in-a-loop deviation
  (ADR-0009). That is no longer true for any global resolved through
  `GingerLookupGlobal` -- `range`/`dict`/`cycler`/`joiner`/`namespace`
  Binders, and (via the `ImportModuleNamespace` fix above) anything
  re-exported through an import, now live for the whole render
  regardless of which frame created them.
- **Three escape paths found and fixed by advisor review across two
  rounds, not by any test that existed at the time**:
  1. The first fix (`Ctx.OwnObjectAtRoot` hardcoded to frame 0) closed
     the direct-creation case (a cycler/namespace created inside a
     `{% for %}`/`{% with %}` body and assigned onto an outer
     namespace) but assumed frame 0 is always the render's own root
     frame -- true only when the `Ctx` had no frames of its own before
     the render started. A caller doing `Ctx.SetVar(...)` first (the
     common real-usage shape) auto-pushes a persistent frame 0, which
     would otherwise make every render's Binders accumulate there
     forever. Fixed with `RenderRootFrame`, captured once per outermost
     `GingerRenderTemplate` entry.
  2. `ImportModuleNamespace`'s re-own step still used
     `OwnerCtx.OwnObject` (the current frame) even after the direct-
     creation fix, so a cycler re-exported through `{% import %}`/
     `{% from import %}` from inside a `{% for %}`/`{% with %}` body
     still dangled. Fixed by switching that re-own to
     `OwnerCtx.OwnObjectAtRoot` too.
  3. A self-referential namespace's repr (`{% set ns.me = ns %}{{ ns }}`)
     would have recursed without bound in `GingerToDisplayString` --
     closed by `NamespaceDisplayStack`'s re-entry guard before it ever
     shipped as a bug, caught during the same review pass as (1)/(2).
- **Residual lifetime hazard, same class as ADR-0009's accepted
  deviation, not fixed here**: `Ctx.OwnObject` (the current-frame
  owner, not `OwnObjectAtRoot`) is still used directly for a macro
  defined inline (not through `{% import %}`), `{% call %}`'s
  `CallerObj`, a `{% for %}` loop's own `cycle()`/`changed()` callable
  object, and `BuildSelfDict`'s per-override `self` callable. Any of
  these assigned onto a namespace attribute from a shorter-lived frame
  than its own creating one would dangle the same way the fixed cases
  did -- narrow (none of these four object kinds is a realistic
  template's idea of a value worth stashing on a namespace the way a
  cycler or another namespace is), logged here rather than fixed, same
  tradeoff ADR-0009 already made for macros.
- **Cost**: every *name resolution* of a global now allocates a Binder
  that lives until the whole render ends, not until its creating frame
  pops -- `{% for row in rows %}{% for i in range(3) %}` over a large
  `rows` keeps every one of those Binders alive simultaneously. An
  acceptable, deliberate over-approximation of Python's real "lives
  while referenced" lifetime, not a tightened one.
- **New thread-safety constraint**: `GingerValue.pas`'s unit-level
  `NamespaceDisplayStack` (the self-reference re-entry guard for
  display/repr) is shared by every call to `GingerToDisplayString`.
  Two renders on different threads must never call it on a namespace
  value concurrently, or they corrupt each other's re-entry stack. This
  is a new constraint introduced by this ADR, not something the
  existing codebase already guaranteed elsewhere.
- **Not pursued here** (ground-truthed during ADR-0038's sweep, still
  backlogged): `lipsum()` (non-deterministic, can't be ground-truthed),
  `{% set a, b = 1, 2 %}` (tuple-target `{% set %}`, unrelated syntax
  gap).
