# ADR-0053: per-Environment filter/test registration, with by-name dispatch seeing them too

## Status
Accepted (2026-10-29). Originally landed in two passes the same day --
per-Environment registration first, then by-name dispatch
(`|map('name')` and friends) widened to see it -- folded into one ADR
since the second pass completes the first rather than standing as a
separate decision (2026-10-30).

## Context
`Env.RegisterGlobal` (added earlier) gave `TGingerEnvironment` its own
per-instance globals, matching real Jinja2's `Environment.globals`.
This surfaced an inconsistency: `GingerRegisterFilter`/
`GingerRegisterEvalCtxFilter`/`GingerRegisterTest` (`GingerFilters.pas`)
are unit-level `var` arrays, process-wide, not per-Environment --
two `TGingerEnvironment` instances could already have different
globals, but were forced to share the exact same filter and test set.
Real Jinja2 does not work this way: `env.filters` and `env.tests` are
plain dicts scoped to one `Environment`, exactly like `env.globals`.

Implementing the per-Environment registries turned up a second,
related gap the same day: `GingerDispatchFilterByName` (the helper
behind `|map('name')`) had no `Ctx` parameter at all, so it could not
consult the new per-Environment registries -- and tracing every call
site showed the gap was bigger than `map` alone: `select`/`reject`/
`selectattr`/`rejectattr` are registered as **plain** filters
(`TGingerFilterFunc`) and look their test argument up via
`GingerLookupTest` directly, process-wide only, with no Ctx access of
any kind. Since nothing has shipped yet, closing this the same day
cost nothing a released version would have had to account for later.

## Decision

### Per-Environment registries, mirroring `RegisterGlobal`
Give `TGingerEnvironment` three new methods mirroring `RegisterGlobal`
exactly: `RegisterFilter(const Name: string; Func: TGingerFilterFunc)`,
`RegisterEvalCtxFilter(const Name: string; Func: TGingerEvalCtxFilterFunc)`,
`RegisterTest(const Name: string; Func: TGingerTestFunc)`. Same
overwrite-on-duplicate-name semantics, same shared-dynamic-array-
reference propagation pattern:

