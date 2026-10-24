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

initialization
  RegisterTest(TTestGingerEval);

end.
