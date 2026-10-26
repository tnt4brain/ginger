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
    // ADR-0032: "{% for x in y if test %}" parses the inline filter clause
    // as a separate Test field, not as part of the iterable expression.
    procedure TestForInlineIfParsesAsFilterClause;
    // ADR-0032: with_condexpr=False for the iterable means a bare,
    // unparenthesized "if" always introduces the filter clause above --
    // never a ternary, even though the general expression grammar allows
    // "a if b [else c]". Regression test: before this ADR, Ginger's parser
    // had no such restriction and silently (mis)parsed this whole template
    // as one ternary iterable with no loop filter at all.
    procedure TestForBareIfInIterableIsAlwaysAFilterNotATernary;
    // ADR-0032: a parenthesized ternary is unambiguous and still works as
    // the iterable, since it recurses into a fresh, unrestricted parse.
    procedure TestForIterableAllowsAParenthesizedTernary;
    // ADR-0033: "{% for ... recursive %}" sets TGingerTplFor.Recursive and
    // parses Body/ElseBody exactly like a non-recursive for.
    procedure TestForRecursiveSetsRecursiveFlagAndParsesBody;
    // ADR-0033: "if"/"recursive" compose in the one order upstream allows --
    // iterable, then an optional "if test", then an optional "recursive".
    procedure TestForRecursiveWithInlineFilterParsesBoth;
    // ADR-0033: upstream's extra_end_rules=("name:recursive",) is checked
    // only right after a comma -- "{% for x in 1, 2, recursive %}" stops the
    // tuple at (1, 2) and reads "recursive" as the structural flag, not a
    // third (undefined-name) tuple item.
    procedure TestForRecursiveTrailingCommaStopsTupleAtRecursive;
    // ADR-0033 Consequences: "if" is deliberately NOT in extra_end_rules --
    // ground-truthed against real Jinja, "{% for x in 1, 2, if x %}" is a
    // genuine TemplateSyntaxError upstream, not "iter=(1,2), test=x". Ginger
    // must raise here too, not treat the trailing comma as ending the tuple.
    procedure TestForIfTrailingCommaIsAParseErrorNotATupleStop;
    // TestSet.test_normal
    procedure TestInlineSet;
    // TestSet.test_block
    procedure TestBlockSet;
    // ADR-0050: "{% set a, b = 1, 2 %}" -- tuple-target unpacking at an
    // inline set, ground-truthed against real Jinja.
    procedure TestInlineSetTupleTargetTwoNames;
    procedure TestPrintSingleExpression;
    procedure TestPrintMultipleCommaSeparatedExpressions;
    procedure TestPrintBareRendersAsZeroOutputNodes;
    procedure TestPrintTrailingCommaRaises;
    // ADR-0050: tuple targets cannot be used with block-form "{% set %}"
    // ... "{% endset %}" -- real Jinja actually does unpack the rendered
    // body text there too, but Ginger deliberately doesn't implement that
    // corner (documented gap).
    procedure TestBlockFormSetWithTupleTargetRaises;
    // ADR-0050: a namespace-attribute target combined with tuple
    // unpacking ("{% set ns.x, b = 1, 2 %}") is a documented gap too --
    // real Jinja accepts it, Ginger raises a clear parse error instead.
    procedure TestNamespaceAttrTargetCombinedWithTupleRaises;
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
    procedure TestFromImportUnderscoreNameRaises;
    procedure TestFromImportUnderscoreNameWithAliasStillRaises;
    procedure TestFromImportPublicNameToUnderscoreAliasDoesNotRaise;
    procedure TestSimpleCallBlock;
    procedure TestCallBlockWithParams;
    procedure TestCallBlockWithDefaultParam;
    procedure TestCallBlockRejectsNonCallExpr;
    // ADR-0048: "{% filter Chain %} Body {% endfilter %}" -- Chain parses
    // as a postfix filter-chain AST whose implicit operand is the reserved
    // "$filter" name GingerRender.pas binds Body's own text to.
    procedure TestFilterBlockSingleFilterNoArgs;
    procedure TestFilterBlockChainedFiltersWithArgs;
    procedure TestPlainTextAndOutputMixedIn;
    procedure TestUnclosedIfIsAnError;
    procedure TestStrayEndforIsAnError;
    // ADR-0041: the expression-level sweep (TestGingerParser.pas) found a
    // whole leak class that code reading missed. This is the same sweep at
    // the template layer, which the expression one never reaches (it only
    // goes through GingerParseExpr/ParseTop) -- for/macro/call/from-import/
    // set/with header parsing, each of which builds a node across several
    // sub-parses before handing it to Nodes, has the same shape of risk.
    procedure TestEveryPrefixOfADenseTemplateParsesOrRaisesCleanly;
  end;

implementation

uses
  GingerParser, GingerLexer, GingerExprLexer;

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

