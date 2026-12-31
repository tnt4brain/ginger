# ADR-0057: avoid Int64 `for`-loop control variables

## Status
Accepted (2026-12-31).

## Context
A reviewer reported the package doesn't compile in the 32-bit IDE,
and that switching the loop variable's type to `Integer` fixes it.
Two `for` loops used an `Int64`-typed control variable:
`EvalBinary`'s integer-power loop (`GingerEval.pas`) and
`RangeFn`'s array-fill loop (`GingerGlobals.pas`, the `range()`
builtin -- likely the first thing anyone testing the package would
try, e.g. `{% for i in range(5) %}`). FPC doesn't support a 64-bit
`for`-loop counter on 32-bit targets; it's a 64-bit/32-bit-host
limitation, not specific to either of these loops.

Neither loop actually needed a 64-bit *counter*, even though 64-bit
values were in play: `RangeFn`'s loop always runs `0 to High(Vals)`
(an array index, never more than fits in `Integer`) while the 64-bit
`range()` start/stop/step math happens outside the loop in a separate
variable; `EvalBinary`'s pow loop counts iterations toward an `Int64`
exponent, but no realistic exponent reaches `Integer`'s ~2 billion
limit faster than the loop's own O(n) multiplications would -- the
accumulator (`N`) still needed to stay `Int64` for the result.

## Decision
Keep the loop *control* variable `Integer` in both cases, moving the
genuinely 64-bit value (the accumulator, the range array index count)
to a separate variable: `RangeFn` gained a dedicated `J: Integer` for
the array-fill loop, leaving `Count: Int64` for the element-count
arithmetic; `EvalBinary`'s `I` changed from `Int64` to `Integer`,
leaving `N: Int64` for the power result.

## Verification
Compiled `GingerLib.pas` directly against a real 32-bit host compiler
(FPC 3.2.2, `i386-win32`) -- previously failing the way the reviewer
described, now compiles clean. Rebuilt `src/GingerLib.lpk` and ran the
full suite on FPC 3.2.2 x86_64-win64 afterward: 658 tests, 0 failures,
0 unfreed memory blocks -- confirming the type change didn't alter
behavior on the platform the test suite already runs on.

## Consequences
Any future `for` loop needs its control variable kept to `Integer` (or
narrower) even when the values it's indexing toward are `Int64`; put
the 64-bit value in a separate variable instead of widening the loop
counter to match it.
