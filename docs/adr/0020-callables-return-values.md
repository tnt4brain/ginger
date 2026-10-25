# ADR-0020: callables return a value, not rendered text

## Status
Accepted (2026-10-25)

## Context
`TGingerCallableFunc` (the signature behind macros, `super()`,
`caller()`, and ADR-0019's `loop.cycle`) always returned a plain
`string` - the rendered text of whatever it produced. `{{ f() }}`
always wrapped that string back into a `gvString` before handing it on
(`GingerEvalExpr`'s `TGingerCall` branch). Two real gaps follow
directly from this:

- `loop.changed(...)` needs to return an actual boolean. If it comes
  back as `GingerStr('False')`, that string is non-empty and therefore
  truthy - `{% if loop.changed(x) %}` would be `True` on *every*
  iteration, the opposite of what the feature is for.
- `loop.cycle(10, 20)` currently hands back the text `"10"`/`"20"`,
  not the original `int`. `{{ loop.cycle(10, 20) + 1 }}` - or using a
  cycled value as a list index, a comparison operand, anything beyond
  immediate display - silently breaks, a real limitation ADR-0019 only
  documented as a deviation rather than fixing.
- The same problem blocks autoescape, were it to exist: a macro/
  `super()`/`caller()` result with no "safe"/"unsafe" marker of its own
  kind would have to be re-wrapped as a plain string at the call site
  regardless, forcing any future escaping logic to work on rendered
  text rather than a real value it could tag.

## Decision
`TGingerCallableFunc` now returns `TGingerValue` (`GingerValue.pas`)
instead of `string`. Every existing implementation still produces the
same observable behavior:
- `TGingerMacroCallable.Call`, `TGingerCallerCallable.Call`, and
  `TGingerSuperChain.RenderSuperHook` each still render their body to a
  `string` exactly as before, then wrap it once at the end with
  `GingerStr(...)` - text producers stay text producers.
- `loop.cycle(...)` (`TGingerLoopCallable.Cycle`, renamed from `Call`)
  now returns `Positional[index0 mod length]` unchanged - the real
  value, not `GingerToDisplayString` of it.
- The `{{ f() }}` expression-evaluation call site
  (`GingerEvalExpr`'s `TGingerCall` branch) no longer wraps the result
  in `GingerStr` - it's already the right `TGingerValue`.
- The `{% call %}` site in `RenderBody` (which concatenates its result
  directly into the rendered text) now explicitly converts with
  `GingerToDisplayString`, since that's the one place a callable's
  result is used as text rather than as a value.
- `loop.changed(...)` (`TGingerLoopCallable.Changed`, new) compares its
  arguments against whatever it was last called with, using
  `GingerValuesEqual` (`GingerValue.pas`) - the same function that
  already backs `==`/`!=` and `in`'s list-membership check - and
  returns a real `gvBool`. Its state (the last
  call's arguments, plus a has-been-called-at-all flag) is the first
  piece of `loop.*` state that genuinely has to survive from one call
  to the next - `loop.cycle`'s own state turned out to be only the
  loop's current `index0`, written in fresh each iteration by the
  `for` case, not anything the callable itself accumulates - which is
  the real reason the whole `TGingerLoopCallable` object, not just a
  per-iteration value, is owned by the loop's *outer* frame rather than
  recreated per-iteration.

## Implementation
- `TGingerCallableFunc` signature change (`GingerValue.pas`).
- `GingerEvalExpr`'s `TGingerCall` branch: drop the `GingerStr(...)`
  wrapper around the `gvCallable` call.
- `RenderBody`'s `{% call %}` case: wrap with `GingerToDisplayString`.
- `TGingerMacroCallable.Call`, `TGingerCallerCallable.Call`,
  `TGingerSuperChain.RenderSuperHook`: return type changed to
  `TGingerValue`; each wraps its final rendered `string` in
  `GingerStr(...)` at the return.
- `TGingerLoopCallable`: `Call` split into `Cycle` (unchanged behavior,
  new return type) and new `Changed`; both bound into the `loop` dict
  in `RenderBody`'s `for` case (`'cycle'`/`'changed'` keys).

## Test strategy
A verbatim port of Jinja's `test_core_tags.py::TestForLoop.test_changed`
(`TestUpstreamForLoopChanged`). Two further, Ginger-specific
discriminators that upstream's own text-based assertions can't tell
apart from a broken implementation:
`TestLoopChangedDiscriminatesFromAlwaysTruthyTextReturn` (would give
`CCC` instead of `CSC` if `changed()` ever went back to returning
text), and `TestLoopCycleReturnsOriginalValueNotText` (does arithmetic
on a cycled value - impossible if `cycle()` returned a string).
Every existing macro/`super()`/`caller()`/`loop.cycle()` test continues
to pass unchanged, confirming the text-producing paths kept their
exact prior behavior.

## Consequences
Removes ADR-0019's documented `loop.cycle` text-only-return deviation
entirely. Clears the path for a future autoescape ADR, which needs
exactly this: a value callables can return that something downstream
could tag as "safe" without first losing it to text. Recursive loops
(`loop(...)`, calling a dict) and `loop.depth`/`loop.depth0` remain
deferred, same as ADR-0019.
