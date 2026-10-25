# ADR-0008: `super()` and nested block overrides

## Status
Accepted (2026-10-25)

## Context
ADR-0007 deferred two related things about `{% block %}`: calling a
parent's content from inside an override (`super()`), and letting a
child's block overrides live inside an `if`/`for` rather than only at
the child template's top level. Taken separately, `super()` alone
tends toward an awkward special case (see the first draft of this ADR,
superseded below) and the nesting restriction alone is a narrow, easy
fix with no motivating use case of its own. Taken together they round
out "block overrides" into one coherent increment instead of two thin
ones, so this ADR covers both.

## Decisions

1. **Lift the top-level-only restriction on a child's block overrides.**
   `ParseExtends` currently does a flat scan over the child's parsed
   body, treating a top-level `TGingerTplBlock` as an override and
   discarding everything else. Replace the flat scan with a recursive
   walk (`CollectBlocks`) that also looks inside `TGingerTplIf`'s
   branch bodies and `TGingerTplFor`'s body/else-body, so a child can
   write
   `{% if flag %}{% block title %}A{% endblock %}{% endif %}`.
   The wrapping `if`/`for` itself is still never evaluated or rendered
   - a child's non-block content produces no output either way (ADR-0007)
   - only the block bodies found inside it are extracted. **Two
   deliberate narrowings stay:**
   - If the same block name appears more than once at the same extends
     level (e.g. in both branches of an `if`/`else`), the first one the
     walk reaches wins, by *textual* position, not by evaluating the
     condition - the child's control flow around block tags is never
     executed, matching how Jinja itself resolves block names
     statically rather than at child-render time.
   - The walk does not descend into a block's own body (no
     block-inside-block) or into `{% set %}`'s block form. Both stay
     out of scope; neither has a motivating use case yet.

2. **Per-name override chains, not single winners.** `super()` needs
   more than "the nearest override" - calling it from `child`'s
   override of `block body` must reach `mid`'s override if `mid` has
   one, else `base`'s own content. `TGingerBlockOverride.Body:
   TGingerTplNodeArray` becomes `Bodies: array of TGingerTplNodeArray`,
   appended nearest-first as `ResolveExtendsChain` walks the chain (a
   repeated name still keeps only its *first* appearance per level, per
   1 above, but different levels now all survive instead of only the
   nearest). The base template's own `{% block %}` body - found by the
   ordinary render walk, never stored in `Overrides` - is the implicit
   last link.

3. **`super` as a real, minimal callable value - not an output-tag
   special case.** The first draft of this ADR made `{{ super() }}` a
   pattern `RenderBody` recognized literally, bypassing expression
   evaluation; that meant `{{ super()|upper }}` or `{% if super() %}`
   could never work without rewriting the mechanism later. Instead:
   - `GingerValue.pas` gains one new kind, `gvCallable`, holding
     `CallableVal: TGingerCallableFunc` where
     `TGingerCallableFunc = function: TGingerValue of object`. This is
     deliberately **not** general user-callable values - no
     parameters, no way for template code to define one - just enough
     structure for a handful of builtins to be real values. Macros,
     user-defined functions, and arguments to a callable all remain
     exactly as out of scope as ADR-0007 left them.
   - `GingerEval.pas`'s `TGingerCall` handling evaluates `Callee` as
     usual; if the result's `Kind` is `gvCallable`, it invokes
     `CallableVal` and returns its result (any `Args` passed are
     rejected for now - no builtin needs them yet, 4 below). Every
     other callee kind still raises "function calls are not supported
     yet", unchanged.
   - `GingerRender.pas` gets a small `TGingerSuperChain` helper class:
     holds the resolved chain for one block invocation, an index into
     it, and `Ctx`/`Lookup`/`Overrides`. Rendering chain link `N` pushes
     a frame, `SetVar('super', <gvCallable wrapping "render link N+1">)`,
     renders the body, pops the frame - `super` is then just an
     ordinary frame-scoped template variable, resolved by the existing
     `GetVar`, with no new field on `TGingerContext` itself. Because
     `super()` now flows through normal expression evaluation, it
     composes with filters, operators, and conditions for free.
     Calling it past the chain's last link (the base's own body has no
     further parent) raises - matching Jinja's "no parent block" error
     - instead of silently producing nothing.

4. **Known, deliberate gaps** (deferred, candidates for future ADRs):
   - Callables taking arguments (irrelevant to `super`, needed only if
     a future builtin wants them).
   - General user-defined callables / macros - unchanged from
     ADR-0007, still a separately-sized prerequisite.
   - Block-inside-block, and blocks inside a `{% set %}` block form.
   - The `scoped` modifier and non-scoped-by-default semantics for a
     block nested in a loop (ADR-0007's existing gap, untouched by this
     one - nesting a child's *override declaration* in an `if`/`for`
     is unrelated to whether the *rendered* block sees loop-local
     scope).

5. **Test strategy, continued**: hand-written tests in
   `tests/TestGingerRender.pas`, same reasoning as ADR-0007. Covering:
   a child overriding a block from inside an `if`; the same block name
   in both branches of a child's `if`/`else` (first-wins, per 1); a
   single-level override calling `super()`; a three-level chain where
   both the middle and the child override call `super()` and each
   resolves to the *next* link, not the base directly; `super()`
   combined with a filter (`{{ super()|upper }}`) to prove it is a real
   value, not a text-substitution special case; and `super()` raising
   when called with no parent block (chain exhausted).

## Consequences
Block overrides can live inside conditional or looped structure in a
child template, and overrides can extend rather than fully replace a
parent's block content via `super()`, composing normally with the rest
of the expression language. The minimal `gvCallable` kind is narrow by
design - it exists to make `super` a value, not to open up user-defined
functions - so macros and general callables remain a distinct, larger,
still-unscheduled piece of work.

## Correction (ADR-0017, 2026-10-25)
Point 1's "same name twice in an if/else → first occurrence wins" was
never checked against real Jinja, and was wrong: Jinja raises `block
'name' defined twice` at compile time for *any* repeated block name,
if/else included, never evaluating which branch would run. ADR-0017
corrects this to match - it is now a parse-time error, not a
first-wins pick - after the old assumption masked a real rendering bug
once ADR-0014 added `RegisterOwnBlocks`.
