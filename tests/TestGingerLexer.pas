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
    procedure TestUnterminatedStringInsideOutputTagRaisesUnterminatedTagNotString;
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
    // ADR-0041: brace-depth-aware closer search, closing the gap where a
    // nested dict/list/tuple/call literal's own "}"/")"/"]" sat one
    // character away from the tag's real closing delimiter.
    procedure TestOutputTagClosingDelimiterInsideStringIsNotTreatedAsCloser;
    procedure TestStatementTagClosingDelimiterInsideStringIsNotTreatedAsCloser;
    procedure TestOutputTagEscapedQuoteInsideStringDoesNotEndStringEarly;
    procedure TestCommentClosingDelimiterInsideQuotesEndsCommentAnyway;
    procedure TestOutputTagImmediatelyFollowedByOpeningBraceOfDictLiteral;
    procedure TestOutputTagDashWhitespaceControlAfterDictLiteralCloserStillRecognized;
    // ADR-0048: {% raw %}...{% endraw %} (lexer-level, ground-truthed
    // against lexer.py's own root_raw_re/raw_end rule, not guessed).
    procedure TestRawTagEmitsBodyAsLiteralTextToken;
    procedure TestRawTagDoesNotNest;
    procedure TestRawTagManualWhitespaceControlStripsGreedily;
    procedure TestRawTagTrimBlocksAppliesToEndrawNotToOpenRaw;
    procedure TestRawTagLstripBlocksAppliesToBothOpenAndEndraw;
    procedure TestUnterminatedRawRaises;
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
  // Jinja raises TemplateSyntaxError for "{{ foo" (no closing "}}").
  // ADR-0041: pins the typed exception class (EGingerTagLexError, not
  // a bare Exception) -- GingerTemplateParser.pas imports both this
  // unit and GingerExprLexer.pas, which has its own identically-named
  // EGingerLexError, so the two must stay distinct classes.
  try
    GingerLex('{{ foo');
    Fail('expected an exception for an unterminated "{{"');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerTagLexError do
      ; // expected
  end;
end;

procedure TTestGingerLexer.TestUnterminatedStringInsideOutputTagRaisesUnterminatedTagNotString;
begin
  // ADR-0041: the brace-aware closer search tracks quote state to find
  // the real "}}" -- while still inside an unclosed quote, it never
  // finds one and the tag itself is reported unterminated, rather than
  // the string (the message GingerExprLexer's own unterminated-string
  // check would have given, were the tag-level scan ever to hand it a
  // range that reaches the expression lexer at all).
  try
    GingerLex('{{ "abc }}');
    Fail('expected an exception for an unterminated string inside "{{"');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerTagLexError do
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

