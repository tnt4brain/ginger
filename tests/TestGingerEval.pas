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
    // ADR-0042: filters-parity group A.
    procedure TestFilterDefaultBooleanAcceptedPositionally;
    procedure TestFilterAbs;
    procedure TestFilterIntParsesWithBaseAndFallsBackThroughFloat;
    procedure TestFilterIntDefaultOnUnparseable;
    procedure TestFilterFloat;
    procedure TestFilterString;
    procedure TestFilterTrim;
    procedure TestFilterCenter;
    procedure TestFilterIndentDefaultSkipsFirstAndBlank;
    procedure TestFilterIndentFirstAndBlank;
    procedure TestFilterReverseListAndDict;
    procedure TestFilterListOnStringDictUndefined;
    procedure TestFilterTruncate;
    procedure TestFilterFileSizeFormat;
    procedure TestFilterWordCount;
    procedure TestFilterWordCountEmDashIsNotAWordCharacter;
    procedure TestFilterIntOverflowRaises;
    procedure TestFilterIntFloatFallbackOverflowRaises;
    // ADR-0042: Safe/Undefined edge cases flagged by review.
    procedure TestFilterIntFloatFileSizeFormatRaiseOnUndefined;
    procedure TestFilterReverseOnUndefinedIsEmpty;
    procedure TestFilterTrimCodepointAwareNotByteAware;
    procedure TestFilterFileSizeFormatOnNumericString;
    // ADR-0042: binder error paths.
    procedure TestBinderTooManyPositionalArgsRaises;
    procedure TestBinderUnknownKeywordRaises;
    procedure TestBinderDuplicateArgumentRaises;
    // ADR-0043: filters-parity group B.
    procedure TestFilterSum;
    procedure TestFilterSumWithStartKeyword;
    procedure TestFilterSumWithAttribute;
    procedure TestFilterMinMax;
    procedure TestFilterMinMaxOnEmptyListIsUndefined;
    procedure TestFilterMinCaseInsensitiveByDefault;
    procedure TestFilterUniqueCaseInsensitiveByDefault;
    procedure TestFilterUniqueCaseSensitive;
    procedure TestFilterSortAscendingCaseInsensitive;
    procedure TestFilterSortReverseKeepsTiesInOriginalOrder;
    procedure TestFilterDictSortByKeyAscending;
    procedure TestFilterDictSortByValueAscending;
    procedure TestFilterDictSortByKeyReverse;
    procedure TestFilterBatchWithAndWithoutFill;
    procedure TestFilterSliceWithAndWithoutFill;
    procedure TestFilterRandomOnEmptyListIsUndefined;
    procedure TestFilterRandomReturnsAnElementOfTheList;
    // ADR-0044: filters-parity group C.
    procedure TestFilterAttrOnDictAndNamespace;
    procedure TestFilterAttrNeverFallsBackToItemLookup;
    procedure TestFilterMapWithAttribute;
    procedure TestFilterMapWithAttributeDefault;
    procedure TestFilterSelectAttrNoTestUsesTruthiness;
    procedure TestFilterRejectAttrNoTestUsesTruthiness;
    procedure TestFilterSelectAttrWithNamedTest;
    procedure TestFilterSelectRejectAttrOnEmptyOrUndefinedIsEmpty;
    procedure TestFilterGroupByReportsFirstOccurrenceCase;
    procedure TestFilterSortWithAttribute;
    procedure TestFilterSortWithMultiAttributeBreaksTies;
    procedure TestFilterMinMaxWithAttribute;
    procedure TestFilterUniqueWithAttribute;
    procedure TestFilterSumWithAttributeUndefinedMemberRaises;
    // ADR-0045: filters-parity group D.
    procedure TestFilterSelectWithTest;
    procedure TestFilterRejectWithTest;
    procedure TestFilterSelectNoTestUsesTruthiness;
    procedure TestFilterSelectRejectOnEmptyOrUndefinedIsEmpty;
    procedure TestFilterSelectWithTestArgument;
    procedure TestFilterMapWithFilterName;
    procedure TestFilterMapWithFilterNameAndArgument;
    // ADR-0046: filters-parity group E.
    procedure TestFilterRoundCommonOnFloat;
    procedure TestFilterRoundCeilAndFloor;
    procedure TestFilterRoundCommonOnIntIsNoOp;
    procedure TestFilterRoundCeilPromotesIntToFloat;
    procedure TestFilterRoundInvalidMethodRaises;
    procedure TestFilterFormatPositional;
    procedure TestFilterFormatLiteralPercent;
    procedure TestFilterFormatKeywordArgsRaises;
    procedure TestFilterToJsonScalarsAndCollections;
    procedure TestFilterToJsonSortsDictKeys;
    procedure TestFilterToJsonEscapesHtmlUnsafeChars;
    procedure TestFilterToJsonNonAsciiEscapesAsUnicode;
    procedure TestFilterToJsonIndent;
    procedure TestFilterToJsonUndefinedRaises;
    procedure TestFilterUrlEncodeString;
    procedure TestFilterUrlEncodeDict;
    procedure TestFilterUrlEncodePlainListRaises;
    procedure TestFilterXmlAttrSkipsNoneAndUndefined;
    procedure TestFilterXmlAttrInvalidKeyRaises;
    procedure TestFilterStripTagsCollapsesWhitespace;
    // ADR-0047: filters-parity group F.
    procedure TestFilterWordwrapBasic;
    procedure TestFilterWordwrapBreakLongWordsFalseKeepsLongWordWhole;
    procedure TestFilterUrlizeHttpAndEmail;
    procedure TestFilterUrlizeWwwPrefix;
    procedure TestFilterUrlizeTrimUrlLimit;
    procedure TestFilterUrlizeMailtoScheme;
    procedure TestFilterUrlizePlainTextUnchanged;
    procedure TestFilterPprintListAndScalar;
    procedure TestFilterPprintSortsDictKeysRecursively;
    // Public extensibility surface (GingerRegisterFilter/GingerRegisterTest):
    // proves a filter/test registered the way an external user would is a
    // first-class citizen, not something only the built-ins can do.
    procedure TestUserRegisteredFilterIsCallableLikeABuiltin;
    procedure TestUserRegisteredTestIsCallableLikeABuiltin;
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

