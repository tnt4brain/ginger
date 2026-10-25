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
    // TestSet.test_normal
    procedure TestInlineSet;
    // TestSet.test_block
    procedure TestBlockSet;
    // TestWith.test_with
    procedure TestSimpleWith;
    procedure TestSimpleBlock;
    procedure TestScopedBlockParsesSameAsPlainBlock;
    procedure TestSimpleInclude;
    procedure TestExtendsCollectsBlocksAndDropsOther;
    procedure TestSimpleMacro;
    procedure TestMacroWithDefault;
    procedure TestSimpleImport;
    procedure TestFromImportWithAlias;
    procedure TestSimpleCallBlock;
    procedure TestCallBlockWithParams;
    procedure TestCallBlockWithDefaultParam;
    procedure TestCallBlockRejectsNonCallExpr;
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

procedure TTestGingerTemplateParser.TestInlineSet;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% set foo = 1 %}
  Nodes := GingerParseTemplate('{% set foo = 1 %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(set foo (int 1))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestBlockSet;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% set foo %}42{% endset %}
  Nodes := GingerParseTemplate('{% set foo %}42{% endset %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(set foo ((text 42)))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestSimpleWith;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% with a=42, b=23 %}{{ a }} = {{ b }}{% endwith %}
  Nodes := GingerParseTemplate('{% with a=42, b=23 %}{{ a }} = {{ b }}{% endwith %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals(
      '(with ((a (int 42)) (b (int 23))) ' +
      '((output (name a)) (text  = ) (output (name b))))',
      Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestSimpleBlock;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% block body %}...{% endblock %}
  Nodes := GingerParseTemplate('{% block body %}...{% endblock %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(block body ((text ...)))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestScopedBlockParsesSameAsPlainBlock;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% block body scoped %}...{% endblock %} -- "scoped" is accepted
  // and ignored (ADR-0012): same AST as the plain form.
  Nodes := GingerParseTemplate('{% block body scoped %}...{% endblock %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(block body ((text ...)))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestSimpleInclude;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% include "greeting.txt" %}
  Nodes := GingerParseTemplate('{% include "greeting.txt" %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(include (str greeting.txt))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestExtendsCollectsBlocksAndDropsOther;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% extends "base.txt" %}XXX{% block body %}...{% endblock %}
  Nodes := GingerParseTemplate(
    '{% extends "base.txt" %}XXX{% block body %}...{% endblock %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals(
      '(extends (str base.txt) ((body ((text ...)))))',
      Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestSimpleMacro;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% macro f(a) %}...{% endmacro %}
  Nodes := GingerParseTemplate('{% macro f(a) %}...{% endmacro %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(macro f ((a none)) ((text ...)))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestMacroWithDefault;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% macro f(a, b=1) %}...{% endmacro %}
  Nodes := GingerParseTemplate('{% macro f(a, b=1) %}...{% endmacro %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(macro f ((a none) (b (int 1))) ((text ...)))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestSimpleImport;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% import "forms.txt" as forms %}
  Nodes := GingerParseTemplate('{% import "forms.txt" as forms %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(import (str forms.txt) forms)', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestFromImportWithAlias;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% from "forms.txt" import input, textarea as ta %}
  Nodes := GingerParseTemplate('{% from "forms.txt" import input, textarea as ta %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(from-import (str forms.txt) ((input ) (textarea ta)))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestSimpleCallBlock;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% call f() %}...{% endcall %}
  Nodes := GingerParseTemplate('{% call f() %}...{% endcall %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(call () (call (name f) (args ) (kwargs )) ((text ...)))', Nodes[0].ToSExpr); // no params
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestCallBlockWithParams;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% call(user) f(list) %}...{% endcall %}
  Nodes := GingerParseTemplate('{% call(user) f(list) %}...{% endcall %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals(
      '(call ((user none)) (call (name f) (args (name list)) (kwargs )) ((text ...)))',
      Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestCallBlockWithDefaultParam;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% call(a, b=1) f() %}...{% endcall %}
  Nodes := GingerParseTemplate('{% call(a, b=1) f() %}...{% endcall %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals(
      '(call ((a none) (b (int 1))) (call (name f) (args ) (kwargs )) ((text ...)))',
      Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestCallBlockRejectsNonCallExpr;
begin
  try
    GingerParseTemplate('{% call 1 + 1 %}...{% endcall %}');
    Fail('expected a parse error for "{% call %}" not calling a macro');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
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
    on E: EAssertionFailedError do raise;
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
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

initialization
  RegisterTest(TTestGingerTemplateParser);

end.
