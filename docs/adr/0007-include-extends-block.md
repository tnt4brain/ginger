# ADR-0007: `include`, `extends`, and `block`

## Status
Accepted (2026-10-25)

## Context
ADR-0006 added a way to resolve a template by name; this is what it was
for. `{% include %}` splices another template's rendered output in place.
`{% extends %}` + `{% block %}` give template inheritance: a child names
a parent template and overrides named regions of it, while everything
else of the parent renders unchanged.

## Decisions

1. **Rendering needs a template-lookup callback, not the whole
   `GingerLoader` unit.** `GingerLoader.pas` already depends on
   `GingerRender.pas` (for its `RenderTemplate` convenience method);
   having `GingerRender.pas` depend back on `GingerLoader.pas` for
   `TGingerEnvironment` would be circular. Instead `GingerRender.pas`
   declares its own narrow type, `TGingerTemplateLookup = function(const
   Name: string): TGingerTplNodeArray of object`, and
   `GingerRenderTemplate` takes one as an optional parameter (`= nil`,
   so every existing call site that never uses `include`/`extends` is
   unaffected). `TGingerEnvironment.GetTemplate` already has exactly this
   signature, so `TGingerEnvironment.RenderTemplate` just passes
   `@GetTemplate`. Using `include`/`extends` with no lookup assigned
   (i.e. calling `GingerRenderTemplate` directly instead of through an
   environment) raises a clear error rather than doing nothing.

2. **`{% include expr %}`**: `expr` must evaluate to a string (the
   template name); no list-of-candidates fallback, no
   `ignore missing`/`without context` modifiers yet (deliberate gaps,
   4 below). The included template is rendered with the *current*
   context - Jinja's "with context" default, so it can read the
   includer's variables - but inside its own pushed frame, so a `set`
   (or a loop variable) inside the included template does not leak back
   into the includer once the include returns. This mirrors how `for`
   and `with` already scope themselves; no new mechanism was needed.

3. **`{% extends expr %}` + `{% block name %}...{% endblock %}`:**
   - `extends` must be the *first* tag in the template (a dedicated
     check in `GingerParseTemplate`, before the normal top-level
     `ParseBody` call runs) - anywhere else is a parse error with a
     specific message, not the generic "unknown tag".
   - A template that extends is parsed down to a single
     `TGingerTplExtends` node. Parsing it still runs the normal
     `ParseBody` over everything after the `extends` line, then sorts the
     result: a top-level `TGingerTplBlock` becomes a named override
     (`BlockNames`/`BlockBodies`); anything else at the top level is
     freed immediately and never rendered - matching Jinja's own
     behavior that a child template's content outside blocks produces no
     output once it extends something. **Blocks in a child must be at
     the top level** (not nested inside an `if`/`for` in the child) -
     collecting them is a flat scan, not a tree walk; this is a
     deliberate restriction (4 below). Blocks in whichever template ends
     up actually *rendered* (the topmost ancestor, see below) have no
     such restriction - `{% block %}` there is just another node
     `RenderBody` dispatches on in place, wherever it sits.
   - **Resolving a chain**: `ResolveExtendsChain` walks from the entry
     template upward - if its `Nodes` is exactly one `TGingerTplExtends`,
     evaluate its parent-name expression (against the current `Ctx`, so
     `{% extends some_var %}` works), merge its block overrides into an
     accumulating list (a name already present - from a *closer*
     descendant - wins, so a grandchild's override beats a child's for
     the same block name), look the parent up via the lookup callback,
     and recurse on the parent's own `Nodes`. The walk ends at the first
     template that is *not* a single extends node - that one actually
     gets rendered (via the normal node-by-node walk), with the fully
     merged override list available for every `TGingerTplBlock` it
     contains, anywhere in its structure.
   - **No `super()`.** Calling it requires function-call evaluation in
     general, and `TGingerCall` currently always raises "function calls
     are not supported yet" - there is no callable-value machinery at
     all yet to special-case `super` inside. This is a real, separately-
     sized prerequisite, not a small addition, so it is out of scope
     here and left for its own future ADR.
   - **Blocks always see the current scope when rendered.** Real Jinja's
     default is the opposite for a block that sits inside a `for` loop
     and gets overridden: the override does *not* see the loop's `loop`
     variable unless the block is marked `scoped`. This implementation
     does not special-case loop-nested blocks at all - an override always
     renders with whatever `Ctx` scope is active at the point the parent
     reaches that block, which is closer to always-`scoped` behavior.
     Documented as a known, deliberate deviation (4 below) rather than a
     bug: it only differs from upstream Jinja for the uncommon case of a
     block living inside a loop, and the common case (top-level blocks
     with no ambient loop) is unaffected either way.

4. **Known, deliberate gaps** (deferred, candidates for future ADRs):
   - `include`: multiple-candidate name lists, `ignore missing`,
     `without context`.
   - `block`: the `scoped` modifier (and, relatedly, true default
     non-scoped semantics for a block nested in a loop - see above).
   - `super()` (needs general `TGingerCall` evaluation first).
   - A child's block definitions must be top-level, not nested in
     `if`/`for` in the child template.

5. **Test strategy, continued**: hand-written tests in
   `tests/TestGingerRender.pas`, since `TGingerEnvironment` (a `TGingerDictLoader` 
   backing it) is needed to exercise either tag at all - closer to upstream
   Jinja's own `tests/test_inheritance.py` scenarios (basic override,
   block-not-overridden falls back to parent content, multi-level
   extends chain) than to a string-fixture unit test, but still
   hand-written rather than a literal port, since the harness (an
   environment with named templates) doesn't map onto FPCUnit the way a
   single-string `render()` call does.

## Consequences
Multi-file templates - a base layout with overridable regions, and
smaller templates spliced into a page - are now possible. The explicit
gaps (no `super()`, no `scoped`) mean the common "page extends layout,
overrides two blocks" shape works, but calling the parent block's own
content from inside an override does not yet.

## Amendment (ADR-0018, 2026-10-25)
"Anything other than a `{% block %}` tag is discarded" turned out to
be too broad: a child's own top-level `{% macro %}`/`{% import %}`/
`{% from import %}`/`{% set %}` now survives as a `Preamble`, since
real templates routinely rely on exactly those four surviving
`{% extends %}` (shared form-macro imports, the `active_page` trick).
Plain text, output, `{% include %}`, and anything nested inside
`if`/`for`/`with` are still discarded, unchanged from this ADR's
original decision.
