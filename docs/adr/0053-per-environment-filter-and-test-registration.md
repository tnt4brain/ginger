# ADR-0053: per-Environment filter and test registration

## Status
Accepted (2026-10-29). The "Accepted gap" below (`GingerDispatchFilterByName`
having no access to Environment-registered filters/tests) was closed
the same day by ADR-0055 -- superseded, not still open.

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

## Decision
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

### Accepted gap: `GingerDispatchFilterByName`
`|map('name')`/`|select(...)`/`|reject(...)`'s by-name filter dispatch
(`GingerDispatchFilterByName` in `GingerFilters.pas`) has no `Ctx`
parameter, so it cannot consult `Ctx.EnvFilters`/`EnvEvalCtxFilters` --
it only ever sees process-wide filters. Fixing this would mean widening
`TGingerFilterFunc`/`TGingerEvalCtxFilterFunc`'s public signature (or
adding a parallel Ctx-aware dispatch path) purely for this one call
site -- the same kind of breaking, lightly-taken signature change
ADR-0027/0031 avoided for the eval-ctx split itself. Documented here and
in the three `RegisterFilter`/`RegisterEvalCtxFilter`/`RegisterTest`
doc comments in `GingerLoader.pas` as an explicit, accepted limitation,
not an oversight.

## Verification
7 new tests in `TestGingerLoader.pas`: plain filter, eval-ctx filter,
and test callable like a built-in; an Environment-registered filter
shadowing a process-wide one of a different kind; overwrite-on-
duplicate-name; visibility inside an imported module (same
`{% set captured = ... %}` pattern `TestRegisterGlobalIsVisibleInsideImportedModule`
uses, to force evaluation against the fresh `ModuleCtx`); and the
motivating case itself -- two separate `TGingerEnvironment`s, only one
of which registers a filter, where the other's render of the same
filter call raises rather than silently finding the first one's filter.

Full suite: 641 tests, 0 unfreed memory blocks.

## Consequences
- `TGingerEnvironment.RegisterFilter`/`RegisterEvalCtxFilter`/
  `RegisterTest` close the inconsistency: `env.globals`, `env.filters`,
  and `env.tests` are now all scoped the same way, matching real Jinja2.
- The process-wide `GingerRegisterFilter`/`GingerRegisterEvalCtxFilter`/
  `GingerRegisterTest` API is unchanged and still useful for filters
  meant to be available everywhere (the built-ins themselves use it) --
  this ADR adds a second, narrower-scoped option, not a replacement.
- `GingerDispatchFilterByName`'s by-name dispatch (`|map('name')` and
  friends) remains unable to see Environment-registered filters/tests --
  an explicit, documented gap, not silently broken.
