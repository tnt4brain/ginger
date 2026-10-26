unit TestGingerParser;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, GingerAst, GingerParser;

type
  { Ported from Jinja2's tests/test_lexnparse.py (TestSyntax class). Jinja's
    own cases assert on rendered output; Ginger has no evaluator yet, so
    each case instead asserts the parsed AST's ToSExpr dump, which pins
    down the same precedence/associativity/structure decisions. The
    upstream test name is noted above each case for traceability. }
  TTestGingerParser = class(TTestCase)
  published
    // test_math
    procedure TestOperatorPrecedenceMath;
    // test_operator_precedence
    procedure TestOperatorPrecedenceChain;
    // test_div
    procedure TestDivModFloordiv;
    // test_unary / test_neg_filter_priority
    procedure TestUnaryMinusBindsTighterThanFilter;
    // test_concat
    procedure TestConcatOperator;
    // test_compare (parametrized)
    procedure TestSimpleComparisons;
    // test_compare_compound
    procedure TestChainedComparisons;
    // test_inop / test_notin
    procedure TestInAndNotIn;
    // test_bool / test_grouping
    procedure TestBooleanOperators;
    // test_tuple / test_tuple_expr / test_trailing_comma
    procedure TestTupleLiterals;
    // test_collection_literal
    procedure TestEmptyListDictTuple;
    // test_attr / test_subscript / test_django_attr
    procedure TestAttributeAndItemAccess;
    // test_conditional_expression / test_short_conditional_expression
    procedure TestConditionalExpression;
    // test_filter_priority
    procedure TestFilterBindsTighterThanMath;
    // test_function_calls (kwargs subset, *args/**kwargs not yet supported)
    procedure TestCallWithPositionalAndKwArgs;
    // ADR-0049: *args/**kwargs unpacking at a call site
    procedure TestCallArgsWithDynArgsAndDynKwargs;
    procedure TestCallArgsPositionalAfterDynArgsRejected;
    procedure TestCallArgsKwargAfterDynKwargsRejected;
    procedure TestCallArgsSecondDynArgsRejected;
    procedure TestCallArgsSecondDynKwargsRejected;
    // test_test_chaining
    procedure TestTestChainRejected;
    procedure TestSimpleTest;
    // test_string_concatenation
    procedure TestAdjacentStringLiteralsConcatenate;
    // test_constant_casing
    procedure TestOnlyLowerAndCapitalizedConstantsRecognized;
    // test_slicing
    procedure TestSlice;
    // test_implicit_subscribed_tuple
    procedure TestImplicitSubscriptedTuple;
    // ADR-0041: every character-prefix of a handful of dense
    // expressions must either parse cleanly or raise a clean
    // lex/parse error -- never crash (AV/EInvalidPointer), which is
    // what a double-free or an orphaned-node leak's evil twin looks
    // like when memory happens to get reused before the leak shows up.
    procedure TestEveryPrefixOfDenseExpressionsParsesOrRaisesCleanly;
  end;

implementation

uses
  GingerExprLexer;

procedure TTestGingerParser.TestOperatorPrecedenceMath;
var
  N: TGingerNode;
