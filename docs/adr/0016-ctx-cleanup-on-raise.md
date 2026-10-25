# ADR-0016: raising paths must leave `Ctx` exactly as they found it

## Status
Accepted (2026-10-25)

## Context
Every render-level test creates a fresh `TGingerContext`, so none of
them could have caught this: three places along the include/extends/
import/macro/`caller()` machinery pushed mutable state onto `Ctx`
*before* opening the `try` that was supposed to guarantee it got
popped again. `Destroy` unwinds every frame unconditionally, so
heaptrc never saw anything wrong either - the bug only shows up when
the same `Ctx` survives a caught error and renders again, which is
exactly the shape of a long-lived "globals" context shared across
requests in a Flask-style host application (the stated goal for this
project). One request's failed render would otherwise strand loop
variables, macro parameters, or depth-budget entries for the next
request to inherit.

## The three spots

1. **`TGingerContext.PushLoad`** appended `Name` to `LoadChain`
   *before* checking the depth cap, so a caught "chain too deep"
   error left one extra, permanent entry on `LoadChain`. A `Ctx` that
   survives `MaxLoadDepth` cycle errors loses that much of its budget
   forever, and later error messages print names left over from
   long-finished renders.
2. **`{% include %}`** called `Ctx.PushFrame` and `Ctx.PushLoad` back
   to back, before either was inside a `try`. If `PushLoad` raised
   (depth cap), the frame `PushFrame` had just pushed was never
   popped.
3. **`for` and `with` in `RenderBody`** had no `try`/`finally` around
   their `PushFrame`/`PopFrame` pair at all - predating all of this
   session's work. Any exception raised while rendering a loop or
   `with` body left that frame on the stack. Through `caller()`,
   `UnhideFrames` would then stack the macro's own frames back on top
   of that stranded one, so `SetVar` started writing into a frame
   that should have been gone.

## Fixes

- `PushLoad` now checks `Length(LoadChain) >= MaxLoadDepth` *before*
  appending anything, and is the only mutation in the procedure - on
  a raise, `LoadChain` is untouched, so no caller needs its own
  cleanup for this case.
- `{% include %}`'s `PushLoad`/`PushFrame` are now each inside their
  own nested `try`/`finally`, `PushLoad` outermost: if it raises,
  `PushFrame` never runs, so there is nothing to strand.
- `for` and `with` in `RenderBody` now wrap their loop/body rendering
  in `try`/`finally` around `PushFrame`/`PopFrame`, matching every
  other scope-introducing construct in the file.
- The macro-call and `caller()`-call sites already had the right
  `PushLoad` (outermost) / `PushFrame` (innermost) / `UnhideFrames`
  nesting from ADR-0010/0011/0014 - no change needed there beyond the
  `PushLoad` fix above, which they also benefit from.
- Added `TGingerContext.LoadDepth`, a read-only accessor paralleling
  the existing `FrameDepth`, purely so a test can assert both are
  restored after a caught error.

## Test strategy
One test (`TestRaisingPathsLeaveCtxCleanForReuse` in
`tests/TestGingerRender.pas`) renders four different templates on the
*same* `Ctx`, each engineered to raise partway through: an include
cycle, macro recursion past the depth cap, a raise from inside a
`for` body, and a raise from inside a `caller()` body. After each
caught exception it asserts `Ctx.FrameDepth`/`Ctx.LoadDepth` are back
to the values recorded before the test began. A final render of
`{{ i }}` on that same `Ctx` asserts empty output - this is the
actual leak the bookkeeping assertions stand in for: had the `for`
case's frame stayed stranded, `i` would still resolve to `1`.

Separately, `TestMacroRecursionNearDepthCapThroughForWithFilterSucceeds`
(added after this ADR was first accepted) closes a related gap in the
*existing* depth-cap coverage, not a new bug: the pre-existing
`TestMacroRecursionWellUnderDepthCapSucceeds` only proves ~10 levels
fit on the light if/output/call path, but a real FPC stack overflow
from deep recursion crashes the process rather than raising an
exception - so the cap needs to fire before the native stack runs out
even when each recursive level is heavier (a `for`, a `with`, and a
filter call on top of the macro call itself). The new test recurses to
99 levels (`MaxLoadDepth - 1`) through exactly that heavier shape and
asserts the full expected output, succeeding cleanly.

## Amendment: a fourth spot, found while implementing ADR-0018
`TGingerEnvironment.RenderTemplate` (`src/GingerLoader.pas`) never
pushed a frame of its own, and neither did `GingerRenderTemplate`.
Every top-level `{% set %}`/`{% macro %}` binds via `Ctx.SetVar`,
which auto-pushes frame 0 the first time it runs on a `Ctx` with zero
frames - but that frame is never popped afterwards, so it is
permanent, not render-scoped: a second, later render on the same
reused `Ctx` would see the first render's top-level bindings still
live, and - worse - any macro callable from that first render still
reachable even after the `TGingerTplNodeArray` defining its body had
already been freed, a straightforward use-after-free the moment that
stale callable is ever invoked. This is exactly the same class of bug
this ADR already fixed for the raising paths, just on the *success*
path instead, and it is why the original `TestRaisingPathsLeaveCtxCleanForReuse`
needed a `warmup` render to get a stable baseline `FrameDepth` at
all - a tell that should have been caught sooner.

Fixed by having `TGingerEnvironment.RenderTemplate` push/pop its own
render-scoped frame around the whole call (the test helper `RenderOf`
in `tests/TestGingerRender.pas` does the same, for the same reason).
`GingerRenderTemplate` itself stays frame-neutral, since `{% include %}`
and `{% import %}` already push their own frame before calling it
recursively, and `{% import %}`'s `ModuleCtx.DumpFrame(0)`/
`TakeOwnedObjects(0)` specifically depend on a module's top-level
bindings landing in *that* frame, not one more level in - pushing a
frame inside `GingerRenderTemplate` itself would break that.

With the fix, `TestRaisingPathsLeaveCtxCleanForReuse`'s `warmup` call
is gone - `FrameDepth` is simply `0` throughout, as it should be for
a fresh `Ctx` with nothing render-scoped left standing between calls.
A new test, `TestTopLevelBindingsDoNotSurviveBetweenSeparateRenders`,
locks in the fix directly: it renders `{% set leaked = 1 %}
{% macro m() %}{% endmacro %}` on a `Ctx`, then renders `{{ leaked }}`
on that same `Ctx` and asserts empty output.

## Consequences
A `TGingerContext` can now be reused across multiple renders,
including ones that raise, without accumulating stale frames, a
shrinking `LoadChain` budget, or (per the amendment above) bindings
and macro callables that outlive the render that created them - a
prerequisite for sharing one globals context across requests in a
host application, which real Jinja supports and this project aims to
support too.
