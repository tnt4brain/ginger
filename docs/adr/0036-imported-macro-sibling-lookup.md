# ADR-0036: an imported macro can call its own module's siblings

## Status
Accepted (2026-10-25). Closes the gap ADR-0035's Consequences found and
filed, not fixed.

## Context
ADR-0035's own ground-truthing turned up a real gap: a public macro
could not call a private (or even public) sibling macro by its bare
name once either one crossed an `{% import %}`/`{% from import %}`
boundary.
`{% macro h() %}H{% endmacro %}{% macro pub() %}[{{ h() }}]{% endmacro %}`,
imported either as `{% import "mod.txt" as mod %}{{ mod.pub() }}` or
`{% from "mod.txt" import pub %}{{ pub() }}`, raised
`'Ginger: function calls are not supported yet'` in both forms --
confirmed with a plain public `h`, so it was independent of ADR-0035's
underscore filter. Ground-truthed against real Jinja first: both forms
render `'[H]'`.

Root cause: `TGingerMacroCallable.Call` resolves every free name in its
body dynamically against its own `Ctx` (rebound to the *importer's*
context at import time -- `ImportModuleNamespace`'s `Taken` loop). The
module's other top-level bindings were never spread into that `Ctx` as
loose frame vars anywhere reachable from the macro's own pushed frame
-- only the dict bound to the import's own local name (`mod`, or
whatever a `{% from %}` pulled in) ever carried them, and that dict is
a value sitting in the *importer's* scope, not something the macro's
own body consults when it evaluates a bare name.

**Nested imports are the one case that makes the fix non-trivial**, and
advisor caught this before any test exercised it: when module A itself
`{% import %}`s module B, B's macros get `OwnObject`'d into
`ModuleCtx_A`'s frame 0 (the same way A's own macros do), so A's own
`ImportModuleNamespace` call sees them *again* in its own
`TakeOwnedObjects(0)` -- ownership transfer cascades outward through
every enclosing import. A naive unconditional assignment would stamp
B's own macros with A's namespace on this second pass, overwriting the
namespace B's own `ImportModuleNamespace` call had already given them
moments earlier, and `bx()` would lose its own private `_by` sibling
the instant anything re-exported it. Ground-truthed: `b.txt` defines
`_by`/`bx` (bx calls `_by()`), `a.txt` imports `b.txt` as `b` and
defines `ax()` calling `b.bx()`, `main.txt` imports `a.txt` as `a` and
calls `a.ax()` -- real Jinja renders `'<[BY]>'`; the same holds when
`a.txt` reaches `bx` via `{% from "b.txt" import bx %}` instead.

## Decision

### `GingerRender.pas`
- `TGingerMacroCallable` gains a `ModuleNamespace: TGingerValue` field.
  Default (`gvUndefined`, never `gvDict`) for an ordinary same-template
  macro -- `Call`'s own check below is then a no-op, leaving dynamic
  scoping through the shared `Ctx` exactly as it was before this ADR.
  Only ever set for a macro pulled out of an import.
- `ImportModuleNamespace` captures `RawNamespace := Result` right after
  `DumpFrame(0)`, *before* building the filtered `Result`/`Filtered`
  ADR-0034/0035 already produce for the importer -- the raw dict keeps
  every sibling, including `self` and any underscore-prefixed name,
  since filtering only ever controlled what the *importer* can reach
  through `mod.x`/`{% from %} import x`, never what a macro from this
  same module can reach from inside its own body.
- In the `Taken` loop, a `TGingerMacroCallable`'s `ModuleNamespace` is
  set to `RawNamespace` **only if it is still unset**
  (`Kind <> gvDict`), never unconditionally. The innermost import
  always finishes first and claims the field before any enclosing
  import's own `TakeOwnedObjects` call sees the same object again, so
  "still unset" correctly means "not yet claimed by its own defining
  module" -- this is the fix for the nested-import corruption above.
  `Ctx := OwnerCtx` stays unconditional on every pass, same as before:
  that rebind is required every time `ModuleCtx` is about to be freed,
  regardless of which pass claims `ModuleNamespace`.
- `TGingerMacroCallable.Call`: right after `Ctx.PushFrame`, *before*
  parameter binding and before the `caller`/`loop`/`self` rebinds
  further down, every key in `ModuleNamespace` (when `Kind = gvDict`)
  is `Ctx.SetVar`'d into the call's own frame. Binding first and
  letting everything that follows run as before means an ordinary
  parameter, or a `caller`/`loop`/`self` rebind, still shadows a
  same-named sibling exactly the way a real parameter shadows a module
  global -- `TGingerContext.SetVar` overwrites same-frame entries in
  place, so later writes in the same frame always win.

## Tests (`TestGingerRender.pas`)
- `TestPublicMacroStillCallsPrivateSiblingViaImport`/`...FromImport`
  (originally written for ADR-0035 as known-gap pins, now flipped to
  assert the correct `'[H]'` output).
- `TestImportedMacroSeesModuleLevelSetVariable`: the seeded namespace
  covers `{% set %}` top-level bindings too, not just sibling macros.
- `TestImportedMacroParamShadowsModuleLevelSibling`: a parameter wins
  over a same-named sibling. **Not, on its own, a discriminator for
  seeding the namespace *before* parameter binding specifically** --
  it would pass equally well if `ModuleNamespace` were never seeded at
  all (a parameter always wins over an unbound name too); it only
  confirms the *order* doesn't break anything, not that the order is
  load-bearing. `TestImportedMacroSeesModuleLevelSetVariable` and the
  two `TestPublicMacroStillCallsPrivateSibling...` tests are what
  actually require seeding to happen at all.
- `TestNestedImportKeepsInnerModulesOwnSiblingLookupViaImport`/
  `...FromImport`: the nested-import regression above, both via
  `{% import %}` and `{% from import %}` on the inner module --
  mutation-confirmed: temporarily replacing the `Kind <> gvDict` guard
  in the `Taken` loop with an unconditional assignment made exactly
  these two tests fail (`'function calls are not supported yet'`,
  B's `_by` no longer reachable from `bx()`) and no others; restoring
  the guard was confirmed to bring the full suite back to green.
All six new/flipped cases ground-truthed against a real
`jinja2.Environment()` before being written.

## Consequences
- The underscore-visibility convention ADR-0035 introduced is now
  actually useful: a public macro can call a private sibling, exactly
  the access pattern the convention exists to support, while `mod._h()`
  from outside the module still raises (ADR-0035, unaffected).
- Nested imports are no longer silently corrupted -- any module that
  itself imports another one keeps that inner module's own sibling
  lookups intact no matter how many outer layers later re-export it.
- Not implemented (genuinely out of scope, no upstream gap found while
  ground-truthing this ADR): nothing found beyond the one fixed here.