- `TGingerContext` (`GingerContext.pas`) gains `EnvFilters`/
  `EnvEvalCtxFilters`/`EnvTests` fields (new types `TGingerEnvFilterArray`/
  `TGingerEnvEvalCtxFilterArray`/`TGingerEnvTestArray`, each an array of
  Name/Func pairs), alongside the existing `EnvGlobals`. `GingerContext`
  now depends on `GingerFilters` for the `TGingerFilterFunc`/
  `TGingerEvalCtxFilterFunc`/`TGingerTestFunc` types -- safe, since
  `GingerFilters` has no dependency back on `GingerContext` (unlike
  `GingerLoader`, which depends on `GingerContext`, so `TGingerEnvironment`
  itself could not be the type's home without a cycle).
- `TGingerEnvironment.RenderTemplate` seeds `Ctx.EnvFilters`/
  `EnvEvalCtxFilters`/`EnvTests` from its own `FFilters`/`FEvalCtxFilters`/
  `FTests` fields, same as it already seeds `Ctx.EnvGlobals`.
- `GingerRender.pas`'s `ImportModuleNamespace` -- the only place in
  `src/*.pas` that constructs a fresh `TGingerContext` (confirmed via
  grep) -- propagates all three onto `ModuleCtx`, alongside the existing
  `EnvGlobals` line, so an imported module's filter/test dispatch sees
  the same Environment-scoped overrides as the top-level template.
- `GingerEval.pas`'s `TGingerFilter`/`TGingerTest` AST-node dispatch
  checks the new `GingerLookupEnvFilter`/`GingerLookupEnvEvalCtxFilter`/
  `GingerLookupEnvTest` (new free functions in `GingerContext.pas`,
  linear-scanning `Ctx.Env*`) *before* falling back to the existing
  process-wide `GingerLookupFilter`/`GingerLookupEvalCtxFilter`/
  `GingerLookupTest` -- an Environment-registered filter/test shadows a
  process-wide one of the same name. Both env-registries (plain and
  eval-ctx) are checked before either process-wide registry, so an
  Environment-registered filter of one kind still shadows a process-wide
  built-in of the *other* kind under the same name, rather than letting
  the built-in "leak through" on a kind mismatch.

### By-name dispatch: a third filter kind, not a widened second one
The obvious-looking fix for `GingerDispatchFilterByName`'s missing
`Ctx` access -- add `EnvFilters`/`EnvEvalCtxFilters`/`EnvTests` as three
more trailing parameters on `TGingerEvalCtxFilterFunc` itself -- turns
out to be circular at the type level: `TGingerEnvEvalCtxFilterArray`'s
entry record holds a `Func: TGingerEvalCtxFilterFunc` field, so
widening `TGingerEvalCtxFilterFunc` to take
`TGingerEnvEvalCtxFilterArray` as a parameter makes each type depend on
the other before either is fully declared -- not resolvable by
reordering, since the dependency runs both ways.

Resolved by giving the small number of filters that actually need
by-name dispatch a **fourth, dedicated type**, `TGingerEnvAwareFilterFunc`
(`GingerFilters.pas`): everything `TGingerEvalCtxFilterFunc` already
carries, plus `EnvFilters`/`EnvEvalCtxFilters`/`EnvTests`. This type
has no reverse dependency problem, since the env array entry types
only ever reference the original, *unwidened* `TGingerFilterFunc`/
`TGingerEvalCtxFilterFunc`/`TGingerTestFunc` -- those three, and every
one of the ~65 filters/tests already registered against them
(built-in or user), are completely untouched by this change. Only
`map`/`select`/`reject`/`selectattr`/`rejectattr` move to the new
kind, via new `GingerRegisterEnvAwareFilter`/`GingerLookupEnvAwareFilter`
(a fourth process-wide registry, parallel to the existing plain/
eval-ctx/test ones -- not itself Environment-registerable, since
nothing needs a user to register their own by-name-aware filter yet).

This mirrors the project's own precedent for the plain-vs-eval-ctx
split in the first place (ADR-0022/0027/0031): add a new kind for the
few filters that need more, rather than widen the signature everyone
already uses.

### Type relocation: the three env array types live in `GingerFilters.pas`
`TGingerEnvFilterArray`/`TGingerEnvEvalCtxFilterArray`/`TGingerEnvTestArray`
live in `GingerFilters.pas` -- the only way `TGingerEnvAwareFilterFunc`
can reference them without a cycle, since `GingerContext.pas` depends
on `GingerFilters.pas`, not the other way round. `GingerContext.pas`'s
`Ctx.EnvFilters`/`EnvEvalCtxFilters`/`EnvTests` fields source these
types from its `uses GingerFilters` clause, as do
`GingerLookupEnvFilter`/`GingerLookupEnvEvalCtxFilter`/
`GingerLookupEnvTest` (still `Ctx`-aware, still live in
`GingerContext.pas`, since they need the `TGingerContext` type).

### Dispatch order
`GingerEval.pas`'s `TGingerFilter` AST-node dispatch runs, in order:
(1) `Ctx.EnvEvalCtxFilters` (Env override, eval-ctx kind), (2)
`Ctx.EnvFilters` (Env override, plain kind), (3) the process-wide
eval-ctx registry, (4) the process-wide plain registry, (5)
`GingerLookupEnvAwareFilter` -- the new fourth tier, checked last,
called with `Ctx.Autoescape`/`Locale`/`TitlecaseWords`/`EnvFilters`/
`EnvEvalCtxFilters`/`EnvTests`. Tiers 1-2 run first, so a user
overriding `map` itself via `Env.RegisterEvalCtxFilter('map', ...)`
still shadows the built-in exactly as before.

`GingerDispatchFilterByName` takes `EnvFilters`/`EnvEvalCtxFilters`
parameters and checks them before the process-wide eval-ctx/plain
registries, falling through to `GingerLookupEnvAwareFilter` last (for
the unusual case of `|map('select', ...)` or similar). `SelectOrReject`/
`SelectOrRejectAttr` take an `EnvTests` parameter and check it before
`GingerLookupTest` for their test-name argument. `TestFilterExists`
(the `is filter` test) also checks `GingerLookupEnvAwareFilter`, since
`map`/`select`/`reject`/`selectattr`/`rejectattr` live in that fourth
registry, not the plain/eval-ctx ones it already checked.

## Verification
9 new tests in `TestGingerLoader.pas`: plain filter, eval-ctx filter,
and test callable like a built-in; an Environment-registered filter
shadowing a process-wide one of a different kind; overwrite-on-
duplicate-name; visibility inside an imported module (same
`{% set captured = ... %}` pattern `TestRegisterGlobalIsVisibleInsideImportedModule`
uses, to force evaluation against the fresh `ModuleCtx`); the
motivating case itself -- two separate `TGingerEnvironment`s, only one
of which registers a filter, where the other's render of the same
filter call raises rather than silently finding the first one's
filter; and the by-name-dispatch case --
`TestMapByFilterNameSeesAnEnvironmentRegisteredFilter` /
`TestSelectByTestNameSeesAnEnvironmentRegisteredTest` (a filter/test
named only via `Env.RegisterFilter`/`RegisterTest`, reached through
`|map('name')`/`|select('name')`). All existing `map`/`select`/
`reject`/`selectattr`/`rejectattr`/`is filter`/`is test` tests still
pass unchanged -- the registry relocation and dispatch-order change
are invisible to every existing call site.

Full suite: 648 tests, 0 unfreed memory blocks.

## Consequences
- `TGingerEnvironment.RegisterFilter`/`RegisterEvalCtxFilter`/
  `RegisterTest` close the inconsistency: `env.globals`, `env.filters`,
  and `env.tests` are now all scoped the same way, matching real Jinja2.
- The process-wide `GingerRegisterFilter`/`GingerRegisterEvalCtxFilter`/
  `GingerRegisterTest` API is unchanged and still useful for filters
  meant to be available everywhere (the built-ins themselves use it) --
  this ADR adds a second, narrower-scoped option, not a replacement.
- `|map('name')`, `|select(...)`, `|reject(...)`, `|selectattr(...)`,
  `|rejectattr(...)` all see Environment-registered filters/tests too --
  there is no remaining gap between what `Env.RegisterGlobal` and
  `Env.RegisterFilter`/`RegisterEvalCtxFilter`/`RegisterTest` can reach.
- `TGingerEnvAwareFilterFunc` is now available for any future filter
  that needs to look another filter/test up by name -- reuse it rather
  than re-deriving the pattern.
- `map`/`select`/`reject`/`selectattr`/`rejectattr` are no longer found
  by `GingerLookupEvalCtxFilter`/`GingerLookupFilter` directly (only by
  `GingerLookupEnvAwareFilter`) -- relevant only to code reaching into
  `GingerFilters.pas`'s registries directly, not to template authors,
  for whom `{{ x | map(...) }}` and `"map" is filter` behave exactly as
  before.
