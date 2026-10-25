unit TestGingerLexer;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, GingerLexer;

type
  { Ported, as closely as a lexer-only port allows, from Jinja2's own
    tests/test_lexnparse.py. Jinja parses straight into an AST, so these
    cases check the flat token stream Ginger's lexer produces instead of
    environment.lex() tuples; the inputs and expected text segments are
    the same ones Jinja's suite exercises. }
  TTestGingerLexer = class(TTestCase)
  published
    procedure TestPlainText;
    procedure TestSimpleOutput;
    procedure TestSurroundingText;
    procedure TestComment;
    procedure TestSimpleStatement;
    procedure TestUnterminatedOutput;
    // ADR-0015: manual whitespace control.
    procedure TestWhitespaceControlStripsBeforeTag;
    procedure TestWhitespaceControlStripsAfterTag;
    procedure TestWhitespaceControlBothSidesOfOutputTag;
    procedure TestWhitespaceControlOnCommentTag;
    procedure TestDashWithSpaceIsNotWhitespaceControl;
  end;

implementation

procedure TTestGingerLexer.TestPlainText;
var
  Tokens: TGingerTokenArray;
begin
  Tokens := GingerLex('Hello World');
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text', 'Hello World', Tokens[0].Value);
  AssertTrue('kind 1 EOF', Tokens[1].Kind = tkEOF);
end;

procedure TTestGingerLexer.TestSimpleOutput;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja: env.from_string("{{ foo }}").render(foo=42) == "42"
  Tokens := GingerLex('{{ foo }}');
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkOutput);
  AssertEquals('expr', 'foo', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestSurroundingText;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja: "Hello {{ name }}!" renders "Hello World!" for name="World"
  Tokens := GingerLex('Hello {{ name }}!');
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text 0', 'Hello ', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkOutput);
  AssertEquals('expr', 'name', Tokens[1].Value);
  AssertTrue('kind 2', Tokens[2].Kind = tkText);
  AssertEquals('text 2', '!', Tokens[2].Value);
  AssertTrue('kind 3 EOF', Tokens[3].Kind = tkEOF);
end;

procedure TTestGingerLexer.TestComment;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja: comments are stripped entirely from the rendered output
  Tokens := GingerLex('foo {# this is ignored #}bar');
  AssertEquals('token count', 3, Length(Tokens));
  AssertEquals('text 0', 'foo ', Tokens[0].Value);
  AssertEquals('text 1', 'bar', Tokens[1].Value);
  AssertTrue('kind 2 EOF', Tokens[2].Kind = tkEOF);
end;

procedure TTestGingerLexer.TestSimpleStatement;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja: "{% if true %}yes{% endif %}" -> statement tags around text
  Tokens := GingerLex('{% if true %}yes{% endif %}');
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkStatement);
  AssertEquals('stmt 0', 'if true', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', 'yes', Tokens[1].Value);
  AssertTrue('kind 2', Tokens[2].Kind = tkStatement);
  AssertEquals('stmt 2', 'endif', Tokens[2].Value);
end;

procedure TTestGingerLexer.TestUnterminatedOutput;
begin
  // Jinja raises TemplateSyntaxError for "{{ foo" (no closing "}}")
  try
    GingerLex('{{ foo');
    Fail('expected an exception for an unterminated "{{"');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerLexer.TestWhitespaceControlStripsBeforeTag;
var
  Tokens: TGingerTokenArray;
begin
  // "{%-" strips all trailing whitespace (incl. the newline) from the
  // text immediately before it.
  Tokens := GingerLex('Hello   ' + #10 + '  {%- if true %}yes{% endif %}');
  AssertEquals('token count', 5, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text 0', 'Hello', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkStatement);
  AssertEquals('stmt 1', 'if true', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestWhitespaceControlStripsAfterTag;
var
  Tokens: TGingerTokenArray;
begin
  // "-%}" strips all leading whitespace (incl. the newline) from the
  // text immediately after it.
  Tokens := GingerLex('{% if true -%}   ' + #10 + '  yes{% endif %}');
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', 'yes', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestWhitespaceControlBothSidesOfOutputTag;
var
  Tokens: TGingerTokenArray;
begin
  // Both markers on one tag at once strips on both sides, leaving
  // only the output token (the surrounding text vanishes entirely).
  Tokens := GingerLex('  ' + #10 + '{{- foo -}}' + #10 + '  ');
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkOutput);
  AssertEquals('expr', 'foo', Tokens[0].Value);
  AssertTrue('kind 1 EOF', Tokens[1].Kind = tkEOF);
end;

procedure TTestGingerLexer.TestWhitespaceControlOnCommentTag;
var
  Tokens: TGingerTokenArray;
begin
  Tokens := GingerLex('a   {#- c -#}   b');
  AssertEquals('token count', 3, Length(Tokens));
  AssertEquals('text 0', 'a', Tokens[0].Value);
  AssertEquals('text 1', 'b', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestDashWithSpaceIsNotWhitespaceControl;
var
  Tokens: TGingerTokenArray;
begin
  // A "-" separated from the delimiter by a space is an ordinary
  // negative-literal expression, not a whitespace control marker.
  Tokens := GingerLex('A {{ -1 }}B');
  AssertEquals('token count', 4, Length(Tokens));
  AssertEquals('text 0', 'A ', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkOutput);
  AssertEquals('expr', '-1', Tokens[1].Value);
  AssertEquals('text 2', 'B', Tokens[2].Value);
end;

initialization
  RegisterTest(TTestGingerLexer);

end.