procedure TTestGingerLexer.TestOutputTagClosingDelimiterInsideStringIsNotTreatedAsCloser;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 env.from_string('{{ "}}" }}').render() == '}}'
  // -- the "}}" inside the string must not end the tag early.
  Tokens := GingerLex('{{ "}}" }}');
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkOutput);
  AssertEquals('expr', '"}}"', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestStatementTagClosingDelimiterInsideStringIsNotTreatedAsCloser;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 '{% set x = "%}" %}{{ x }}'.render() == '%}'.
  Tokens := GingerLex('{% set x = "%}" %}');
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkStatement);
  AssertEquals('stmt', 'set x = "%}"', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestOutputTagEscapedQuoteInsideStringDoesNotEndStringEarly;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 '{{ "a\"}}" }}'.render() == 'a"}}' -- the
  // backslash-escaped quote must not end quote-tracking early, or the
  // literal "}}" right after it would wrongly look like the tag closer.
  Tokens := GingerLex('{{ "a\"}}" }}');
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkOutput);
  AssertEquals('expr', '"a\"}}"', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestCommentClosingDelimiterInsideQuotesEndsCommentAnyway;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 '{# "#}" #}'.render() == '" #}' -- comments
  // are raw text, never parsed as an expression, so they deliberately
  // stay non-brace/quote-aware: the comment ends at the FIRST literal
  // "#}", leaving '" #}' behind as plain text. Pins that BraceAware
  // stays False for "{# #}" even after the brace-depth fix above.
  Tokens := GingerLex('{# "#}" #}');
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text', '" #}', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestOutputTagImmediatelyFollowedByOpeningBraceOfDictLiteral;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 '{{{"a":1}}}'.render() == "{'a': 1}" --
  // the real ADR-0041 bug: a dict literal's own closing "}" sitting one
  // character away from the tag's "}}" used to make the lexer stop one
  // character too early.
  Tokens := GingerLex('{{{"a":1}}}');
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkOutput);
  AssertEquals('expr', '{"a":1}', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestOutputTagDashWhitespaceControlAfterDictLiteralCloserStillRecognized;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 '{{ {"a":1}-}}'.render() == "{'a': 1}". Pins
  // that manual "-" whitespace control immediately after a dict
  // literal's own closing "}" is still recognized correctly once the
  // closer search is brace-depth-aware (StripAfter looks at the
  // character right before the CORRECT "}}", not the dict's own "}").
  Tokens := GingerLex('{{ {"a":1}-}}X');
  AssertEquals('token count', 3, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkOutput);
  AssertEquals('expr', '{"a":1}', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', 'X', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestRawTagEmitsBodyAsLiteralTextToken;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 '{% raw %}{{ 1 + 1 }} {% if x %}y{% endif %}{%
  // endraw %}'.render() == '{{ 1 + 1 }} {% if x %}y{% endif %}' -- nothing
  // inside raw is ever tokenized as an output/statement tag.
  Tokens := GingerLex('{% raw %}{{ 1 + 1 }} {% if x %}y{% endif %}{% endraw %}');
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text', '{{ 1 + 1 }} {% if x %}y{% endif %}', Tokens[0].Value);
  AssertTrue('kind 1 EOF', Tokens[1].Kind = tkEOF);
end;

procedure TTestGingerLexer.TestRawTagDoesNotNest;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 '{% raw %}{% raw %}{% endraw %}'.render() ==
  // '{% raw %}' -- the inner "{% raw %}" is literal content; "endraw"
  // ends at the FIRST literal match, there is no nesting.
  Tokens := GingerLex('{% raw %}{% raw %}{% endraw %}');
  AssertEquals('token count', 2, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text', '{% raw %}', Tokens[0].Value);
end;

procedure TTestGingerLexer.TestRawTagManualWhitespaceControlStripsGreedily;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 'a{%- raw -%}  b  {%- endraw -%}c'.render() ==
  // 'abc' -- manual "-" on both the open and close tags strips ALL
  // adjacent whitespace (greedy), same as on any other tag.
  Tokens := GingerLex('a{%- raw -%}  b  {%- endraw -%}c');
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text 0', 'a', Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', 'b', Tokens[1].Value);
  AssertTrue('kind 2', Tokens[2].Kind = tkText);
  AssertEquals('text 2', 'c', Tokens[2].Value);
end;

procedure TTestGingerLexer.TestRawTagTrimBlocksAppliesToEndrawNotToOpenRaw;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 Environment(trim_blocks=True), rendering
  // '{% raw %}\nhello {{ x }}\n{% endraw %}\nworld' == '\nhello {{ x
  // }}\nworld' -- the leading "\n" right after "{% raw %}"'s own closer
  // survives (trim_blocks does NOT apply to raw's own open tag, a real
  // asymmetry vs. every other tag, ground-truthed against lexer.py's
  // root_raw_re lacking trim_blocks' block_suffix_re entirely on its
  // plain-closer branch); the "\n" right after "{% endraw %}" IS eaten
  // (trim_blocks applies normally there).
  Tokens := GingerLex('{% raw %}'#10'hello {{ x }}'#10'{% endraw %}'#10'world', True, False);
  AssertEquals('token count', 3, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text 0', #10'hello {{ x }}'#10, Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', 'world', Tokens[1].Value);
end;

procedure TTestGingerLexer.TestRawTagLstripBlocksAppliesToBothOpenAndEndraw;
var
  Tokens: TGingerTokenArray;
begin
  // Ground-truthed: jinja2 Environment(lstrip_blocks=True), rendering
  // '  \n  {% raw %}hello\n  {% endraw %}\nworld' == '  \nhello\n\nworld'
  // -- lstrip_blocks strips the run of spaces/tabs immediately before
  // BOTH "{% raw %}" and "{% endraw %}" when that run reaches a newline
  // scanned backward, exactly like any ordinary "{%" tag; it never
  // applies to text INSIDE the raw span that isn't adjacent to either
  // tag (the "hello" itself is untouched).
  Tokens := GingerLex('  '#10'  {% raw %}hello'#10'  {% endraw %}'#10'world', False, True);
  AssertEquals('token count', 4, Length(Tokens));
  AssertTrue('kind 0', Tokens[0].Kind = tkText);
  AssertEquals('text 0', '  '#10, Tokens[0].Value);
  AssertTrue('kind 1', Tokens[1].Kind = tkText);
  AssertEquals('text 1', 'hello'#10, Tokens[1].Value);
  AssertTrue('kind 2', Tokens[2].Kind = tkText);
  AssertEquals('text 2', #10'world', Tokens[2].Value);
end;

procedure TTestGingerLexer.TestUnterminatedRawRaises;
begin
  try
    GingerLex('{% raw %}no end in sight');
    Fail('expected EGingerTagLexError');
  except
    on E: EGingerTagLexError do ;
  end;
end;

initialization
  RegisterTest(TTestGingerLexer);

end.