// ADR-0042: ground-truthed -- "false|default('no', true)" must be 'no'.
// The original FilterDefault only ever read "boolean" by keyword, so this
// failed before the GingerBindFilterArgs fix.
procedure TTestGingerEval.TestFilterDefaultBooleanAcceptedPositionally;
begin
  AssertEquals('no', EvalStr('false|default("no", true)'));
  AssertEquals('present', EvalStr('"present"|default("x", true)'));
end;

procedure TTestGingerEval.TestFilterAbs;
begin
  AssertEquals('5', EvalStr('-5|abs'));
  AssertEquals('5.5', EvalStr('5.5|abs'));
end;

procedure TTestGingerEval.TestFilterIntParsesWithBaseAndFallsBackThroughFloat;
begin
  AssertEquals('42', EvalStr('"42"|int'));
  AssertEquals('26', EvalStr('"1A"|int(0, 16)'));
  AssertEquals('42', EvalStr('"42.23"|int'));
  AssertEquals('10', EvalStr('"1010"|int(0, 2)'));
end;

procedure TTestGingerEval.TestFilterIntDefaultOnUnparseable;
begin
  AssertEquals('99', EvalStr('"abc"|int(99)'));
end;

procedure TTestGingerEval.TestFilterFloat;
begin
  AssertEquals('3.5', EvalStr('"3.5"|float'));
  AssertEquals('9.5', EvalStr('"abc"|float(9.5)'));
end;

procedure TTestGingerEval.TestFilterString;
begin
  AssertEquals('5', EvalStr('5|string'));
end;

procedure TTestGingerEval.TestFilterTrim;
begin
  AssertEquals('hi', EvalStr('"  hi  "|trim'));
  AssertEquals('hi', EvalStr('"xxhixx"|trim("x")'));
end;

procedure TTestGingerEval.TestFilterCenter;
begin
  AssertEquals('  hi  ', EvalStr('"hi"|center(6)'));
end;

