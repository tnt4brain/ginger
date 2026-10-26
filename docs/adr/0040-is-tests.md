# ADR-0040: the `is` test registry (DEFAULT_TESTS parity)

## Status
Accepted (2026-10-26).

## Context
A sweep against real `jinja2 3.1.6` (`E:\Python`) found Ginger's `is`
test registry (`GingerFilters.pas`'s `GingerRegisterTest`/
`GingerLookupTest`, dispatched from `GingerEval.pas`'s `TGingerTest`
evaluation) only had 5 of upstream's 39 `DEFAULT_TESTS` entries
(`defined`/`undefined`/`none`/`even`/`odd`). The registry mechanism
itself, and the parser's support for `is`/`is not NAME [ARG]` (including
the paren-free single-argument form), already existed and needed no
design change -- this ADR is almost entirely filling in test functions,
plus one real architecture decision described below.

`select`/`reject`/`selectattr`/`rejectattr` (a future filters-cluster
ADR) all take a test name as an argument, which is why this needed to
come before that cluster, per the sweep that originally flagged it.

All behavior below was ground-truthed against a real `jinja2.Environment()`
and cross-checked against upstream's `tests.py` and `tests/test_tests.py`
(fetched live via curl, not from memory) before writing any code.

## Decision

### Shared comparison/arithmetic primitives moved to `GingerValue.pas`
`eq`/`ne`/`gt`/`ge`/`lt`/`le`/`in` (test-name aliases) need to behave
*exactly* like the `==`/`!=`/`>`/`>=`/`<`/`<=`/`in` binary operators --
upstream's own `TESTS` dict literally points `"eq"` at `operator.eq`,
the same function `==` compiles to. `GingerEval.pas`'s comparison logic
(`CompareNumeric`, the body of `EvalCompareOne`) was private to that
unit, and `GingerFilters.pas` cannot import `GingerEval.pas` (the
dependency already runs the other way: `GingerEval.pas` imports
`GingerFilters.pas` for filter/test dispatch). Rather than duplicate the
comparison logic a second time in `GingerFilters.pas` -- the exact kind
of drift risk ADR-0038's lifetime bugs came from, just for comparisons
instead of ownership -- the primitives moved down to `GingerValue.pas`,
which both units already import:
- `GingerCompareNumeric`/`GingerCompareOrder` (lt/lte/gt/gte -- string
  and numeric kinds), `GingerValueIn` (string/list/dict membership).
- `PyFloorDiv`/`PyMod` (Double) and new `PyFloorDivInt`/`PyModInt`
  (exact Int64) -- see the precision fix below.

`GingerEval.pas`'s `EvalCompareOne` now delegates to these for every op
except the trivial `eq`/`ne` (kept inline, one line each).
`GingerFilters.pas`'s `TestEq`/`TestNe`/`TestGt`/`TestGe`/`TestLt`/
`TestLe`/`TestIn` call the exact same functions, so `is eq`/`==` can
never diverge from each other again.

### The 25 new test functions, 34 registered names (`GingerFilters.pas`)
Mechanical, one `TGingerTestFunc` per upstream `DEFAULT_TESTS` entry not
already covered, registered under every alias upstream has
(`eq`/`equalto`, `ne`, `gt`/`greaterthan`, `ge`, `lt`/`lessthan`, `le`,
and the 6 symbol aliases `==`/`!=`/`>`/`>=`/`<`/`<=` -- see bug #5
below, these were *not* "compiler-internal" as a first draft assumed):
`boolean`, `false`, `true`, `integer` (excludes bool, ground-truthed:
`true is integer` is `False` upstream), `float`, `number` (includes
bool), `string`, `mapping` (dict only -- a `gvNamespace` is deliberately
NOT a mapping, already ground-truthed in ADR-0039), `callable`,
`escaped` (`Value.Safe`), `sequence`, `iterable`, `lower`/`upper`,
`sameas`, `filter`/`test` (query the same-unit registries directly --
no new signature needed, these two were the entire reason an earlier
draft of this ADR considered widening `TGingerTestFunc`; dropped once it
became clear both registries live in this same unit already),
`divisibleby`, and the seven comparison/`in` aliases above.

