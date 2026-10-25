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
    // ADR-0037: TrimBlocks/LstripBlocks (ground-truthed against real Jinja).
    procedure TestTrimBlocksRemovesOneNewlineAfterStatement;
    procedure TestTrimBlocksDoesNotAffectOutputTag;
    procedure TestTrimBlocksRemovesOnlyFirstNewlineOfARun;
    procedure TestTrimBlocksTreatsCrlfAsOneUnit;
    procedure TestTrimBlocksPlusOptOut;
    procedure TestTrimBlocksAppliesToCommentToo;
    procedure TestLstripBlocksStripsIndentBeforeStatement;
    procedure TestLstripBlocksNotAppliedAfterPrecedingText;
    procedure TestLstripBlocksPlusOptOut;
    procedure TestLstripBlocksPlusOnOutputTagIsSwallowedButNotAnOptOut;
    procedure TestPlusOnOutputCloserIsNeverRecognized;
    procedure TestPlusMarkerIsConsumedEvenWithBothFlagsOff;
    procedure TestTrimBlocksKeepsLineNumbersAccurate;
    procedure TestTrimAndLstripBlocksCombined;
    procedure TestTrimBlocksDoesNotDoubleUpWithManualDash;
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

procedure TTestGingerLexer.TestTrimBlocksRemovesOneNewlineAfterStatement;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (trim_blocks=True): "{% if true %}\nX\n{% endif %}\n" -> "X\n"
  Tokens := GingerLex('{% if true %}' + #10 + 'X' + #10 + '{% endif %}' + #10, True, False);
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', 'X' + #10, Tokens[1].Value);
end;

procedure TTestGingerLexer.TestTrimBlocksDoesNotAffectOutputTag;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (trim_blocks=True): "{{ 1 }}\nX" -> "1\nX" (newline kept after "}}")
  Tokens := GingerLex('{{ 1 }}' + #10 + 'X', True, False);
  AssertEquals('token count', 3, Length(Tokens));
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', #10 + 'X', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestTrimBlocksRemovesOnlyFirstNewlineOfARun;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (trim_blocks=True): "{% if true %}\n\n\nX{% endif %}" -> "\n\nX"
  Tokens := GingerLex('{% if true %}' + #10 + #10 + #10 + 'X{% endif %}', True, False);
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', #10 + #10 + 'X', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestTrimBlocksTreatsCrlfAsOneUnit;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (trim_blocks=True): "{% if true %}\r\nX{% endif %}" -> "X"
  Tokens := GingerLex('{% if true %}' + #13#10 + 'X{% endif %}', True, False);
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', 'X', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestTrimBlocksPlusOptOut;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (trim_blocks=True): "{% if true +%}\nX{% endif %}" -> "\nX" (the
  // "+" right before "%}" keeps this tag's trailing newline).
  Tokens := GingerLex('{% if true +%}' + #10 + 'X{% endif %}', True, False);
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkStatement);
  AssertEquals('stmt 0', 'if true', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', #10 + 'X', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestTrimBlocksAppliesToCommentToo;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (trim_blocks=True): "{# c #}\nX" -> "X"
  Tokens := GingerLex('{# c #}' + #10 + 'X', True, False);
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text 0', 'X', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestLstripBlocksStripsIndentBeforeStatement;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (lstrip_blocks=True): "    {% if true %}\nX\n    {% endif %}\n"
  // -> "\nX\n" (both tags' own indentation vanishes).
  Tokens := GingerLex('    {% if true %}' + #10 + 'X' + #10 +
    '    {% endif %}' + #10, False, True);
  AssertEquals('token count', 5, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkStatement);
  AssertEquals('stmt 0', 'if true', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', #10 + 'X' + #10, Tokens[1].Value);
  AssertTrue('kind 2', Tokens[2].Kind = tkStatement);
  AssertEquals('stmt 2', 'endif', Tokens[2].Value);
  AssertTrue('kind 3', Tokens[3].Kind = tkText);
  AssertEquals('text 3', #10, Tokens[3].Value);
end;

procedure TTestGingerLexer.TestLstripBlocksNotAppliedAfterPrecedingText;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (lstrip_blocks=True): "abc    {% if true %}\nX\n{% endif %}" keeps
  // the spaces -- the backward scan hits "abc" before any newline, so the
  // tag isn't the only non-whitespace thing since line start.
  Tokens := GingerLex('abc    {% if true %}' + #10 + 'X' + #10 + '{% endif %}', False, True);
  AssertEquals('token count', 5, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text 0', 'abc    ', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestLstripBlocksPlusOptOut;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (lstrip_blocks=True): "    {%+ if true %}\nX{% endif %}" keeps
  // the leading indentation -- "+" right after "{%" opts this tag out.
  Tokens := GingerLex('    {%+ if true %}' + #10 + 'X{% endif %}', False, True);
  AssertEquals('token count', 5, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text 0', '    ', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkStatement);
  AssertEquals('stmt 1', 'if true', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestLstripBlocksPlusOnOutputTagIsSwallowedButNotAnOptOut;
var
  Tokens: TGingerTokenArray;
begin
  // "+" right after "{{" is recognized and swallowed from the content --
  // ground-truthed: "{{+ \"a\" }}" renders 'a', not a TypeError from
  // unary-plus on a string, so it is never unary-plus/addition syntax --
  // but it has no effect on lstrip_blocks, since that never applies to
  // "{{" regardless: the leading indentation here stays unstripped.
  Tokens := GingerLex('    {{+ 1 }}' + #10 + 'X', False, True);
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text 0', '    ', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkOutput);
  AssertEquals('expr', '1', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestPlusOnOutputCloserIsNeverRecognized;
var
  Tokens: TGingerTokenArray;
begin
  // Unlike the open side, "+" right before "}}" is never recognized as a
  // delimiter marker -- real Jinja raises a parse error there ("{{ 1 +}}",
  // the parser expects an operand after "+", not a closer). Ginger's own
  // expression parser doesn't exist at the lexer level, so this just pins
  // that the lexer leaves a bare trailing "+" as ordinary content instead
  // of silently consuming it, by finding the closer immediately after it
  // rather than stopping one character earlier.
  Tokens := GingerLex('{{ 1 +}}', False, False);
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkOutput);
  AssertEquals('expr', '1 +', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestPlusMarkerIsConsumedEvenWithBothFlagsOff;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed against a plain jinja2.Environment() (no trim_blocks,
  // no lstrip_blocks): "+" next to "{%"/"%}" is consumed from the tag's
  // own content unconditionally, exactly like manual "-" control, not
  // only when the corresponding flag is on.
  Tokens := GingerLex('{%+ if true +%}X{% endif %}', False, False);
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkStatement);
  AssertEquals('stmt 0', 'if true', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestTrimBlocksKeepsLineNumbersAccurate;
var
  Tokens: TGingerTokenArray;
begin
  // The newline TrimBlocks removes from the source still counts as a
  // line break for line-tracking purposes -- the token after it must
  // report the line it actually sits on, not the pre-trim one.
  Tokens := GingerLex('{% if true %}' + #10 + '{{ x }}{% endif %}', True, False);
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 1', Tokens[1].Kind = tkOutput);
  AssertEquals('line', 2, Tokens[1].Line);
end;

procedure TTestGingerLexer.TestTrimAndLstripBlocksCombined;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (trim_blocks=True, lstrip_blocks=True):
  // "    {% if true %}\n    X\n    {% endif %}\n" -> "    X\n"
  Tokens := GingerLex('    {% if true %}' + #10 + '    X' + #10 +
    '    {% endif %}' + #10, True, True);
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkStatement);
  AssertEquals('stmt 0', 'if true', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', '    X' + #10, Tokens[1].Value);
  AssertTrue('kind 2', Tokens[2].Kind = tkStatement);
  AssertEquals('stmt 2', 'endif', Tokens[2].Value);
end;

procedure TTestGingerLexer.TestTrimBlocksDoesNotDoubleUpWithManualDash;
var
  Tokens: TGingerTokenArray;
begin
  // Jinja (trim_blocks=True): "{% if true -%}\n\n\nX{% endif %}" -> "X"
  // (the manual "-%}" already strips all leading whitespace; trim_blocks'
  // own one-newline trim never runs on top of that).
  Tokens := GingerLex('{% if true -%}' + #10 + #10 + #10 + 'X{% endif %}', True, False);
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', 'X', Tokens[1].Value);
end;

initialization
  RegisterTest(TTestGingerLexer);

end.
