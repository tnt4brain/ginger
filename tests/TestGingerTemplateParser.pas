unit TestGingerTemplateParser;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, GingerTemplateAst, GingerTemplateParser;

type
  { Ported from Jinja2's tests/test_core_tags.py (TestForLoop / TestIfCondition).
    As with the expression parser tests, Ginger has no evaluator yet, so each
    case asserts the parsed template's AST shape rather than rendered output.
    The upstream test name is noted above each case. }
  TTestGingerTemplateParser = class(TTestCase)
  published
    // TestIfCondition.test_simple
    procedure TestSimpleIf;
    // TestIfCondition.test_else
    procedure TestIfElse;
    // TestIfCondition.test_elif
    procedure TestIfElif;
    // TestForLoop.test_simple
    procedure TestSimpleFor;
    // TestForLoop.test_else
    procedure TestForElse;
    procedure TestPlainTextAndOutputMixedIn;
    procedure TestUnclosedIfIsAnError;
    procedure TestStrayEndforIsAnError;
  end;

implementation

procedure TTestGingerTemplateParser.TestSimpleIf;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% if true %}...{% endif %}
  Nodes := GingerParseTemplate('{% if true %}...{% endif %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(if (branch (bool true) ((text ...))))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestIfElse;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% if false %}XXX{% else %}...{% endif %}
  Nodes := GingerParseTemplate('{% if false %}XXX{% else %}...{% endif %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals(
      '(if (branch (bool false) ((text XXX))) (branch none ((text ...))))',
      Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestIfElif;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% if false %}XXX{% elif true %}...{% else %}XXX{% endif %}
  Nodes := GingerParseTemplate(
    '{% if false %}XXX{% elif true %}...{% else %}XXX{% endif %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals(
      '(if (branch (bool false) ((text XXX))) (branch (bool true) ((text ...))) ' +
      '(branch none ((text XXX))))',
      Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestSimpleFor;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% for item in seq %}{{ item }}{% endfor %}
  Nodes := GingerParseTemplate('{% for item in seq %}{{ item }}{% endfor %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(for item (name seq) ((output (name item))) ())', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestForElse;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% for item in seq %}XXX{% else %}...{% endfor %}
  Nodes := GingerParseTemplate('{% for item in seq %}XXX{% else %}...{% endfor %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(for item (name seq) ((text XXX)) ((text ...)))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestPlainTextAndOutputMixedIn;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate('Hello {{ name }}!');
  try
    AssertEquals(3, Length(Nodes));
    AssertEquals('(text Hello )', Nodes[0].ToSExpr);
    AssertEquals('(output (name name))', Nodes[1].ToSExpr);
    AssertEquals('(text !)', Nodes[2].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestUnclosedIfIsAnError;
begin
  try
    GingerParseTemplate('{% if true %}...');
    Fail('expected a parse error for an unclosed "if"');
  except
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerTemplateParser.TestStrayEndforIsAnError;
begin
  try
    GingerParseTemplate('{% endfor %}');
    Fail('expected a parse error for "endfor" with no matching "for"');
  except
    on E: Exception do
      ; // expected
  end;
end;

initialization
  RegisterTest(TTestGingerTemplateParser);

end.