Two ground-truthed surprises in what counts as `gvUndefined`, because
upstream's default `Undefined` class defines (rather than omits) several
dunder methods that merely raise *when called*, which is enough for the
attribute-only or no-argument checks these tests do:
- **`sequence`**: `Undefined.__len__` returns `0` (doesn't raise) and
  `__getitem__` exists as an attribute (even though calling it raises),
  so `missing_name is sequence` is `True`, same as a real string/list/
  dict -- `gvNone`/numbers/bool are not sequences (no such attributes).
- **`iterable`**: `Undefined.__iter__` yields nothing rather than
  raising, so `missing_name is iterable` is also `True`.
- **`callable`**: `Undefined.__call__` exists (raises when invoked), so
  `missing_name is callable` is `True` too -- alongside the obvious case
  of a real `gvCallable` (e.g. the bare `range` global itself, not a
  called `range(3)` result).

### `even`/`odd`/`divisibleby` work on any number, not just `gvInt`
Ground-truthed: these use plain `%`, so `4.0 is even` is `True` upstream
(a float), and `true is even` is `False` (bool `1 % 2 = 1`) purely from
arithmetic, not a special bool exclusion. A non-number (`"x" is even`)
raises `TypeError` upstream, matched here with `EGingerEvalError`.

### Real bugs found and fixed before this shipped (advisor review)
Seven real correctness bugs were caught across three advisor review
rounds, none caught by the test suite that existed when each was
written -- the same "tests passing isn't sufficient" pattern this
project has hit repeatedly (ADR-0014, 0016-0018, 0038, 0039):

1. **`sameas` cross-kind false positive.** The first draft fell straight
   through to `GingerValuesEqual` for every kind but namespace, and that
   function cross-compares `gvInt`/`gvFloat`/`gvBool` numerically (by
   design, for `42 == 42.0`). That made `0 is sameas false`,
   `1 is sameas true`, and `1 is sameas 1.0` all wrongly `True` --
   ground-truthed as `False` on all three upstream. `foo.attr is sameas
   false` exists *precisely* to tell `False` apart from `0`, so this
   broke the test's entire reason to exist. Fixed by requiring
   `Value.Kind = Args[0].Kind` before falling back to value equality
   (namespace's real-identity branch is checked first, same as before).
   Mutation-confirmed: dropping the kind check reproduced all three
   false positives exactly as predicted.
2. **`PyFloorDiv` silently wrapped at 2^31.** The original
   `Floor(A / B)` (`Math.Floor`) lands its result in a 32-bit `Integer`
   in objfpc mode -- `10000000000 // 3` came back `-961633963`, exactly
   `2^32` off from the correct `3333333333`. This is a pre-existing
   ADR-0004 bug, not new to this ADR, surfaced while hardening
   `even`/`odd`/`divisibleby` against real numbers instead of the
   literal small ints every prior test happened to use. Fixed by
   rewriting `PyFloorDiv` to stay in `Double` throughout
   (`Int(Q); if Result > Q then Dec` instead of calling `Floor`), and by
   giving the `BothInt` path of `//`/`%` in `GingerEval.pas`'s binary-op
   evaluator an exact `Int64` path (`PyFloorDivInt`/`PyModInt`) instead
   of routing through `Double` at all -- which loses precision above
   2^53 regardless of `PyFloorDiv`'s own correctness, the same
   `even`/`odd` exact-arithmetic concern one level up.

   Mutation-confirmed at both layers, but `TestLargeFloorDivAndModStayExact`
   itself pins NEITHER fix on its own, for two different reasons, each
   confirmed by actually reverting that one fix in isolation:
   - Reverting `PyFloorDiv` alone (back to `Floor(A / B)`) left this
     test green, because both of its operands are `gvInt` -- the call
     is routed through the separate `PyFloorDivInt`/`PyModInt` path in
     `GingerEval.pas`'s `EvalBinary` and never reaches `PyFloorDiv` at
     all. Only a new float-operand-specific test,
     `TestFloorDivAndModOnFloatOperandsStayExact`'s
     `(10000000000.0 // 3) == 3333333333`/`(10000000000.0 % 3) == 1`,
     failed, alongside `TestOddExactAboveDoublePrecisionLimit`'s
     `5000000000.0 is even` (which does reach `PyFloorDiv`'s `Double`
     path, through `ModEquals`'s float fallback).
   - Reverting just the `BothInt` path to `Trunc(PyFloorDiv(LF, RF))`
     (i.e. routing int operands through `Double` after all) ALSO left
     this test green, because `10000000000` happens to be exactly
     representable as a `Double` and round-trips correctly either way.
     Only a second new test, `TestLargeIntFloorDivAndModBothIntPathStaysExact`'s
     `9007199254740993 // 1`/`9007199254740993 % 2` (2^53+1, NOT exactly
     representable as a `Double`), failed under that specific reversion.
3. **Divide-by-zero exception class, `divisibleby` only.** `9 is
   divisibleby 0` must raise (ground-truthed: `ZeroDivisionError`
   upstream, for both the all-int and any-float-operand forms), but the
   original exact-Int64 fast path only checked for zero when *both*
   operands were int/bool -- a float operand (`9.0 is divisibleby 0`)
   fell through to `PyFloorDiv`'s own division, which still raises, but
   as `EZeroDivide`, not `EGingerEvalError` (the exception class every
   other `is`/filter error in this unit uses). Fixed by hoisting one
   zero check before either arithmetic path. Mutation-confirmed: removing
   the hoisted check reproduced `EZeroDivide` escaping for the
   float-operand case.
4. **`odd` was `not even`, not `value % 2 == 1`.** These agree for every
   integer but diverge for a non-integral float: ground-truthed
   `3.5 is odd` and `3.5 is even` are *both* `False` upstream (`3.5 % 2 ==
   1.5`, neither `0` nor `1`), but the original `not IsModZero(...)`
   implementation made `3.5 is odd` wrongly `True`. Fixed by
   generalizing `IsModZero` into `ModEquals(A, B, Target)` and having
   `odd` ask for `Target = 1` directly instead of negating `even`'s
   `Target = 0` check. Mutation-confirmed: reverting `TestOdd` to
   `not ModEquals(..., 0)` reproduced `3.5 is odd` flipping to `True`.

   The exact-Int64 path DID change as part of this, and needed its own
   fix: `Target = 1` means the int path now calls `PyModInt(AI, BI)`
   (Python modulo, sign of divisor) instead of the original `AI mod BI
   = 0` (Pascal's native `mod`, sign of dividend) -- these two still
   agree for `Target = 0` but not for `Target = 1`, since
   `-3 mod 2 = -1` in Pascal while Python's `-3 % 2 = 1`.
   Ground-truthed `-3 is odd` is `True` upstream; using Pascal's native
   `mod` there instead of `PyModInt` would make it wrongly `False`.
   Mutation-confirmed (`TestOddWorksOnNegativeIntegers`): reverting
   `PyModInt` to a plain `A mod B` reproduced the flip, and also broke
   the pre-existing `TestModNegative`, confirming this is the same
   Pascal-`mod`-vs-Python-`%` sign distinction ADR-0004 already fixed
   for the `%` operator itself -- `ModEquals` would otherwise have
   silently regressed it for `odd`.
5. **The 6 symbol test aliases were skipped on a wrong premise.** An
   earlier draft of this ADR omitted `==`/`!=`/`<`/`<=`/`>`/`>=` from
   upstream's `TESTS` dict as "compiler-internal" (i.e. only ever
   produced by parsing `==`/etc., never looked up by name). Ground-
   truthed this is wrong: `[1,2,3,4]|select(">", 2)|list` returns
   `[3, 4]` upstream, meaning `select()`/`selectattr()` (a future ADR)
   look tests up by these symbol names too. Fixed by registering all 6
   against the existing `TestEq`/`TestNe`/`TestLt`/`TestLe`/`TestGt`/
   `TestGe` functions.
6. **Divide-by-zero exception class, the plain `//`/`%`/`/` operators
   too.** Ground-truthed: `9 // 0`, `9 % 0`, `9 / 0`, and `9.0 // 0` all
   raise `ZeroDivisionError` upstream, same as the `divisibleby` test
   above -- but `GingerEval.pas`'s binary-op evaluator had no equivalent
   zero check, so these raised FPC's native `EZeroDivide`/`EDivByZero`
   instead of `EGingerEvalError`. Fixed by adding the same hoisted
   zero check to `div`/`floordiv`/`mod` in `EvalBinary`. Mutation-
   confirmed: removing the `div` check reproduced `EZeroDivide` escaping.
7. **Large-int equality/ordering lost precision above 2^53.**
   `GingerValuesEqual`/`GingerCompareNumeric` compared any two numeric
   operands (including two exact `gvInt`s) via `Double`, so
   `9007199254740993 == 9007199254740992` came back `True` (both round
   to the same `Double`) where upstream's exact Python-int comparison
   gives `False`. This predates this ADR but was surfaced by hardening
   the comparison-test aliases against real numbers. Fixed by adding an
   exact-`Int64` fast path (`GingerNumAsInt`) to both functions when
   both operands are `gvInt`/`gvBool`, falling back to `Double` only for
   float operands. Mutation-confirmed: reverting the fast path
   reproduced the `True`/`False` flip exactly.

## Tests
27 new cases across `TestGingerEval.pas` (`50` total in that suite),
covering every test above plus all seven bugs (each pinned by a test
that was mutation-confirmed to fail under the pre-fix code):
`TestEvenOddWorkOnFloatAndBoolNotJustInt`,
`TestOddExactAboveDoublePrecisionLimit` (2^53+1 and `5000000000.0`),
`TestEvenOnNonNumberRaises`, `TestDivisibleByZeroRaises` (both int and
float operand forms), `TestDivisibleByWorksOnFloatToo`,
`TestBooleanTrueFalse`, `TestIntegerExcludesBool`, `TestFloatTest`,
`TestNumberIncludesBoolAndFloat`, `TestStringTest`,
`TestMappingTestExcludesNamespaceAndList`, `TestCallableTest` (incl. the
Undefined/bare-global positive cases), `TestEscapedTestTracksSafeFlag`,
`TestSequenceIncludesUndefinedExcludesScalars`,
`TestIterableIncludesUndefinedExcludesNone`,
`TestLowerUpperRequireACasedCharacter`,
`TestSameAsForSingletonsAndNamespaceIdentity` (incl. the three
cross-kind regression cases), `TestFilterAndTestExistenceChecks`,
`TestComparisonTestAliasesMatchOperators`, `TestInTestMatchesInOperator`,
`TestLargeFloorDivAndModStayExact`, `TestOddOnNonIntegralFloatIsNeitherOddNorEven`
(bug #4), `TestFloorDivAndModOnFloatOperandsStayExact` (bug #2's
float-path pin, see the correction above), `TestComparisonSymbolAliasesMatchOperators`
(bug #5, via `GingerLookupTest` directly -- Ginger has no `select()`
yet to exercise this through a template), `TestDivisionByZeroRaisesOnAllThreeOperators`
(bug #6), `TestLargeIntEqualityAndOrderingStayExact` (bug #7),
`TestLargeIntFloorDivAndModBothIntPathStaysExact` (bug #2's `BothInt`
pin), `TestOddWorksOnNegativeIntegers` (bug #4's `PyModInt` pin).

A further 8 cases, ported verbatim from upstream's
`tests/test_tests.py` (fetched live, not from memory) and actually run
-- not just read and reasoned about -- were added to
`TestGingerRender.pas` (`300` total in that suite; `448` total across
the whole project test suite): `TestUpstreamEqualToTest`
(`test_equalto`), `TestUpstreamCompareAliasesTest`
(`test_compare_aliases`, all 12 parametrized cases), `TestUpstreamSameAsTest`
(`test_sameas`), `TestUpstreamSameAsNoParenForArg1`
(`test_no_paren_for_arg1`), `TestUpstreamEscapedTest` (`test_escaped`,
with real `Ctx.Autoescape := True` and `y` bound via `GingerSafeStr`,
matching `Markup(...)`), `TestUpstreamGreaterThanTest`
(`test_greaterthan`), `TestUpstreamLessThanTest` (`test_lessthan`),
`TestUpstreamInTest` (`test_in`, with a one-character deviation from
verbatim: a space added before the closing `}}` on the two dict-literal
cases -- see the real tag-lexer gap this surfaced, logged below). All
pass.

## Consequences
- `is boolean`/`false`/`true`/`integer`/`float`/`number`/`string`/
  `mapping`/`callable`/`escaped`/`sequence`/`iterable`/`lower`/`upper`/
  `sameas`/`divisibleby`/`filter`/`test`/`eq`/`ne`/`gt`/`ge`/`lt`/`le`/
  `in` (and every upstream alias) now work. `select`/`reject`/
  `selectattr`/`rejectattr` (next, in the filters cluster) can now
  reference any of these by name.
- **`sameas` is a documented, same-kind-only approximation of real
  object identity for every kind except `gvNamespace`** (ADR-0039's one
  genuine reference kind, which gets real pointer identity). Ginger
  copies ints/strings/lists/dicts by value, so it has no identity to
  compare for them at all -- and CPython's own small-int/short-string
  caching, which `sameas` normally exploits for scalars, is itself an
  implementation detail, not a language guarantee. The same-kind guard
  (fixed above) makes this exact for the canonical real-world uses
  (`is sameas none`/`false`/`true`), since Ginger has only one value per
  Kind+content for those three; it is NOT real identity for two
  separately-built equal lists/dicts/ints (always same-kind value
  equality, never true aliasing-awareness the way Python's `is` is).
- **Pre-existing deviation, not introduced or fixed here, now reachable
  through `is eq`/`is ne`/`is in`**: `GingerValuesEqual` treats
  `gvUndefined` and `gvNone` as equal to each other. Ground-truthed as
  `False` upstream (`Undefined.__eq__` is `type(self) is type(other)`,
  and `Undefined`/`NoneType` are different types). Logged here because
  this ADR is what first exposes it through the test-alias surface
  (`none_var is eq missing_name`), not because this ADR caused it.
- **Test kwargs are evaluated by the parser/evaluator and then silently
  dropped**: `TGingerTestFunc` only takes positional `Args`, so
  `x is divisibleby(num=3)` raises "requires one argument" instead of
  resolving the keyword. None of the 39 upstream tests actually need
  keyword arguments (confirmed from `tests.py`'s own signatures), so
  this is inert today, not a functional gap -- logged in case a
  user-registered custom test ever wants one.
- **Unknown test names raise at render time only, never parse time**,
  even for a template-wide-unreachable name. Upstream's own behavior
  here is itself inconsistent (`{{ x is f }}` raises immediately from
  `env.from_string()`, but `{% if x is defined %}{{ x is f }}{% endif
  %}` only raises once actually rendered with `x` defined, per
  `test_name_undefined`/`test_name_undefined_in_if` in upstream's own
  test suite) -- Ginger's simpler, uniform "always at evaluation time"
  rule preserves the useful half of that (the
  `{% if 'x' is test %}...{% endif %}` existence-guard idiom still
  works, since the guarded branch's test name is never evaluated unless
  the guard passes) without replicating the inconsistency.
- **`GingerRegisterTest` is one process-wide registry, not scoped per
  `TGingerEnvironment`** (same shape as filters, established in
  ADR-0038) -- upstream's `env.tests['matching'] = ...` registers onto
  one `Environment` instance; Ginger's equivalent registers globally.
  Not new to this ADR, not fixed here.
- **Not pursued here** (Ginger has no type for either): bigint tests
  (`(10 ** 100) is integer/float/number`, upstream's own exact-type
  distinction beyond `Int64`'s range) and `complex is number`.
- **`select`/`reject`/`selectattr`/`rejectattr` still don't exist**
  (the next, filters-cluster ADR this one was explicitly ordered
  ahead of) -- the 6 symbol test aliases (bug #5 above) are registered
  and reachable via `GingerLookupTest` today, but have no filter that
  calls them yet.
- **Real, pre-existing tag-lexer/parser gap found while porting
  `test_in` verbatim, NOT fixed here**: upstream parses a dict literal
  immediately followed by the output tag's closing `}}` with no space
  (`{{ "foo" is in {"foo": 1}}}`) just fine. The identical text raises
  `EGingerParseError` ("expected \",\" but found \"\"") in Ginger --
  and critically, that parse error itself leaks: the heap-block count
  that stays at the project's standing 0-unfreed invariant for every
  other parse-error test in the suite does not for this one, meaning
  some of the AST nodes, tokens, or strings allocated while parsing the
  nested dict literal are never freed once the exception propagates out
  of it. Both are real bugs, out of this ADR's scope (lexer/parser, not
  test-registry), logged here rather than fixed blind -- addressed
  separately in ADR-0041. `TestUpstreamInTest` above uses a
  one-space-added, non-verbatim form to keep exercising the actual
  `is in` dict-membership semantics without hitting either bug.
