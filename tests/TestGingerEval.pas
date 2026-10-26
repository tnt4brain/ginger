unit TestGingerEval;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry,
  GingerValue, GingerContext, GingerAst, GingerParser, GingerFilters, GingerEval;

type
  TTestGingerEval = class(TTestCase)
  private
    Ctx: TGingerContext;
    function Eval(const Source: string): TGingerValue;
    function EvalStr(const Source: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    // Python floor-division/modulo semantics, not Pascal's -- see ADR-0004.
    procedure TestFloorDivPositive;
    procedure TestLargeFloorDivAndModStayExact;
    procedure TestFloorDivNegative;
    procedure TestModPositive;
    procedure TestModNegative;
    procedure TestDivAlwaysFloat;
    procedure TestPow;
    procedure TestFloatDisplayHasPoint;
    procedure TestConcatOperator;
    procedure TestChainedComparison;
    procedure TestInOperatorString;
    procedure TestInOperatorList;
    procedure TestConditionalExpression;
    procedure TestUndefinedNameRendersEmpty;
    procedure TestUndefinedIsFalsy;
    procedure TestNumericCrossEquality;
    procedure TestFilterUpper;
    procedure TestFilterDefaultOnUndefined;
    procedure TestFilterDefaultOnDefinedSkipsFallback;
    procedure TestListLiteralAndGetItem;
    procedure TestDictLiteralAndGetAttr;
    procedure TestNegativeListIndex;
    procedure TestTestDefined;
    // ADR-0040: the "is" test registry gap vs. real Jinja's DEFAULT_TESTS.
    procedure TestEvenOddWorkOnFloatAndBoolNotJustInt;
    procedure TestOddExactAboveDoublePrecisionLimit;
    procedure TestEvenOnNonNumberRaises;
    procedure TestDivisibleByZeroRaises;
    procedure TestDivisibleByWorksOnFloatToo;
    procedure TestBooleanTrueFalse;
    procedure TestIntegerExcludesBool;
    procedure TestFloatTest;
    procedure TestNumberIncludesBoolAndFloat;
    procedure TestStringTest;
    procedure TestMappingTestExcludesNamespaceAndList;
    procedure TestCallableTest;
    procedure TestEscapedTestTracksSafeFlag;
    procedure TestSequenceIncludesUndefinedExcludesScalars;
    procedure TestIterableIncludesUndefinedExcludesNone;
    procedure TestLowerUpperRequireACasedCharacter;
    procedure TestSameAsForSingletonsAndNamespaceIdentity;
    procedure TestFilterAndTestExistenceChecks;
    procedure TestComparisonTestAliasesMatchOperators;
    procedure TestInTestMatchesInOperator;
    procedure TestOddOnNonIntegralFloatIsNeitherOddNorEven;
    procedure TestFloorDivAndModOnFloatOperandsStayExact;
    procedure TestComparisonSymbolAliasesMatchOperators;
    procedure TestDivisionByZeroRaisesOnAllThreeOperators;
    procedure TestLargeIntEqualityAndOrderingStayExact;
    procedure TestLargeIntFloorDivAndModBothIntPathStaysExact;
    procedure TestOddWorksOnNegativeIntegers;
  end;

implementation

function TTestGingerEval.Eval(const Source: string): TGingerValue;
var
  Node: TGingerNode;
begin
  Node := GingerParseExpr(Source);
  try
    Result := GingerEvalExpr(Node, Ctx);
  finally
    Node.Free;
  end;
end;

function TTestGingerEval.EvalStr(const Source: string): string;
begin
  Result := GingerToDisplayString(Eval(Source));
end;

procedure TTestGingerEval.SetUp;
begin
  GingerRegisterBuiltins;
  Ctx := TGingerContext.Create;
end;

procedure TTestGingerEval.TearDown;
begin
  Ctx.Free;
end;

procedure TTestGingerEval.TestFloorDivPositive;
begin
  AssertEquals('3', EvalStr('7 // 2'));
end;

// ADR-0040: found while hardening even/odd/divisibleby -- the old
// PyFloorDiv (`Floor(A / B)`) silently wrapped for any quotient at or
// beyond 2^31 (Math.Floor's result lands in a 32-bit Integer in objfpc
// mode): "10000000000 // 3" came back -961633963, exactly 2^32 off from
// the correct 3333333333.
//
// This test does NOT pin either of ADR-0040's two related fixes on its
// own, for two separate reasons (each mutation-confirmed): both
// operands are int, so this routes through the BothInt/PyFloorDivInt
// path and never reaches PyFloorDiv at all -- see
// TestFloorDivAndModOnFloatOperandsStayExact for that pin; and
// 10000000000 happens to be exactly representable as a Double, so even
// reverting BothInt itself to route through Double leaves this one
// green -- see TestLargeIntFloorDivAndModBothIntPathStaysExact for that
// pin, which uses 9007199254740993 (2^53+1) instead.
procedure TTestGingerEval.TestLargeFloorDivAndModStayExact;
begin
  AssertEquals('3333333333', EvalStr('10000000000 // 3'));
  AssertEquals('1', EvalStr('10000000000 % 3'));
  AssertEquals('-3333333334', EvalStr('-10000000000 // 3'));
end;

procedure TTestGingerEval.TestFloorDivNegative;
begin
  // Python: -7 // 2 == -4 (rounds toward -inf), not -3 (Pascal's div).
  AssertEquals('-4', EvalStr('-7 // 2'));
end;

procedure TTestGingerEval.TestModPositive;
begin
  AssertEquals('1', EvalStr('7 % 2'));
end;

procedure TTestGingerEval.TestModNegative;
begin
  // Python: -7 % 2 == 1 (sign of divisor), not -1 (Pascal's mod).
  AssertEquals('1', EvalStr('-7 % 2'));
end;

procedure TTestGingerEval.TestDivAlwaysFloat;
begin
  AssertEquals('2.0', EvalStr('4 / 2'));
end;

procedure TTestGingerEval.TestPow;
begin
  AssertEquals('1024', EvalStr('2 ** 10'));
end;

procedure TTestGingerEval.TestFloatDisplayHasPoint;
begin
  AssertEquals('1.0', GingerToDisplayString(GingerFloat(1.0)));
end;

procedure TTestGingerEval.TestConcatOperator;
begin
  AssertEquals('ab', EvalStr('"a" ~ "b"'));
end;

procedure TTestGingerEval.TestChainedComparison;
begin
  AssertEquals('True', EvalStr('1 < 2 < 3'));
  AssertEquals('False', EvalStr('1 < 2 < 1'));
end;

procedure TTestGingerEval.TestInOperatorString;
begin
  AssertEquals('True', EvalStr('"a" in "abc"'));
  AssertEquals('False', EvalStr('"z" in "abc"'));
end;

procedure TTestGingerEval.TestInOperatorList;
begin
  AssertEquals('True', EvalStr('2 in [1, 2, 3]'));
  AssertEquals('False', EvalStr('9 in [1, 2, 3]'));
end;

procedure TTestGingerEval.TestConditionalExpression;
begin
  AssertEquals('1', EvalStr('1 if true else 2'));
  AssertEquals('2', EvalStr('1 if false else 2'));
end;

procedure TTestGingerEval.TestUndefinedNameRendersEmpty;
begin
  AssertEquals('', EvalStr('missing_name'));
end;

procedure TTestGingerEval.TestUndefinedIsFalsy;
begin
  AssertFalse(GingerIsTruthy(Ctx.GetVar('missing_name')));
end;

procedure TTestGingerEval.TestNumericCrossEquality;
begin
  // Jinja's test_complete: c == d where c=42, d=42.0 must be True.
  AssertEquals('True', EvalStr('42 == 42.0'));
end;

procedure TTestGingerEval.TestFilterUpper;
begin
  AssertEquals('ABC', EvalStr('"abc"|upper'));
end;

procedure TTestGingerEval.TestFilterDefaultOnUndefined;
begin
  AssertEquals('x', EvalStr('missing_name|default("x")'));
end;

procedure TTestGingerEval.TestFilterDefaultOnDefinedSkipsFallback;
begin
  Ctx.SetVar('a', GingerStr('present'));
  AssertEquals('present', EvalStr('a|default("x")'));
end;

procedure TTestGingerEval.TestListLiteralAndGetItem;
begin
  AssertEquals('2', EvalStr('[1, 2, 3][1]'));
end;

procedure TTestGingerEval.TestDictLiteralAndGetAttr;
begin
  AssertEquals('42', EvalStr('{"bar": 42}.bar'));
end;

procedure TTestGingerEval.TestNegativeListIndex;
begin
  AssertEquals('3', EvalStr('[1, 2, 3][-1]'));
end;

procedure TTestGingerEval.TestTestDefined;
begin
  Ctx.SetVar('a', GingerInt(1));
  AssertEquals('True', EvalStr('a is defined'));
  AssertEquals('False', EvalStr('missing_name is defined'));
end;

// Ground-truthed against real Jinja (E:\Python): "4.0 is even" -> True,
// "True is even" -> False -- plain "%", not an int-only check.
procedure TTestGingerEval.TestEvenOddWorkOnFloatAndBoolNotJustInt;
begin
  AssertEquals('True', EvalStr('4.0 is even'));
  AssertEquals('False', EvalStr('true is even'));
  AssertEquals('True', EvalStr('true is odd'));
  AssertEquals('True', EvalStr('3.0 is odd'));
end;

// Mutation-confirmed (ADR-0040): routing this through Double (as PyMod
// would) loses precision above 2^53 and flips this to "False" -- must
// stay on exact Int64 "mod" when both operands are int/bool.
procedure TTestGingerEval.TestOddExactAboveDoublePrecisionLimit;
begin
  AssertEquals('True', EvalStr('9007199254740993 is odd'));
  AssertEquals('True', EvalStr('5000000000.0 is even'));
end;

// Ground-truthed: "'x' is even" raises TypeError upstream.
procedure TTestGingerEval.TestEvenOnNonNumberRaises;
begin
  try
    EvalStr('"x" is even');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestDivisibleByWorksOnFloatToo;
begin
  AssertEquals('True', EvalStr('9 is divisibleby 3'));
  AssertEquals('True', EvalStr('9.0 is divisibleby 3'));
  AssertEquals('False', EvalStr('10 is divisibleby 3'));
end;

// Mutation-confirmed (ADR-0040): without the hoisted zero check, a
// float-operand divisor of zero still raises, but as EZeroDivide (from
// PyFloorDiv's own division), not EGingerEvalError -- callers expect the
// same exception class every other "is"/filter error in this unit uses.
procedure TTestGingerEval.TestDivisibleByZeroRaises;
begin
  try
    EvalStr('9 is divisibleby 0');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
  try
    EvalStr('9.0 is divisibleby 0');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestBooleanTrueFalse;
begin
  AssertEquals('True', EvalStr('true is boolean'));
  AssertEquals('False', EvalStr('1 is boolean'));
  AssertEquals('True', EvalStr('false is false'));
  AssertEquals('True', EvalStr('true is true'));
  AssertEquals('False', EvalStr('true is false'));
end;

// Ground-truthed: "True is integer" -> False (upstream excludes bool).
procedure TTestGingerEval.TestIntegerExcludesBool;
begin
  AssertEquals('True', EvalStr('3 is integer'));
  AssertEquals('False', EvalStr('true is integer'));
  AssertEquals('False', EvalStr('3.0 is integer'));
end;

procedure TTestGingerEval.TestFloatTest;
begin
  AssertEquals('True', EvalStr('3.0 is float'));
  AssertEquals('False', EvalStr('3 is float'));
end;

procedure TTestGingerEval.TestNumberIncludesBoolAndFloat;
begin
  AssertEquals('True', EvalStr('3 is number'));
  AssertEquals('True', EvalStr('3.0 is number'));
  AssertEquals('True', EvalStr('true is number'));
  AssertEquals('False', EvalStr('"3" is number'));
end;

procedure TTestGingerEval.TestStringTest;
begin
  AssertEquals('True', EvalStr('"x" is string'));
  AssertEquals('False', EvalStr('3 is string'));
end;

// Ground-truthed (ADR-0039): Namespace has no Mapping base, so "is
// mapping" is False for it, same as for a list.
procedure TTestGingerEval.TestMappingTestExcludesNamespaceAndList;
begin
  AssertEquals('True', EvalStr('{"a": 1} is mapping'));
  AssertEquals('False', EvalStr('[1, 2] is mapping'));
  Ctx.SetVar('ns', Eval('namespace()'));
  AssertEquals('False', EvalStr('ns is mapping'));
end;

// Ground-truthed: upstream's default Undefined defines __call__ (raising
// when actually called, same shape as the __getitem__ that makes it a
// "sequence" too), so "is callable" is True for it, not just for a real
// callable like the "range" global itself.
procedure TTestGingerEval.TestCallableTest;
begin
  Ctx.SetVar('ns', Eval('namespace()'));
  AssertEquals('False', EvalStr('ns is callable'));
  AssertEquals('False', EvalStr('3 is callable'));
  AssertEquals('True', EvalStr('missing_name is callable'));
  AssertEquals('True', EvalStr('range is callable'));
end;

procedure TTestGingerEval.TestEscapedTestTracksSafeFlag;
begin
  AssertEquals('True', EvalStr('("<b>"|safe) is escaped'));
  AssertEquals('False', EvalStr('"<b>" is escaped'));
end;

// Ground-truthed: upstream's default Undefined defines a 0-length
// __len__ and a (present, though raising-on-call) __getitem__, so
// test_sequence's attribute-only probe passes for it too.
procedure TTestGingerEval.TestSequenceIncludesUndefinedExcludesScalars;
begin
  AssertEquals('True', EvalStr('"abc" is sequence'));
  AssertEquals('True', EvalStr('[1, 2] is sequence'));
  AssertEquals('True', EvalStr('{"a": 1} is sequence'));
  AssertEquals('True', EvalStr('missing_name is sequence'));
  AssertEquals('False', EvalStr('5 is sequence'));
  AssertEquals('False', EvalStr('none is sequence'));
end;

// Ground-truthed: default Undefined's __iter__ yields nothing rather
// than raising, so it IS iterable; none is not.
procedure TTestGingerEval.TestIterableIncludesUndefinedExcludesNone;
begin
  AssertEquals('True', EvalStr('[1, 2] is iterable'));
  AssertEquals('True', EvalStr('missing_name is iterable'));
  AssertEquals('False', EvalStr('none is iterable'));
end;

// Ground-truthed: str.islower()/.isupper() need at least one cased
// character -- "123" is lower -> False, not True.
procedure TTestGingerEval.TestLowerUpperRequireACasedCharacter;
begin
  AssertEquals('True', EvalStr('"abc" is lower'));
  AssertEquals('False', EvalStr('"123" is lower'));
  AssertEquals('False', EvalStr('"ABC" is lower'));
  AssertEquals('True', EvalStr('"ABC" is upper'));
  AssertEquals('False', EvalStr('"123" is upper'));
  AssertEquals('False', EvalStr('5 is lower'));
end;

// ADR-0040's documented deviation: Ginger has no real object identity
// for scalars, so "sameas" falls back to value equality there -- which
// already matches upstream exactly for the canonical doc examples
// (none/true/false, each a single value per Kind+content in Ginger).
// Namespace (ADR-0039's one true-reference kind) gets real identity.
// Mutation-confirmed (ADR-0040): dropping the "Value.Kind <> Args[0].Kind"
// guard and falling straight through to GingerValuesEqual (which
// cross-compares int/float/bool numerically) makes every one of the
// three negative cases below wrongly True -- ground-truthed against
// real Jinja, all three are False upstream ("foo is sameas false"
// exists precisely to tell False apart from 0).
procedure TTestGingerEval.TestSameAsForSingletonsAndNamespaceIdentity;
begin
  AssertEquals('True', EvalStr('none is sameas none'));
  AssertEquals('True', EvalStr('false is sameas false'));
  AssertEquals('False', EvalStr('true is sameas false'));
  AssertEquals('False', EvalStr('0 is sameas false'));
  AssertEquals('False', EvalStr('1 is sameas true'));
  AssertEquals('False', EvalStr('1 is sameas 1.0'));
  Ctx.SetVar('ns', Eval('namespace()'));
  AssertEquals('True', EvalStr('ns is sameas ns'));
  AssertEquals('False', EvalStr('namespace() is sameas namespace()'));
end;

procedure TTestGingerEval.TestFilterAndTestExistenceChecks;
begin
  // "upper" exercises the eval-ctx filter registry, "default" the plain one.
  AssertEquals('True', EvalStr('"upper" is filter'));
  AssertEquals('True', EvalStr('"default" is filter'));
  AssertEquals('False', EvalStr('"markdown" is filter'));
  AssertEquals('True', EvalStr('"odd" is test'));
  AssertEquals('False', EvalStr('"nope" is test'));
end;

procedure TTestGingerEval.TestComparisonTestAliasesMatchOperators;
begin
  AssertEquals('True', EvalStr('3 is eq 3'));
  AssertEquals('True', EvalStr('3 is equalto 3'));
  AssertEquals('True', EvalStr('3 is ne 4'));
  AssertEquals('True', EvalStr('3 is gt 2'));
  AssertEquals('True', EvalStr('3 is greaterthan 2'));
  AssertEquals('True', EvalStr('3 is ge 3'));
  AssertEquals('True', EvalStr('2 is lt 3'));
  AssertEquals('True', EvalStr('2 is lessthan 3'));
  AssertEquals('True', EvalStr('3 is le 3'));
end;

procedure TTestGingerEval.TestInTestMatchesInOperator;
begin
  AssertEquals('True', EvalStr('2 is in [1, 2, 3]'));
  AssertEquals('False', EvalStr('9 is in [1, 2, 3]'));
  AssertEquals('True', EvalStr('"a" is in "abc"'));
end;

// Ground-truthed (ADR-0040): "3.5 is odd" and "3.5 is even" are BOTH False
// upstream -- test_odd is literally "value % 2 == 1", not "not even", and
// 3.5 % 2 == 1.5 (neither 0 nor 1). Mutation-confirmed: reverting TestOdd
// to "not IsModZero(...)" flips the first assertion to True.
procedure TTestGingerEval.TestOddOnNonIntegralFloatIsNeitherOddNorEven;
begin
  AssertEquals('False', EvalStr('3.5 is odd'));
  AssertEquals('False', EvalStr('3.5 is even'));
end;

// Ground-truthed (ADR-0040): "10000000000.0 // 3" == 3333333333.0 and
// "10000000000.0 % 3" == 1.0 upstream. Pins PyFloorDiv's Double path
// specifically -- unlike TestLargeFloorDivAndModStayExact above, whose
// int operands route through the separate PyFloorDivInt/PyModInt path
// and would stay green even if PyFloorDiv itself regressed to the old
// Math.Floor-based 32-bit-wrapping implementation.
procedure TTestGingerEval.TestFloorDivAndModOnFloatOperandsStayExact;
begin
  AssertEquals('True', EvalStr('(10000000000.0 // 3) == 3333333333'));
  AssertEquals('True', EvalStr('(10000000000.0 % 3) == 1'));
end;

// Ground-truthed (ADR-0040): "[1,2,3,4]|select('>', 2)|list" works
// upstream, meaning select()/selectattr() look up tests by these symbol
// names too, not just the word aliases (gt/greaterthan/etc). Ginger has
// no select()/selectattr() filter yet (a future ADR), so this exercises
// the registry directly via GingerLookupTest, the same lookup select()
// will eventually use.
procedure TTestGingerEval.TestComparisonSymbolAliasesMatchOperators;
var
  Func: TGingerTestFunc;

  procedure CheckSymbol(const Sym: string; const AVal, BVal: Integer; Expected: Boolean);
  begin
    AssertTrue('"' + Sym + '" should be registered', GingerLookupTest(Sym, Func));
    AssertEquals(Sym, Expected, Func(GingerInt(AVal), [GingerInt(BVal)]));
  end;

begin
  CheckSymbol('==', 3, 3, True);
  CheckSymbol('!=', 3, 4, True);
  CheckSymbol('>', 3, 2, True);
  CheckSymbol('>=', 3, 3, True);
  CheckSymbol('<', 2, 3, True);
  CheckSymbol('<=', 3, 3, True);
end;

// Ground-truthed (ADR-0040): "9 // 0", "9 % 0" and "9 / 0" all raise
// ZeroDivisionError upstream (as does "9.0 // 0") -- left to FPC's own
// zero-divide behavior these would raise EZeroDivide/EDivByZero instead,
// the wrong exception class for callers expecting EGingerEvalError.
procedure TTestGingerEval.TestDivisionByZeroRaisesOnAllThreeOperators;
begin
  try
    EvalStr('9 // 0');
    Fail('expected EGingerEvalError for //');
  except
    on E: EGingerEvalError do ;
  end;
  try
    EvalStr('9 % 0');
    Fail('expected EGingerEvalError for %');
  except
    on E: EGingerEvalError do ;
  end;
  try
    EvalStr('9 / 0');
    Fail('expected EGingerEvalError for /');
  except
    on E: EGingerEvalError do ;
  end;
end;

// Ground-truthed (ADR-0040): "9007199254740993 == 9007199254740992" is
// False upstream (exact Python int comparison) even though both values
// round to the same Double -- GingerValuesEqual/GingerCompareNumeric must
// compare two int/bool operands via exact Int64, not via Double.
procedure TTestGingerEval.TestLargeIntEqualityAndOrderingStayExact;
begin
  AssertEquals('False', EvalStr('9007199254740993 == 9007199254740992'));
  AssertEquals('True', EvalStr('9007199254740993 > 9007199254740992'));
end;

// Ground-truthed (ADR-0040, advisor-flagged gap in the original
// TestLargeFloorDivAndModStayExact above): "9007199254740993 // 1" ==
// 9007199254740993 and "9007199254740993 % 2" == 1 upstream. Unlike
// 10000000000 (exactly representable as a Double), 9007199254740993 is
// 2^53+1 and is NOT exactly representable as a Double, so this pins
// the BothInt/PyFloorDivInt/PyModInt path in GingerEval.pas's EvalBinary
// specifically -- the older test above stays green even if that path
// regressed back to routing through Double, because every value in it
// happens to survive the round-trip exactly.
procedure TTestGingerEval.TestLargeIntFloorDivAndModBothIntPathStaysExact;
begin
  AssertEquals('9007199254740993', EvalStr('9007199254740993 // 1'));
  AssertEquals('1', EvalStr('9007199254740993 % 2'));
end;

// Ground-truthed (ADR-0040 bug #4 correction): "-3 is odd" is True
// upstream (-3 % 2 == 1, sign of divisor) -- pins that ModEquals' exact-
// Int64 path uses PyModInt (Python modulo semantics), not Pascal's
// native "mod" (-3 mod 2 == -1 in Pascal, which would make this False).
procedure TTestGingerEval.TestOddWorksOnNegativeIntegers;
begin
  AssertEquals('True', EvalStr('-3 is odd'));
  AssertEquals('False', EvalStr('-3 is even'));
end;

initialization
  RegisterTest(TTestGingerEval);

end.
