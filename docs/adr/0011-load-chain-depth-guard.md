# ADR-0011: An `include`/`extends`/`import` depth guard

## Status
Accepted (2026-10-25)

## Context
ADR-0009 called this out as a known gap, carried over unchanged by
ADR-0010: `{% include %}`, `{% extends %}`, `{% import %}` and
`{% from import %}` all resolve another template by name through
`TGingerTemplateLookup`, and nothing stops `a.txt` from including (or
extending, or importing) `b.txt` which does the same back to `a.txt`.
Real Jinja/Python eventually hits Python's own interpreter recursion
limit and raises a catchable `RecursionError`; FPC has no equivalent —
unbounded Pascal recursion here is an unrecoverable stack overflow, not
an exception anything in `tests/TestGingerRender.pas` could ever catch
cleanly. A guard is therefore not optional the way it might be on a
platform with a catchable recursion limit.

## Decisions

1. **A depth cap, not a cycle ban.** A conditional recursive `include`
   (a tree view including itself per child node, bottomed out by a
   data condition) is a normal, legitimate Jinja pattern — banning any
   name from appearing twice in the chain would break it. Instead,
   `TGingerContext` gets `LoadChain: array of string` (outermost first)
   and `PushLoad`/`PopLoad`: `PushLoad` appends and raises once the
   chain is deeper than `MaxLoadDepth` (100, a pragmatic cap - deep
   enough that no legitimate recursive template plausibly reaches it),
   with an error message listing the whole chain so a real cycle is
   obvious rather than looking like a crash. `PopLoad` removes the last
   entry. Being a stack tied to the call's own nesting, not a "seen
   before" set, means the *same* template included several times in a
   row (a loop body calling `{% include %}` once per item) never comes
   anywhere near the cap - only genuine unbounded nesting does, whether
   that is an actual cycle or just a template chain deeper than 100
   really is.

2. **Each tag wraps its `Lookup` call in `PushLoad`/`PopLoad`:**
   `{% include %}` (`RenderBody`'s `TGingerTplInclude` case) pushes the
   included name before rendering it and pops in a `finally`, same
   frame-scoped pattern it already uses for `PushFrame`/`PopFrame`.
   `{% extends %}` (`ResolveExtendsChain`) pushes the parent's name
   around its own recursive call. Both share one `Ctx`, so depth
   naturally accumulates across a chain that mixes `include` and
   `extends`.

3. **`{% import %}`/`{% from import %}` needs the chain threaded through
   a context boundary, not just incremented.** `ImportModuleNamespace`
   renders into a brand-new `TGingerContext` (`ModuleCtx`, ADR-0009) —
   without carrying `LoadChain` across that boundary, `ModuleCtx` would
   start at zero every time and an import cycle would never trip the
   guard at all, unlike an equivalent include/extends cycle. Fixed with
   one new primitive, `TGingerContext.CopyLoadChainFrom(Src)`: the
   *owning* context (`OwnerCtx`) pushes the module's name onto its own
   chain first (so the depth check still happens, and still reports a
   sensible chain, on the context the caller actually has in scope),
   then `ModuleCtx.CopyLoadChainFrom(OwnerCtx)` seeds the fresh context
   with that same chain before rendering, so a module that itself
   `{% include %}`s or `{% import %}`s something keeps counting from
   where the outer chain left off.

4. **Test strategy**: three separate cycle tests in
   `tests/TestGingerRender.pas` - one each for a two-template
   `include` cycle, an `extends` cycle, and an `import` cycle - since
   fixing only the `include` case (the most obvious path to wrap) could
   easily leave the other two still overflowing unguarded; a single
   shared test would not have caught that. Plus one test proving the
   *same* template included repeatedly in a loop body does not trip the
   guard, confirming the chosen stack-not-set shape actually behaves as
   decided in point 1, not just as described.

## Consequences
A genuine `include`/`extends`/`import` cycle (or just an accidentally
very deep chain) now fails with a clear Pascal exception naming the
chain, instead of an unattended test run or an end user's server process
crashing to a stack overflow with no diagnostic. Legitimate bounded
recursive templates are unaffected. The cap is a fixed constant, not
configurable per `TGingerEnvironment` yet - nothing in this codebase
has needed that distinction so far.