procedure TTestGingerEval.TestFilterIndentDefaultSkipsFirstAndBlank;
begin
  AssertEquals('a'#10'  b'#10#10'  c', EvalStr('"a' + #10 + 'b' + #10 + #10 + 'c"|indent(2)'));
end;

procedure TTestGingerEval.TestFilterIndentFirstAndBlank;
begin
  AssertEquals('  a'#10'  b'#10'  '#10'  c',
    EvalStr('"a' + #10 + 'b' + #10 + #10 + 'c"|indent(2, true, true)'));
end;

procedure TTestGingerEval.TestFilterReverseListAndDict;
begin
  AssertEquals('[3, 2, 1]', EvalStr('[1, 2, 3]|reverse|list'));
  AssertEquals('[''b'', ''a'']', EvalStr('{"a": 1, "b": 2}|reverse|list'));
end;

procedure TTestGingerEval.TestFilterListOnStringDictUndefined;
begin
  AssertEquals('[''a'', ''b'', ''c'']', EvalStr('"abc"|list'));
  AssertEquals('[]', EvalStr('{}|list'));
  AssertEquals('[1, 2]', EvalStr('[1, 2]|list'));
end;

procedure TTestGingerEval.TestFilterTruncate;
begin
  AssertEquals('foo...', EvalStr('"foo bar baz qux"|truncate(9)'));
  AssertEquals('foo ba...', EvalStr('"foo bar baz qux"|truncate(9, True)'));
  AssertEquals('foo bar...', EvalStr('"foo bar baz qux"|truncate(11, False, "...", 0)'));
end;

procedure TTestGingerEval.TestFilterFileSizeFormat;
begin
  AssertEquals('100 Bytes', EvalStr('100|filesizeformat'));
  AssertEquals('1 Byte', EvalStr('1|filesizeformat'));
  AssertEquals('300.0 kB', EvalStr('300000|filesizeformat'));
  AssertEquals('293.0 KiB', EvalStr('300000|filesizeformat(true)'));
end;

procedure TTestGingerEval.TestFilterWordCount;
begin
  AssertEquals('3', EvalStr('"foo bar baz"|wordcount'));
end;

const
  // "привет" / "мир" as explicit UTF-8 byte-escape literals (same
  // convention as TestGingerRender.pas's PRIVET), em-dash is U+2014.
  PRIVET_ = #$D0#$BF + #$D1#$80 + #$D0#$B8 + #$D0#$B2 + #$D0#$B5 + #$D1#$82;
  MIR_ = #$D0#$BC + #$D0#$B8 + #$D1#$80;
  EMDASH_ = #$E2#$80#$94;

// Ground-truthed: "Привет — мир"|wordcount == 2 upstream, not 3 -- the
// em-dash (even spaced) must not be treated as a word character, unlike
// the earlier "any non-ASCII byte is a word character" approximation.
procedure TTestGingerEval.TestFilterWordCountEmDashIsNotAWordCharacter;
begin
  AssertEquals('2', EvalStr('"' + PRIVET_ + ' ' + EMDASH_ + ' ' + MIR_ + '"|wordcount'));
end;

// Python ints are arbitrary precision; Ginger's are Int64. A literal
// beyond that range raises explicitly rather than silently wrapping.
procedure TTestGingerEval.TestFilterIntOverflowRaises;
begin
  try
    EvalStr('"99999999999999999999"|int');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestFilterIntFloatFallbackOverflowRaises;
begin
  try
    EvalStr('"99999999999999999999.5"|int');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

// Ground-truthed: real Jinja's int(Undefined())/float(Undefined())/
// float(Undefined()) (the last via do_filesizeformat) all raise
// UndefinedError, unlike most other group-A filters where Undefined
// quietly renders empty.
procedure TTestGingerEval.TestFilterIntFloatFileSizeFormatRaiseOnUndefined;
begin
  try
    EvalStr('missing_name|int');
    Fail('expected EGingerEvalError from |int');
  except
    on E: EGingerEvalError do ;
  end;
  try
    EvalStr('missing_name|float');
    Fail('expected EGingerEvalError from |float');
  except
    on E: EGingerEvalError do ;
  end;
  try
    EvalStr('missing_name|filesizeformat');
    Fail('expected EGingerEvalError from |filesizeformat');
  except
    on E: EGingerEvalError do ;
  end;
end;

// Ground-truthed: upstream's default Undefined has __len__==0 and
// __getitem__, so reversed() on it yields nothing rather than raising.
procedure TTestGingerEval.TestFilterReverseOnUndefinedIsEmpty;
begin
  AssertEquals('[]', EvalStr('missing_name|reverse|list'));
end;

// Ground-truthed: "hiЫ"|trim("«") must stay "hiЫ" unchanged -- "Ы"
// (#$D0#$AB) and "«" (#$C2#$AB) are unrelated codepoints that happen to
// share a trailing byte; a byte-wise trim would wrongly strip it and
// corrupt the UTF-8.
procedure TTestGingerEval.TestFilterTrimCodepointAwareNotByteAware;
const
  SOFT_SIGN_UPPER = #$D0#$AB; // "Ы"
  LEFT_GUILLEMET = #$C2#$AB; // "«"
begin
  AssertEquals('hi' + SOFT_SIGN_UPPER, EvalStr('"hi' + SOFT_SIGN_UPPER + '"|trim("' + LEFT_GUILLEMET + '")'));
end;

// Ground-truthed: do_filesizeformat calls float(value), so a numeric
// string must parse the same way |float does ("1000"|filesizeformat
// -> "1.0 kB"), not fall back to GingerNumAsFloat's "0 for a string" path.
procedure TTestGingerEval.TestFilterFileSizeFormatOnNumericString;
begin
  AssertEquals('1.0 kB', EvalStr('"1000"|filesizeformat'));
end;

procedure TTestGingerEval.TestBinderTooManyPositionalArgsRaises;
begin
  try
    EvalStr('"hi"|center(1, 2)');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestBinderUnknownKeywordRaises;
begin
  try
    EvalStr('"hi"|center(width=5, bogus=1)');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestBinderDuplicateArgumentRaises;
begin
  try
    EvalStr('"hi"|center(5, width=5)');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestFilterSum;
begin
  AssertEquals('6', EvalStr('[1, 2, 3]|sum'));
  AssertEquals('6.5', EvalStr('[1, 2.5, 3]|sum'));
  AssertEquals('0', EvalStr('[]|sum'));
end;

procedure TTestGingerEval.TestFilterSumWithStartKeyword;
begin
  AssertEquals('16', EvalStr('[1, 2, 3]|sum(start=10)'));
end;

procedure TTestGingerEval.TestFilterSumWithAttribute;
begin
  AssertEquals('80', EvalStr(
    '[{"name":"Bob","age":30},{"name":"Ann","age":25},{"name":"Cid","age":25}]|sum(attribute="age")'));
end;

procedure TTestGingerEval.TestFilterSumWithAttributeUndefinedMemberRaises;
begin
  try
    EvalStr('[{"x":1},{}]|sum(attribute="x")');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestFilterMinMax;
begin
  AssertEquals('1', EvalStr('[3, 1, 2]|min'));
  AssertEquals('3', EvalStr('[3, 1, 2]|max'));
end;

procedure TTestGingerEval.TestFilterMinMaxOnEmptyListIsUndefined;
begin
  AssertEquals('', EvalStr('[]|min'));
  AssertEquals('', EvalStr('[]|max'));
end;

procedure TTestGingerEval.TestFilterMinCaseInsensitiveByDefault;
begin
  AssertEquals('A', EvalStr('["b", "A", "a", "B"]|min'));
  AssertEquals('A', EvalStr('["b", "A", "a", "B"]|min(true)'));
end;

procedure TTestGingerEval.TestFilterUniqueCaseInsensitiveByDefault;
begin
  AssertEquals('[''foo'', ''bar'', ''foobar'']',
    EvalStr('["foo", "bar", "foobar", "FooBar"]|unique|list'));
end;

procedure TTestGingerEval.TestFilterUniqueCaseSensitive;
begin
  AssertEquals('[''foo'', ''bar'', ''foobar'', ''FooBar'']',
    EvalStr('["foo", "bar", "foobar", "FooBar"]|unique(true)|list'));
end;

procedure TTestGingerEval.TestFilterSortAscendingCaseInsensitive;
begin
  AssertEquals('[1, 2, 3]', EvalStr('[3, 1, 2]|sort'));
  AssertEquals('[''A'', ''a'', ''b'', ''B'']', EvalStr('["b", "A", "a", "B"]|sort'));
end;

// Ground-truthed: reverse=true does NOT just reverse the ascending
// result -- it sorts descending while keeping tied elements in their
// ORIGINAL relative order ("b" before "B", "A" before "a", since that
// was their order in the source list).
procedure TTestGingerEval.TestFilterSortReverseKeepsTiesInOriginalOrder;
begin
  AssertEquals('[3, 2, 1]', EvalStr('[3, 1, 2]|sort(reverse=true)'));
  AssertEquals('[''b'', ''B'', ''A'', ''a'']', EvalStr('["b", "A", "a", "B"]|sort(true)'));
end;

procedure TTestGingerEval.TestFilterDictSortByKeyAscending;
begin
  AssertEquals('[[''a'', 1], [''b'', 2]]', EvalStr('{"b": 2, "a": 1}|dictsort'));
end;

procedure TTestGingerEval.TestFilterDictSortByValueAscending;
begin
  AssertEquals('[[''a'', 1], [''b'', 2]]', EvalStr('{"b": 2, "a": 1}|dictsort(false, "value")'));
end;

procedure TTestGingerEval.TestFilterDictSortByKeyReverse;
begin
  AssertEquals('[[''b'', 2], [''a'', 1]]', EvalStr('{"b": 2, "a": 1}|dictsort(false, "key", true)'));
end;

procedure TTestGingerEval.TestFilterBatchWithAndWithoutFill;
begin
  AssertEquals('[[1, 2], [3, 4], [5]]', EvalStr('[1, 2, 3, 4, 5]|batch(2)|list'));
  AssertEquals('[[1, 2], [3, 4], [5, 0]]', EvalStr('[1, 2, 3, 4, 5]|batch(2, 0)|list'));
end;

procedure TTestGingerEval.TestFilterSliceWithAndWithoutFill;
begin
  AssertEquals('[[1, 2], [3, 4], [5]]', EvalStr('[1, 2, 3, 4, 5]|slice(3)|list'));
  AssertEquals('[[1, 2], [3, 4], [5, 0]]', EvalStr('[1, 2, 3, 4, 5]|slice(3, 0)|list'));
end;

procedure TTestGingerEval.TestFilterRandomOnEmptyListIsUndefined;
begin
  AssertEquals('', EvalStr('[]|random'));
end;

procedure TTestGingerEval.TestFilterRandomReturnsAnElementOfTheList;
var
  V: TGingerValue;
begin
  V := Eval('[1, 2, 3]|random');
  AssertTrue((V.Kind = gvInt) and (V.IntVal >= 1) and (V.IntVal <= 3));
end;

procedure TTestGingerEval.TestFilterAttrOnDictAndNamespace;
begin
  AssertEquals('1', EvalStr('{"a": 1, "b": 2}|attr("a")'));
  AssertEquals('', EvalStr('{"a": 1}|attr("zz")'));
end;

// Ground-truthed: "attr" is attribute-only, unlike a dotted make_attrgetter
// path -- "[1,2]|attr('0')" renders empty (Undefined), it never indexes
// the list the way "[1,2]|map(attribute='0')" would.
procedure TTestGingerEval.TestFilterAttrNeverFallsBackToItemLookup;
begin
  AssertEquals('', EvalStr('[1, 2]|attr("0")'));
end;

procedure TTestGingerEval.TestFilterMapWithAttribute;
begin
  AssertEquals('Bob,Ann,Cid', EvalStr(
    '[{"name":"Bob"},{"name":"Ann"},{"name":"Cid"}]|map(attribute="name")|join(",")'));
  AssertEquals('[5]', EvalStr('[{"a": {"b": 5}}]|map(attribute="a.b")|list'));
end;

procedure TTestGingerEval.TestFilterMapWithAttributeDefault;
begin
  AssertEquals('[1, 0, 3]', EvalStr('[{"x":1}, {}, {"x":3}]|map(attribute="x", default=0)|list'));
end;

procedure TTestGingerEval.TestFilterSelectAttrNoTestUsesTruthiness;
begin
  AssertEquals('Bob,Cid', EvalStr(
    '[{"name":"Bob","active":true},{"name":"Ann","active":false},{"name":"Cid","active":true}]' +
    '|selectattr("active")|map(attribute="name")|join(",")'));
end;

procedure TTestGingerEval.TestFilterRejectAttrNoTestUsesTruthiness;
begin
  AssertEquals('Ann', EvalStr(
    '[{"name":"Bob","active":true},{"name":"Ann","active":false},{"name":"Cid","active":true}]' +
    '|rejectattr("active")|map(attribute="name")|join(",")'));
end;

procedure TTestGingerEval.TestFilterSelectAttrWithNamedTest;
begin
  AssertEquals('Ann,Cid', EvalStr(
    '[{"name":"Bob","age":30},{"name":"Ann","age":25},{"name":"Cid","age":25}]' +
    '|selectattr("age", "equalto", 25)|map(attribute="name")|join(",")'));
end;

procedure TTestGingerEval.TestFilterSelectRejectAttrOnEmptyOrUndefinedIsEmpty;
begin
  AssertEquals('[]', EvalStr('[]|selectattr("x")|list'));
  AssertEquals('[]', EvalStr('(undefined)|selectattr("x")|list'));
end;

// Ground-truthed: case-insensitive groupby still reports each group's
// grouper using the FIRST member's own (real, non-lowercased) spelling --
// cities ["NY","ca","CA"] group "ca"/"CA" together under the key "ca",
// not "CA" or a lowercased "ca" sentinel -- and the case-insensitively-
// equal group sorts before "NY". Each group pair is a 2-element list
// ([grouper, items]), same convention as dictsort's/.items()'s pairs, so
// "map(attribute=\"0\")" reads the grouper back out of every pair.
procedure TTestGingerEval.TestFilterGroupByReportsFirstOccurrenceCase;
const
  Users = '[{"name":"Bob","city":"NY"},{"name":"Ann","city":"ca"},{"name":"Cid","city":"CA"}]';
begin
  AssertEquals('[''ca'', ''NY'']', EvalStr('(' + Users + '|groupby("city"))|map(attribute="0")|list'));
  AssertEquals('Ann,Cid', EvalStr(
    '(' + Users + '|groupby("city"))[0][1]|map(attribute="name")|join(",")'));
end;

procedure TTestGingerEval.TestFilterSortWithAttribute;
begin
  AssertEquals('Cid,Ann,Bob', EvalStr(
    '[{"name":"Cid","age":25},{"name":"Ann","age":25},{"name":"Bob","age":30}]' +
    '|sort(attribute="age")|map(attribute="name")|join(",")'));
end;

procedure TTestGingerEval.TestFilterSortWithMultiAttributeBreaksTies;
begin
  AssertEquals('Ann,Cid,Bob', EvalStr(
    '[{"name":"Cid","age":25},{"name":"Ann","age":25},{"name":"Bob","age":30}]' +
    '|sort(attribute="age,name")|map(attribute="name")|join(",")'));
end;

procedure TTestGingerEval.TestFilterMinMaxWithAttribute;
begin
  AssertEquals('Ann', EvalStr(
    '([{"name":"Bob","age":30},{"name":"Ann","age":25}]|min(attribute="age"))["name"]'));
  AssertEquals('Bob', EvalStr(
    '([{"name":"Bob","age":30},{"name":"Ann","age":25}]|max(attribute="age"))["name"]'));
end;

procedure TTestGingerEval.TestFilterUniqueWithAttribute;
begin
  AssertEquals('Bob,Ann', EvalStr(
    '[{"name":"Bob","age":30},{"name":"Ann","age":25},{"name":"Cid","age":25}]' +
    '|unique(attribute="age")|map(attribute="name")|join(",")'));
end;

procedure TTestGingerEval.TestFilterSelectWithTest;
begin
  AssertEquals('[1, 3, 5]', EvalStr('[1, 2, 3, 4, 5]|select("odd")|list'));
end;

procedure TTestGingerEval.TestFilterRejectWithTest;
begin
  AssertEquals('[2, 4]', EvalStr('[1, 2, 3, 4, 5]|reject("odd")|list'));
end;

procedure TTestGingerEval.TestFilterSelectNoTestUsesTruthiness;
begin
  AssertEquals('[1, 2, ''x'']', EvalStr('[0, 1, 2, "", "x"]|select|list'));
end;

procedure TTestGingerEval.TestFilterSelectRejectOnEmptyOrUndefinedIsEmpty;
begin
  AssertEquals('[]', EvalStr('[]|select|list'));
  AssertEquals('[]', EvalStr('(undefined)|select|list'));
end;

procedure TTestGingerEval.TestFilterSelectWithTestArgument;
begin
  AssertEquals('[2, 3]', EvalStr('[1, 2, 3]|select("gt", 1)|list'));
end;

procedure TTestGingerEval.TestFilterMapWithFilterName;
begin
  AssertEquals('[''A'', ''B'', ''C'']', EvalStr('["a", "B", "c"]|map("upper")|list'));
end;

procedure TTestGingerEval.TestFilterMapWithFilterNameAndArgument;
begin
  AssertEquals('[''a'', ''b'']', EvalStr('["  a ", " b  "]|map("trim")|list'));
end;

procedure TTestGingerEval.TestFilterRoundCommonOnFloat;
begin
  AssertEquals('43.0', EvalStr('42.55|round'));
  AssertEquals('42.5', EvalStr('42.55|round(1)'));
  AssertEquals('2.0', EvalStr('2.5|round'));
end;

procedure TTestGingerEval.TestFilterRoundCeilAndFloor;
begin
  AssertEquals('42.5', EvalStr('42.55|round(1, "floor")'));
  AssertEquals('42.6', EvalStr('42.55|round(1, "ceil")'));
end;

procedure TTestGingerEval.TestFilterRoundCommonOnIntIsNoOp;
begin
  AssertEquals('1', EvalStr('1|round'));
  AssertEquals('1', EvalStr('1|round(2)'));
end;

procedure TTestGingerEval.TestFilterRoundCeilPromotesIntToFloat;
begin
  AssertEquals('1.0', EvalStr('1|round(0, "ceil")'));
end;

procedure TTestGingerEval.TestFilterRoundInvalidMethodRaises;
begin
  try
    EvalStr('1|round(0, "bogus")');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestFilterFormatPositional;
begin
  AssertEquals('Hello, World!', EvalStr('"%s, %s!"|format("Hello", "World")'));
  AssertEquals('3 items', EvalStr('"%d items"|format(3)'));
end;

procedure TTestGingerEval.TestFilterFormatLiteralPercent;
begin
  AssertEquals('100%', EvalStr('"100%%"|format()'));
end;

procedure TTestGingerEval.TestFilterFormatKeywordArgsRaises;
begin
  try
    EvalStr('"%(x)s"|format(x=1)');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestFilterToJsonScalarsAndCollections;
begin
  AssertEquals('[1, "a", 2.5]', EvalStr('[1, "a", 2.5]|tojson'));
  AssertEquals('{}', EvalStr('{}|tojson'));
  AssertEquals('null', EvalStr('none|tojson'));
  AssertEquals('true', EvalStr('true|tojson'));
end;

// Ground-truthed: tojson sorts dict keys alphabetically by default
// (environment.policies["json.dumps_kwargs"] defaults to
// {"sort_keys": True}), regardless of insertion order.
procedure TTestGingerEval.TestFilterToJsonSortsDictKeys;
begin
  AssertEquals('{"a": 1, "b": 2}', EvalStr('{"b": 2, "a": 1}|tojson'));
end;

// Ground-truthed: tojson escapes <, >, &, and ' as </>/&/
// ' even though plain JSON doesn't require it -- the extra pass
// htmlsafe_json_dumps applies on top of plain json.dumps, so the result is
// safe to embed inside an HTML <script> tag.
procedure TTestGingerEval.TestFilterToJsonEscapesHtmlUnsafeChars;
var
  BSlash: string;
begin
  BSlash := Chr(92);
  AssertEquals('"a' + BSlash + 'u003cb' + BSlash + 'u003e' + BSlash + 'u0026c' + BSlash + 'u0027d"',
    EvalStr('"a<b>&c''d"|tojson'));
end;

procedure TTestGingerEval.TestFilterToJsonNonAsciiEscapesAsUnicode;
var
  BSlash: string;
begin
  BSlash := Chr(92);
  AssertEquals('"' + BSlash + 'u043f' + BSlash + 'u0440' + BSlash + 'u0438' + BSlash + 'u0432' +
    BSlash + 'u0435' + BSlash + 'u0442"', EvalStr('"привет"|tojson'));
end;

procedure TTestGingerEval.TestFilterToJsonIndent;
begin
  AssertEquals('[' + Chr(10) + '  1,' + Chr(10) + '  2' + Chr(10) + ']',
    EvalStr('[1, 2]|tojson(indent=2)'));
end;

procedure TTestGingerEval.TestFilterToJsonUndefinedRaises;
begin
  try
    EvalStr('(undefined)|tojson');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestFilterUrlEncodeString;
begin
  AssertEquals('a%20b/c', EvalStr('"a b/c"|urlencode'));
end;

procedure TTestGingerEval.TestFilterUrlEncodeDict;
begin
  AssertEquals('class=my', EvalStr('{"class": "my"}|urlencode'));
end;

procedure TTestGingerEval.TestFilterUrlEncodePlainListRaises;
begin
  try
    EvalStr('["a", "b"]|urlencode');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestFilterXmlAttrSkipsNoneAndUndefined;
begin
  AssertEquals(' class="my" id="x"', EvalStr('{"class": "my", "missing": none, "id": "x"}|xmlattr'));
end;

procedure TTestGingerEval.TestFilterXmlAttrInvalidKeyRaises;
begin
  try
    EvalStr('{"bad key": "x"}|xmlattr');
    Fail('expected EGingerEvalError');
  except
    on E: EGingerEvalError do ;
  end;
end;

procedure TTestGingerEval.TestFilterStripTagsCollapsesWhitespace;
begin
  AssertEquals('hi there', EvalStr('"<b>hi</b>  <i>there</i>"|striptags'));
end;

procedure TTestGingerEval.TestFilterWordwrapBasic;
begin
  AssertEquals('The quick brown fox' + Chr(10) + 'jumps over the lazy' + Chr(10) + 'dog',
    EvalStr('"The quick brown fox jumps over the lazy dog"|wordwrap(20)'));
end;

procedure TTestGingerEval.TestFilterWordwrapBreakLongWordsFalseKeepsLongWordWhole;
begin
  AssertEquals('superlongwordthatdoesnotbreak' + Chr(10) + 'and more',
    EvalStr('"superlongwordthatdoesnotbreak and more"|wordwrap(10, false)'));
end;

procedure TTestGingerEval.TestFilterUrlizeHttpAndEmail;
begin
  AssertEquals(
    'Visit <a href="http://example.com" rel="noopener">http://example.com</a> for info, or email me at <a href="mailto:a@b.com">a@b.com</a>.',
    EvalStr('"Visit http://example.com for info, or email me at a@b.com."|urlize'));
end;

procedure TTestGingerEval.TestFilterUrlizeWwwPrefix;
begin
  AssertEquals(
    'See <a href="https://www.example.com" rel="noopener">www.example.com</a> now.',
    EvalStr('"See www.example.com now."|urlize'));
end;

procedure TTestGingerEval.TestFilterUrlizeTrimUrlLimit;
begin
  AssertEquals(
    'go to <a href="http://example.com/some/long/path" rel="noopener">http://exa...</a> now',
    EvalStr('"go to http://example.com/some/long/path now"|urlize(10)'));
end;

procedure TTestGingerEval.TestFilterUrlizeMailtoScheme;
begin
  AssertEquals('mail <a href="mailto:a@b.com">a@b.com</a> please',
    EvalStr('"mail mailto:a@b.com please"|urlize'));
end;

procedure TTestGingerEval.TestFilterUrlizePlainTextUnchanged;
begin
  AssertEquals('no links here just text', EvalStr('"no links here just text"|urlize'));
end;

procedure TTestGingerEval.TestFilterPprintListAndScalar;
begin
  AssertEquals('[1, 2, 3]', EvalStr('[1, 2, 3]|pprint'));
  AssertEquals('''hi''', EvalStr('"hi"|pprint'));
end;

procedure TTestGingerEval.TestFilterPprintSortsDictKeysRecursively;
begin
  AssertEquals('{''a'': 1, ''b'': 2}', EvalStr('{"b": 2, "a": 1}|pprint'));
  AssertEquals('{''z'': {''x'': 2, ''y'': 1}}', EvalStr('{"z": {"y": 1, "x": 2}}|pprint'));
end;

// Standalone routines registered below, exactly as an external user would
// write them against the public TGingerFilterFunc/TGingerTestFunc types.
function UserFilterShout(const Value: TGingerValue;
  const Args: TGingerValueArray; const KwNames: array of string;
  const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := GingerStr(UpperCase(GingerToDisplayString(Value)) + '!!!');
end;

function UserTestIsTheAnswer(const Value: TGingerValue;
  const Args: TGingerValueArray): Boolean;
begin
  Result := GingerToDisplayString(Value) = '42';
end;

procedure TTestGingerEval.TestUserRegisteredFilterIsCallableLikeABuiltin;
begin
  GingerRegisterFilter('shout', @UserFilterShout);
  AssertEquals('HELLO!!!', EvalStr('"hello" | shout'));
end;

procedure TTestGingerEval.TestUserRegisteredTestIsCallableLikeABuiltin;
begin
  GingerRegisterTest('theanswer', @UserTestIsTheAnswer);
  AssertEquals('True', EvalStr('42 is theanswer'));
  AssertEquals('False', EvalStr('41 is theanswer'));
end;

initialization
  RegisterTest(TTestGingerEval);

end.