procedure TTestGingerTemplateParser.TestForInlineIfParsesAsFilterClause;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate('{% for item in seq if item > 1 %}{{ item }}{% endfor %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(for item (name seq) (if (compare (name item) (gt (int 1)))) ' +
      '((output (name item))) ())', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestForBareIfInIterableIsAlwaysAFilterNotATernary;
var
  Raised: Boolean;
  Nodes: TGingerTplNodeArray;
begin
  Raised := False;
  try
    // Before ADR-0032, Ginger parsed the iterable with full ternary
    // support, so this silently became one condexpr iterable ("seq if
    // item else other") with no loop filter at all -- the same bug class
    // real Jinja's with_condexpr=False exists to prevent. Now "if"
    // unconditionally introduces the filter clause, whose own test
    // expression is "item" alone; the trailing "else other" has nothing
    // to attach to and is a parse error, matching real Jinja's own
    // TemplateSyntaxError for this exact template (ground-truthed via
    // E:\Python). Nodes is only ever freed, never inspected: if a future
    // regression makes this stop raising, the point is a clean assertion
    // failure below, not a heaptrc leak dump obscuring it.
    Nodes := GingerParseTemplate('{% for item in seq if item else other %}{{ item }}{% endfor %}');
    FreeTplNodes(Nodes);
  except
    on E: EGingerTemplateParseError do Raised := True;
  end;
  if not Raised then
    Fail('expected a parse error for a bare "if ... else ..." in a for-loop header');
end;

procedure TTestGingerTemplateParser.TestForIterableAllowsAParenthesizedTernary;
var
  Nodes: TGingerTplNodeArray;
begin
  // The ternary is parenthesized, so it's a nested, unrestricted parse --
  // WithCondExpr=False only applies to the iterable's own top level.
  Nodes := GingerParseTemplate('{% for x in (1 if y else 2), 3 %}{{ x }}{% endfor %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(for x (tuple (if (name y) (int 1) (int 2)) (int 3)) ' +
      '((output (name x))) ())', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestForRecursiveSetsRecursiveFlagAndParsesBody;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate('{% for x in seq recursive %}{{ x }}{% endfor %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(for x (name seq) recursive ((output (name x))) ())', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestForRecursiveWithInlineFilterParsesBoth;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate(
    '{% for x in seq if x > 1 recursive %}{{ x }}{% endfor %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(for x (name seq) (if (compare (name x) (gt (int 1)))) recursive ' +
      '((output (name x))) ())', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestForRecursiveTrailingCommaStopsTupleAtRecursive;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate('{% for x in 1, 2, recursive %}{{ x }}{% endfor %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(for x (tuple (int 1) (int 2)) recursive ((output (name x))) ())',
      Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestForIfTrailingCommaIsAParseErrorNotATupleStop;
var
  Raised: Boolean;
  Nodes: TGingerTplNodeArray;
begin
  Raised := False;
  try
    Nodes := GingerParseTemplate('{% for x in 1, 2, if x %}{{ x }}{% endfor %}');
    FreeTplNodes(Nodes);
  except
    on E: EGingerTemplateParseError do Raised := True;
  end;
  if not Raised then
    Fail('expected a parse error for a trailing comma right before "if"');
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

procedure TTestGingerTemplateParser.TestInlineSetTupleTargetTwoNames;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% set a, b = 1, 2 %}
  Nodes := GingerParseTemplate('{% set a, b = 1, 2 %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(set a, b (tuple (int 1) (int 2)))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestPrintSingleExpression;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% print a %}
  Nodes := GingerParseTemplate('{% print a %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(output (name a))', Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestPrintMultipleCommaSeparatedExpressions;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% print a, b %} -- ADR-0051, ground-truthed: two independent Output
  // nodes, not a tuple -- "{% print a, b %}" renders exactly like
  // "{{ a }}{{ b }}" with no separator, unlike "{{ (a, b) }}".
  Nodes := GingerParseTemplate('{% print a, b %}');
  try
    AssertEquals(2, Length(Nodes));
    AssertEquals('(output (name a))', Nodes[0].ToSExpr);
    AssertEquals('(output (name b))', Nodes[1].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestPrintBareRendersAsZeroOutputNodes;
var
  Nodes: TGingerTplNodeArray;
begin
  // {% print %} -- ground-truthed: valid upstream, renders ''.
  Nodes := GingerParseTemplate('{% print %}');
  try
    AssertEquals(0, Length(Nodes));
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestPrintTrailingCommaRaises;
var
  Nodes: TGingerTplNodeArray;
  Raised: Boolean;
begin
  // {% print a, %} -- ground-truthed: raises upstream too.
  Raised := False;
  try
    Nodes := GingerParseTemplate('{% print a, %}');
    FreeTplNodes(Nodes);
  except
    on E: EGingerParseError do Raised := True;
  end;
  if not Raised then
    Fail('expected a parse error for a trailing comma in "print"');
end;

procedure TTestGingerTemplateParser.TestBlockFormSetWithTupleTargetRaises;
begin
  try
    GingerParseTemplate('{% set a, b %}XY{% endset %}');
    Fail('expected parsing to reject a tuple target on block-form set');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerTemplateParser.TestNamespaceAttrTargetCombinedWithTupleRaises;
begin
  try
    GingerParseTemplate('{% set ns.x, b = 1, 2 %}');
    Fail('expected parsing to reject a namespace-attribute target combined with tuple unpacking');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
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

procedure TTestGingerTemplateParser.TestFromImportUnderscoreNameRaises;
begin
  // ADR-0035: parse-time, fires on the source name even when the
  // referenced template doesn't exist -- no render step needed to see it.
  try
    GingerParseTemplate('{% from "nonexistent.txt" import _m %}');
    Fail('expected parsing to reject an underscore-prefixed import name');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerTemplateParser.TestFromImportUnderscoreNameWithAliasStillRaises;
begin
  // the check is against the source name, not the local alias
  try
    GingerParseTemplate('{% from "forms.txt" import _m as y %}');
    Fail('expected parsing to reject an underscore-prefixed import name even when aliased');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerTemplateParser.TestFromImportPublicNameToUnderscoreAliasDoesNotRaise;
var
  Nodes: TGingerTplNodeArray;
begin
  // aliasing a public source name TO an underscore-prefixed local name is fine
  Nodes := GingerParseTemplate('{% from "forms.txt" import input as _input %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals('(from-import (str forms.txt) ((input _input)))', Nodes[0].ToSExpr);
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
    AssertEquals('(call () (call (name f) (args ) (kwargs ) (dynargs none) (dynkwargs none)) ((text ...)))', Nodes[0].ToSExpr); // no params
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
      '(call ((user none)) (call (name f) (args (name list)) (kwargs ) (dynargs none) (dynkwargs none)) ((text ...)))',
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
      '(call ((a none) (b (int 1))) (call (name f) (args ) (kwargs ) (dynargs none) (dynkwargs none)) ((text ...)))',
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

procedure TTestGingerTemplateParser.TestFilterBlockSingleFilterNoArgs;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate('{% filter upper %}hi{% endfilter %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals(
      '(filterblock (filter (name $filter) upper (args ) (kwargs ) (dynargs none) (dynkwargs none)) ((text hi)))',
      Nodes[0].ToSExpr);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerTemplateParser.TestFilterBlockChainedFiltersWithArgs;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate('{% filter upper|replace("a", "b") %}hi{% endfilter %}');
  try
    AssertEquals(1, Length(Nodes));
    AssertEquals(
      '(filterblock (filter (filter (name $filter) upper (args ) (kwargs ) (dynargs none) (dynkwargs none)) ' +
      'replace (args (str a) (str b)) (kwargs ) (dynargs none) (dynkwargs none)) ((text hi)))',
      Nodes[0].ToSExpr);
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

procedure TTestGingerTemplateParser.TestEveryPrefixOfADenseTemplateParsesOrRaisesCleanly;
const
  Tpls: array[0..2] of string = (
    '{% for a, b in x|f(1) if a recursive %}{{ a }}{% else %}{% endfor %}' +
    '{% macro m(p=1, q=[2]) %}{{ caller(1) }}{% endmacro %}' +
    '{% call(x) m(1) %}{{ x }}{% endcall %}' +
    '{% from "t" import a as b, c %}' +
    '{% set n = {"k": (1, 2)} %}' +
    '{% set p, q = 1, 2 %}' + // ADR-0050: tuple-target set
    '{% print a, b %}' + // ADR-0051: plain print tag
    '{% with w = 1 %}{{ w }}{% endwith %}',
    // if/elif/else, block, autoescape, include, import -- the expression
    // sweep never reaches any of these (it only goes through
    // GingerParseExpr/ParseTop), and the first version of this sweep
    // didn't cover them either; code reading alone has twice already
    // missed a real leak this ADR found, so it is in the sweep, not just
    // read.
    '{% if a %}x{% elif b|f(1) %}y{% else %}z{% endif %}' +
    '{% block q %}{{ super() }}{% endblock %}' +
    '{% autoescape true %}{{ v }}{% endautoescape %}' +
    '{% include "i" %}' +
    '{% import "m" as mm %}',
    // "{% extends %}" must be the first tag -- a separate template, since
    // it is a structurally different (and separately implemented) entry
    // point in GingerParseTemplate from the other two above.
    '{% extends "base" %}{% block b %}{{ x }}{% endblock %}');
var
  I, N: Integer;
  Nodes: TGingerTplNodeArray;
begin
  for I := 0 to High(Tpls) do
    for N := 1 to Length(Tpls[I]) - 1 do
    begin
      try
        Nodes := GingerParseTemplate(Copy(Tpls[I], 1, N));
        FreeTplNodes(Nodes);
      except
        on E: EAssertionFailedError do raise;
        on E: EGingerTemplateParseError do ; // expected: a truncated header/body
        on E: EGingerParseError do ; // expected: a truncated expression
        on E: EGingerLexError do ; // expected: a truncated string literal
        on E: EGingerTagLexError do ; // expected: an unterminated tag
      end;
    end;
end;

initialization
  RegisterTest(TTestGingerTemplateParser);

end.