begin
  // (1 + 1 * 2) - 3 / 2  =>  sub(add(1, mul(1,2)), div(3,2))
  N := GingerParseExpr('(1 + 1 * 2) - 3 / 2');
  try
    AssertEquals('(sub (add (int 1) (mul (int 1) (int 2))) (div (int 3) (int 2)))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestOperatorPrecedenceChain;
var
  N: TGingerNode;
begin
  // 2 * 3 + 4 % 2 + 1 - 2
  N := GingerParseExpr('2 * 3 + 4 % 2 + 1 - 2');
  try
    AssertEquals(
      '(sub (add (add (mul (int 2) (int 3)) (mod (int 4) (int 2))) (int 1)) (int 2))',
      N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestDivModFloordiv;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('3 // 2');
  try
    AssertEquals('(floordiv (int 3) (int 2))', N.ToSExpr);
  finally
    N.Free;
  end;

  N := GingerParseExpr('3 % 2');
  try
    AssertEquals('(mod (int 3) (int 2))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestUnaryMinusBindsTighterThanFilter;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('-1|foo');
  try
    AssertEquals('(filter (neg (int 1)) foo (args ) (kwargs ) (dynargs none) (dynkwargs none))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestConcatOperator;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('[1, 2] ~ ''foo''');
  try
    AssertEquals('(concat (list (int 1) (int 2)) (str foo))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestSimpleComparisons;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('1 > 0');
  try
    AssertEquals('(compare (int 1) (gt (int 0)))', N.ToSExpr);
  finally
    N.Free;
  end;

  N := GingerParseExpr('4 != 5');
  try
    AssertEquals('(compare (int 4) (ne (int 5)))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestChainedComparisons;
var
  N: TGingerNode;
begin
  // Python/Jinja chained comparison: 4 < 2 < 3 is one Compare node, not
  // (4 < 2) < 3.
  N := GingerParseExpr('4 < 2 < 3');
  try
    AssertEquals('(compare (int 4) (lt (int 2)) (lt (int 3)))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestInAndNotIn;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('1 in [1, 2, 3]');
  try
    AssertEquals('(compare (int 1) (in (list (int 1) (int 2) (int 3))))', N.ToSExpr);
  finally
    N.Free;
  end;

  N := GingerParseExpr('1 not in [1, 2, 3]');
  try
    AssertEquals('(compare (int 1) (notin (list (int 1) (int 2) (int 3))))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestBooleanOperators;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('true and false');
  try
    AssertEquals('(and (bool true) (bool false))', N.ToSExpr);
  finally
    N.Free;
  end;

  N := GingerParseExpr('not false');
  try
    AssertEquals('(not (bool false))', N.ToSExpr);
  finally
    N.Free;
  end;

  // (true and false) or (false and true) and not false
  // 'and' binds tighter than 'or', so this is Or(left, And(right, Not(false)))
  N := GingerParseExpr('(true and false) or (false and true) and not false');
  try
    AssertEquals(
      '(or (and (bool true) (bool false)) (and (and (bool false) (bool true)) (not (bool false))))',
      N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestTupleLiterals;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('(1,)');
  try
    AssertEquals('(tuple (int 1))', N.ToSExpr);
  finally
    N.Free;
  end;

  N := GingerParseExpr('(1, 2,)');
  try
    AssertEquals('(tuple (int 1) (int 2))', N.ToSExpr);
  finally
    N.Free;
  end;

  // bare top-level tuple, no parens
  N := GingerParseExpr('1, 2');
  try
    AssertEquals('(tuple (int 1) (int 2))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestEmptyListDictTuple;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('[]');
  try
    AssertEquals('(list )', N.ToSExpr);
  finally
    N.Free;
  end;

  N := GingerParseExpr('{}');
  try
    AssertEquals('(dict )', N.ToSExpr);
  finally
    N.Free;
  end;

  N := GingerParseExpr('()');
  try
    AssertEquals('(tuple )', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestAttributeAndItemAccess;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('foo.bar');
  try
    AssertEquals('(getattr (name foo) bar)', N.ToSExpr);
  finally
    N.Free;
  end;

  N := GingerParseExpr('foo[''bar'']');
  try
    AssertEquals('(getitem (name foo) (str bar))', N.ToSExpr);
  finally
    N.Free;
  end;

  // Django-style numeric attribute: [1, 2, 3].0 == [1, 2, 3][0]
  N := GingerParseExpr('[1, 2, 3].0');
  try
    AssertEquals('(getitem (list (int 1) (int 2) (int 3)) (int 0))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestConditionalExpression;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('0 if true else 1');
  try
    AssertEquals('(if (bool true) (int 0) (int 1))', N.ToSExpr);
  finally
    N.Free;
  end;

  // short form: no "else" at all - ElseExpr is nil ("none" in the dump)
  N := GingerParseExpr('1 if false');
  try
    AssertEquals('(if (bool false) (int 1) none)', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestFilterBindsTighterThanMath;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('"foo"|upper + "bar"|upper');
  try
    AssertEquals(
      '(add (filter (str foo) upper (args ) (kwargs ) (dynargs none) (dynkwargs none)) (filter (str bar) upper (args ) (kwargs ) (dynargs none) (dynkwargs none)))',
      N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestCallWithPositionalAndKwArgs;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('foo(1, bar=2)');
  try
    AssertEquals('(call (name foo) (args (int 1)) (kwargs (bar=(int 2))) (dynargs none) (dynkwargs none))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestCallArgsWithDynArgsAndDynKwargs;
var
  N: TGingerNode;
begin
  // foo(1, *args, bar=2, **kw) -- positional, then *args, then a keyword
  // arg (allowed after *args, per real Jinja's parse_call_args), then
  // **kwargs last.
  N := GingerParseExpr('foo(1, *args, bar=2, **kw)');
  try
    AssertEquals(
      '(call (name foo) (args (int 1)) (kwargs (bar=(int 2))) ' +
      '(dynargs (name args)) (dynkwargs (name kw)))',
      N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestCallArgsPositionalAfterDynArgsRejected;
begin
  try
    GingerParseExpr('foo(*args, 1)');
    Fail('expected a parse error for a positional arg after *args');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerParser.TestCallArgsKwargAfterDynKwargsRejected;
begin
  try
    GingerParseExpr('foo(**kw, bar=1)');
    Fail('expected a parse error for a keyword arg after **kwargs');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerParser.TestCallArgsSecondDynArgsRejected;
begin
  try
    GingerParseExpr('foo(*a, *b)');
    Fail('expected a parse error for a second *args');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerParser.TestCallArgsSecondDynKwargsRejected;
begin
  try
    GingerParseExpr('foo(**a, **b)');
    Fail('expected a parse error for a second **kwargs');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerParser.TestTestChainRejected;
begin
  try
    GingerParseExpr('foo is string is sequence');
    Fail('expected a parse error chaining two "is" tests');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerParser.TestSimpleTest;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('42 is string or 42 is number');
  try
    AssertEquals(
      '(or (test (int 42) string false (args ) (kwargs ) (dynargs none) (dynkwargs none)) (test (int 42) number false (args ) (kwargs ) (dynargs none) (dynkwargs none)))',
      N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestAdjacentStringLiteralsConcatenate;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('"foo" "bar" "baz"');
  try
    AssertEquals('(str foobarbaz)', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestOnlyLowerAndCapitalizedConstantsRecognized;
var
  N: TGingerNode;
begin
  // Jinja recognizes true/True and false/False/none/None, but NOT the
  // all-caps spelling - TRUE parses as a plain Name, same as Python's "NAME"
  // not being a keyword.
  N := GingerParseExpr('TRUE');
  try
    AssertEquals('(name TRUE)', N.ToSExpr);
  finally
    N.Free;
  end;

  N := GingerParseExpr('True');
  try
    AssertEquals('(bool true)', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestSlice;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('[1, 2, 3][:]');
  try
    AssertEquals('(getitem (list (int 1) (int 2) (int 3)) (slice none none none))', N.ToSExpr);
  finally
    N.Free;
  end;

  N := GingerParseExpr('[1, 2, 3][::-1]');
  try
    AssertEquals(
      '(getitem (list (int 1) (int 2) (int 3)) (slice none none (neg (int 1))))',
      N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestImplicitSubscriptedTuple;
var
  N: TGingerNode;
begin
  N := GingerParseExpr('foo[1, 2]');
  try
    AssertEquals('(getitem (name foo) (tuple (int 1) (int 2)))', N.ToSExpr);
  finally
    N.Free;
  end;
end;

procedure TTestGingerParser.TestEveryPrefixOfDenseExpressionsParsesOrRaisesCleanly;
const
  Exprs: array[0..6] of string = (
    '[1, (2, 3), {"k": [4, 5]}][0]',
    'f(a, b=c)|g(1, x=2) is h(3) if not y else z',
    'x.y[1:2]["k"] ~ "s" + 1 * -2 ** 3 // 4 % 5',
    '"foo" is in {"foo": 1} and a < b <= c or d is not e',
    // a chained, else-less "if" (ParseExpression's condexpr loop running a
    // second iteration) truncated at EOF -- a shape none of the above
    // expressions exercise, where ThenExpr/TestExpr must each be nil'd
    // fresh every iteration or a failing second ParseOr double-frees.
    'a if b if c else d',
    // ADR-0049: every truncation of a *args/**kwargs call-arg list,
    // including mid-DynArgs/mid-DynKwargs-expression cuts, must free
    // cleanly (heaptrc-checked) rather than leak Result.DynArgs/DynKwargs.
    'f(1, *a, k=2, **kw)',
    // ADR-0051: every truncation of "\x"/"\u"/"\U" string escapes --
    // including mid-hex-digit cuts -- must raise EGingerLexError
    // cleanly rather than read past the string's end.
    '"\x41Ж\U0001F600"');
var
  I, N: Integer;
  Node: TGingerNode;
begin
  for I := 0 to High(Exprs) do
    for N := 1 to Length(Exprs[I]) - 1 do
    begin
      try
        Node := GingerParseExpr(Copy(Exprs[I], 1, N));
        Node.Free;
      except
        on E: EAssertionFailedError do raise;
        on E: EGingerParseError do ; // expected: a truncated expression
        on E: EGingerLexError do ; // expected: e.g. a truncated string literal
      end;
    end;
end;

initialization
  RegisterTest(TTestGingerParser);

end.
