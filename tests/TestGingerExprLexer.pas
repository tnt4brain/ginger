unit TestGingerExprLexer;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, GingerExprLexer;

type
  { Ported from Jinja2's tests/test_lexnparse.py::test_numeric_literal and
    test_string_escapes - same literal spellings, checked at the token
    level since Ginger has no evaluator yet. }
  TTestGingerExprLexer = class(TTestCase)
  published
    procedure TestIntegerLiteral;
    procedure TestUnderscoreGroupedInteger;
    procedure TestFloatLiteral;
    procedure TestFloatWithExponent;
    procedure TestHexOctalBinaryLiterals;
    procedure TestStringEscapes;
    procedure TestExtendedStringEscapesHexUnicodeAndWide;
    procedure TestExtendedStringEscapesUppercaseHexDigits;
    procedure TestExtendedStringEscapeTruncatedRaises;
    procedure TestExtendedStringEscapeInvalidHexDigitRaises;
    procedure TestExtendedStringEscapeOutOfUnicodeRangeRaises;
    procedure TestOperatorsLongestMatchFirst;
    procedure TestNameToken;
  end;

implementation

procedure TTestGingerExprLexer.TestIntegerLiteral;
var
  T: TGingerExprTokenArray;
begin
  T := GingerLexExpr('123');
  AssertEquals(2, Length(T));
  AssertTrue(T[0].Kind = etkInt);
  AssertEquals(123, T[0].IntVal);
end;

procedure TTestGingerExprLexer.TestUnderscoreGroupedInteger;
var
  T: TGingerExprTokenArray;
begin
  // Jinja: "12_34_56" -> 123456
  T := GingerLexExpr('12_34_56');
  AssertTrue(T[0].Kind = etkInt);
  AssertEquals(123456, T[0].IntVal);
end;

procedure TTestGingerExprLexer.TestFloatLiteral;
var
  T: TGingerExprTokenArray;
begin
  T := GingerLexExpr('3_4.5_6');
  AssertTrue(T[0].Kind = etkFloat);
  AssertEquals(34.56, T[0].FloatVal, 1e-9);
end;

procedure TTestGingerExprLexer.TestFloatWithExponent;
var
  T: TGingerExprTokenArray;
begin
  // Jinja: "25.6e-10" -> 2.56e-09
  T := GingerLexExpr('25.6e-10');
  AssertTrue(T[0].Kind = etkFloat);
  AssertEquals(2.56e-9, T[0].FloatVal, 1e-18);
end;

procedure TTestGingerExprLexer.TestHexOctalBinaryLiterals;
var
  T: TGingerExprTokenArray;
begin
  T := GingerLexExpr('0x123abc');
  AssertEquals(1194684, T[0].IntVal);

  T := GingerLexExpr('0o123');
  AssertEquals(83, T[0].IntVal);

  T := GingerLexExpr('0b1001_1111');
  AssertEquals(159, T[0].IntVal);
end;

procedure TTestGingerExprLexer.TestStringEscapes;
var
  T: TGingerExprTokenArray;
begin
  T := GingerLexExpr('''hello\nworld''');
  AssertTrue(T[0].Kind = etkString);
  AssertEquals('hello' + #10 + 'world', T[0].Text);
end;

procedure TTestGingerExprLexer.TestExtendedStringEscapesHexUnicodeAndWide;
var
  T: TGingerExprTokenArray;
begin
  // ADR-0051, ground-truthed: "\xHH" is a codepoint (not a raw byte),
  // "\uXXXX" a BMP codepoint, "\UXXXXXXXX" any codepoint up to $10FFFF.
  T := GingerLexExpr('''\x41''');
  AssertEquals('A', T[0].Text);

  T := GingerLexExpr('''Ж''');
  AssertEquals(#$D0#$96, T[0].Text); // U+0416 CYRILLIC CAPITAL LETTER ZHE

  T := GingerLexExpr('''\U0001F600''');
  AssertEquals(#$F0#$9F#$98#$80, T[0].Text); // U+1F600 GRINNING FACE
end;

procedure TTestGingerExprLexer.TestExtendedStringEscapesUppercaseHexDigits;
var
  T: TGingerExprTokenArray;
begin
  T := GingerLexExpr('''\xFFꯍ''');
  AssertEquals(#$C3#$BF + #$EA#$AF#$8D, T[0].Text);
end;

procedure TTestGingerExprLexer.TestExtendedStringEscapeTruncatedRaises;
begin
  try
    GingerLexExpr('''\x4''');
    Fail('expected EGingerLexError on truncated \x escape');
  except
    on E: EGingerLexError do ; // expected
  end;
end;

procedure TTestGingerExprLexer.TestExtendedStringEscapeInvalidHexDigitRaises;
begin
  try
    GingerLexExpr('''\xZZ''');
    Fail('expected EGingerLexError on invalid \x escape');
  except
    on E: EGingerLexError do ; // expected
  end;
end;

procedure TTestGingerExprLexer.TestExtendedStringEscapeOutOfUnicodeRangeRaises;
begin
  try
    GingerLexExpr('''\UFFFFFFFF''');
    Fail('expected EGingerLexError on out-of-range \U escape');
  except
    on E: EGingerLexError do ; // expected
  end;
end;

procedure TTestGingerExprLexer.TestOperatorsLongestMatchFirst;
var
  T: TGingerExprTokenArray;
begin
  T := GingerLexExpr('a ** b // c == d');
  AssertEquals('**', T[1].Text);
  AssertEquals('//', T[3].Text);
  AssertEquals('==', T[5].Text);
end;

procedure TTestGingerExprLexer.TestNameToken;
var
  T: TGingerExprTokenArray;
begin
  T := GingerLexExpr('foo_bar2');
  AssertTrue(T[0].Kind = etkName);
  AssertEquals('foo_bar2', T[0].Text);
end;

initialization
  RegisterTest(TTestGingerExprLexer);

end.
