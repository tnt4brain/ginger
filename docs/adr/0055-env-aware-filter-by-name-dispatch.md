# ADR-0055: a third filter kind so by-name dispatch sees Environment-registered filters/tests

## Status
Accepted (2026-10-29). Closes the gap ADR-0053 documented and accepted
the same day.

## Context
ADR-0053 gave `TGingerEnvironment` its own per-instance filter/test
registries (`RegisterFilter`/`RegisterEvalCtxFilter`/`RegisterTest`),
but explicitly left `GingerDispatchFilterByName` (used by `|map('name')`)
unable to see them, since it had no access to `Ctx` at all -- accepted
as a documented gap at the time. Revisiting it (nothing has shipped
yet, so a signature change here costs nothing a released version
would have to account for) turned up that the gap was bigger than
just `map`: `select`/`reject`/`selectattr`/`rejectattr` are registered
as **plain** filters (`TGingerFilterFunc`) and look their test
argument up via `GingerLookupTest` directly -- process-wide only, not
even the three eval-ctx scalars `map` already had, let alone
`Ctx.EnvTests`.

## Decision

### A third filter kind, not a widened second one
The obvious-looking fix -- add `EnvFilters`/`EnvEvalCtxFilters`/
`EnvTests` as three more trailing parameters on
`TGingerEvalCtxFilterFunc` itself -- turns out to be circular at the
type level: `TGingerEnvEvalCtxFilterArray`'s entry record holds a
`Func: TGingerEvalCtxFilterFunc` field, so widening
`TGingerEvalCtxFilterFunc` to take `TGingerEnvEvalCtxFilterArray` as a
parameter makes each type depend on the other before either is fully
declared -- not resolvable by reordering, since the dependency runs
both ways.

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

### Type relocation: the three env array types move to `GingerFilters.pas`
`TGingerEnvFilterArray`/`TGingerEnvEvalCtxFilterArray`/`TGingerEnvTestArray`
(added in ADR-0053) move from `GingerContext.pas` into `GingerFilters.pas`
-- the only way `TGingerEnvAwareFilterFunc` can reference them without
a cycle, since `GingerContext.pas` depends on `GingerFilters.pas`, not
the other way round. `GingerContext.pas`'s `Ctx.EnvFilters`/
`EnvEvalCtxFilters`/`EnvTests` fields are unaffected (same type names,
now sourced from its existing `uses GingerFilters` instead of declared
locally), as are `GingerLookupEnvFilter`/`GingerLookupEnvEvalCtxFilter`/
`GingerLookupEnvTest` (still `Ctx`-aware, still live in `GingerContext.pas`,
since they need the `TGingerContext` type).

### Dispatch order
`GingerEval.pas`'s `TGingerFilter` AST-node dispatch gains one more
tier, checked last (after the process-wide plain registry, where
`map`/`select`/etc. used to live): `GingerLookupEnvAwareFilter`, called
with `Ctx.Autoescape`/`Locale`/`TitlecaseWords`/`EnvFilters`/
`EnvEvalCtxFilters`/`EnvTests`. The two existing Environment-registered-
filter checks (tiers 1-2, `Ctx.EnvEvalCtxFilters`/`EnvFilters`) are
unmoved and still run first, so a user overriding `map` itself via
`Env.RegisterEvalCtxFilter('map', ...)` still shadows the built-in
exactly as before.

`GingerDispatchFilterByName` gains `EnvFilters`/`EnvEvalCtxFilters`
parameters and checks them before the process-wide eval-ctx/plain
registries, falling through to `GingerLookupEnvAwareFilter` last (for
the unusual case of `|map('select', ...)` or similar). `SelectOrReject`/
`SelectOrRejectAttr` gain an `EnvTests` parameter and check it before
`GingerLookupTest` for their test-name argument. `TestFilterExists`
(the `is filter` test) now also checks `GingerLookupEnvAwareFilter`,
since `map`/`select`/`reject`/`selectattr`/`rejectattr` moved out of
the plain/eval-ctx registries it already checked.

## Verification
2 new tests in `TestGingerLoader.pas`:
`TestMapByFilterNameSeesAnEnvironmentRegisteredFilter` (a filter named
only via `Env.RegisterFilter`, reached through `|map('name')`),
`TestSelectByTestNameSeesAnEnvironmentRegisteredTest` (same shape for
`|select('name')`). All existing `map`/`select`/`reject`/`selectattr`/
`rejectattr`/`is filter`/`is test` tests still pass unchanged -- the
registry move and dispatch-order change are invisible to every
existing call site.

Full suite: 648 tests, 0 unfreed memory blocks.

## Consequences
- `|map('name')`, `|select(...)`, `|reject(...)`, `|selectattr(...)`,
  `|rejectattr(...)` now all see Environment-registered filters/tests
  (`Env.RegisterFilter`/`RegisterEvalCtxFilter`/`RegisterTest`), closing
  the gap ADR-0053 left open the same day.
- `TGingerEnvAwareFilterFunc` is now available for any future filter
  that needs to look another filter/test up by name -- reuse it rather
  than re-deriving the pattern.
- `map`/`select`/`reject`/`selectattr`/`rejectattr` are no longer found
  by `GingerLookupEvalCtxFilter`/`GingerLookupFilter` directly (only by
  `GingerLookupEnvAwareFilter`) -- relevant only to code reaching into
  `GingerFilters.pas`'s registries directly, not to template authors,
  for whom `{{ x | map(...) }}` and `"map" is filter` behave exactly as
  before.
