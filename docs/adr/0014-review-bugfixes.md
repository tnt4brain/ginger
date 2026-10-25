# ADR-0014: Four bugs found reviewing ADR-0010..0013

## Status
Accepted (2026-10-25)

## Context
A review of the work landed in ADR-0010 through ADR-0013 found four
real defects, each contradicting something its own ADR claimed. None
of them were caught by the existing test suite because each test
exercised only the shallow case the bug didn't affect.

## Decisions

1. **`super()` lost the base template's content when the overridden
   name was nested inside something else.** `RenderBody`'s
   `TGingerTplBlock` case used to build each name's full chain by
   appending *this specific node's own* `Body` as the implicit last
   link. That's correct when the node is the base (non-extending)
   template's own top-level block - but when the node is instead a
   *nested* block living inside some ancestor's overridden body,
   `CollectBlocks` had already cleared that same node's `.Body` to nil
   when it originally collected it (ADR-0012), so the "last link" came
   out empty - the base template's real content for that name was
   silently lost, reachable through no chain at all, unless `super()`
   happened to be called from a *different* copy of the same name that
   lived directly in the base template's own tree.
   Fixed with a new pass, `RegisterOwnBlocks`, run once on the final,
   resolved (non-extends) template right after `ResolveExtendsChain`
   returns and before any rendering starts: it walks that template's
   *entire* tree - top-level and nested, inside `if`/`for`/`with`/`set`,
   inside another `block` - and appends each name's own body as the
   final link of its chain (creating the chain if no ancestor had
   overridden that name at all), first-occurrence-per-name wins within
   this one walk (same convention `CollectBlocks` already uses).
   `RenderBody`'s `TGingerTplBlock` case no longer appends anything
   itself - every chain it looks up is already complete.

2. **A macro could see a `caller` it was never actually passed.**
   `caller` was only bound `if UsesCaller and HaveCaller` - so if macro
   `a()`, invoked via `{% call a() %}`, calls `b()` *plainly* (no
   `{% call %}`) from inside its own body, and `b()` also references
   `caller`, `b()` incorrectly saw `a`'s caller leaking through
   (dynamic scoping means `a`'s frame, with `a`'s own `caller` binding,
   is still on the stack below `b`'s). Fixed the same way `varargs`/
   `kwargs` already worked: bind `caller` unconditionally whenever
   `UsesCaller`, to `GingerUndefined` when this particular call passed
   none - shadowing whatever binding sits below, exactly as a fresh
   macro frame should.

3. **`caller(x=1)` silently dropped its keyword arguments.**
   `TGingerCallerCallable.Call` only ever read `Positional`, ignoring
   `KwNames`/`KwValues` outright - ADR-0013 claimed "there's no syntax
   for this," which was simply wrong: `GingerEvalArgs` already produces
   keyword args for any call expression, `caller(x=1)` included.
   `Call`'s binding now mirrors a macro call's own (positional fill,
   then keyword-by-name, raising on a duplicate or unmatched name),
   minus the `varargs`/`kwargs`/`caller`-injection steps a macro call
   has and a `caller()` call has no use for.

4. **Macro and `caller()` recursion had no depth guard at all.**
   ADR-0011 called an unbounded `include`/`extends`/`import` chain "not
   optional" to guard, because FPC has no catchable recursion limit -
   but `{% macro f() %}{{ f() }}{% endmacro %}{{ f() }}` hits exactly
   the same unrecoverable stack overflow, and nothing stopped it.
   `TGingerMacroCallable.Call` and `TGingerCallerCallable.Call` now
   push onto the very same `TGingerContext.LoadChain` ADR-0011 built
   (`'macro ' + Name` / `'caller()'`), so a chain that mixes macro
   recursion with `include`/`extends`/`import` nesting is bounded by
   one shared cap, and the error message shows the whole mixed path.
   `TGingerMacroCallable` gains a `Name` field (previously only used
   locally, as the `Ctx.SetVar` key, never stored on the object itself)
   purely so `PushLoad` has something to report.

## Consequences
`super()` composes correctly through nested blocks and `extends`
chains no matter how many levels are in play - the gap ADR-0012
genuinely closed turned out to still have this one hole, now fixed.
`caller`'s dynamic scoping no longer leaks between sibling macro calls.
`caller(x=1)` works instead of silently discarding `x`. Macro/`caller()`
recursion fails cleanly instead of crashing the process, matching
`include`/`extends`/`import`'s existing guarantee.
