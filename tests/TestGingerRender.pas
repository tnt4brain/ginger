unit TestGingerRender;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry,
  GingerValue, GingerContext, GingerTemplateAst, GingerTemplateParser,
  GingerFilters, GingerRender;

type
  TTestGingerRender = class(TTestCase)
  private
    Ctx: TGingerContext;
    function RenderOf(const Source: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    // Ported from Jinja's tests/test_core_tags.py.
    procedure TestForSimple;             // TestForLoop.test_simple
    procedure TestForElse;               // TestForLoop.test_else
    procedure TestForElseScopingItem;     // TestForLoop.test_else_scoping_item
    procedure TestForEmptyBlocks;         // TestForLoop.test_empty_blocks
    procedure TestIfSimple;               // TestIfCondition.test_simple
    procedure TestIfElif;                 // TestIfCondition.test_elif
    procedure TestIfElse;                 // TestIfCondition.test_else
    procedure TestIfEmpty;                // TestIfCondition.test_empty
    procedure TestIfComplete;             // TestIfCondition.test_complete
    procedure TestMixedTextAndOutput;
    procedure TestTrailingNewlineStripped;
    // TestSet.test_normal
    procedure TestSetNormal;
    // TestSet.test_block
    procedure TestSetBlock;
    // Set inside "if" leaks out (no new scope); set inside "for" does not.
    procedure TestSetLeaksFromIf;
    procedure TestSetDoesNotLeakFromFor;
    // TestWith.test_with
    procedure TestWith;
    // TestWith.test_with_argument_scoping
    procedure TestWithArgumentScoping;
  end;

implementation

function TTestGingerRender.RenderOf(const Source: string): string;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate(Source);
  try
    Result := GingerRenderTemplate(Nodes, Ctx);
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerRender.SetUp;
begin
  GingerRegisterBuiltins;
  Ctx := TGingerContext.Create;
end;

procedure TTestGingerRender.TearDown;
begin
  Ctx.Free;
end;

procedure TTestGingerRender.TestForSimple;
var
  Items: TGingerValueArray;
  I: Integer;
begin
  SetLength(Items, 10);
  for I := 0 to 9 do Items[I] := GingerInt(I);
  Ctx.SetVar('seq', GingerList(Items));
  AssertEquals('0123456789', RenderOf('{% for item in seq %}{{ item }}{% endfor %}'));
end;

procedure TTestGingerRender.TestForElse;
begin
  // seq is undefined -> treated as empty -> else branch runs.
  AssertEquals('...', RenderOf('{% for item in seq %}XXX{% else %}...{% endfor %}'));
end;

procedure TTestGingerRender.TestForElseScopingItem;
begin
  Ctx.SetVar('item', GingerInt(42));
  AssertEquals('42', RenderOf('{% for item in [] %}{% else %}{{ item }}{% endfor %}'));
end;

procedure TTestGingerRender.TestForEmptyBlocks;
begin
  AssertEquals('<>', RenderOf('<{% for item in seq %}{% else %}{% endfor %}>'));
end;

procedure TTestGingerRender.TestIfSimple;
begin
  AssertEquals('...', RenderOf('{% if true %}...{% endif %}'));
end;

procedure TTestGingerRender.TestIfElif;
begin
  AssertEquals('...', RenderOf('{% if false %}XXX{% elif true %}...{% else %}XXX{% endif %}'));
end;

procedure TTestGingerRender.TestIfElse;
begin
  AssertEquals('...', RenderOf('{% if false %}XXX{% else %}...{% endif %}'));
end;

procedure TTestGingerRender.TestIfEmpty;
begin
  AssertEquals('[]', RenderOf('[{% if true %}{% else %}{% endif %}]'));
end;

procedure TTestGingerRender.TestIfComplete;
begin
  Ctx.SetVar('a', GingerInt(0));
  Ctx.SetVar('b', GingerBool(False));
  Ctx.SetVar('c', GingerInt(42));
  Ctx.SetVar('d', GingerFloat(42.0));
  AssertEquals('C', RenderOf('{% if a %}A{% elif b %}B{% elif c == d %}C{% else %}D{% endif %}'));
end;

procedure TTestGingerRender.TestMixedTextAndOutput;
begin
  Ctx.SetVar('name', GingerStr('World'));
  AssertEquals('Hello, World!', RenderOf('Hello, {{ name }}!'));
end;

procedure TTestGingerRender.TestTrailingNewlineStripped;
begin
  // Jinja's default keep_trailing_newline=False.
  AssertEquals('x', RenderOf('x' + #10));
end;

procedure TTestGingerRender.TestSetNormal;
begin
  AssertEquals('1', RenderOf('{% set foo = 1 %}{{ foo }}'));
end;

procedure TTestGingerRender.TestSetBlock;
begin
  AssertEquals('42', RenderOf('{% set foo %}42{% endset %}{{ foo }}'));
end;

procedure TTestGingerRender.TestSetLeaksFromIf;
begin
  // "if" introduces no new scope: the set is visible after endif.
  AssertEquals('1', RenderOf('{% if true %}{% set x = 1 %}{% endif %}{{ x }}'));
end;

procedure TTestGingerRender.TestSetDoesNotLeakFromFor;
begin
  // "for" introduces a scope: the set does not survive past endfor.
  Ctx.SetVar('seq', GingerList([GingerInt(1)]));
  AssertEquals('', RenderOf('{% for i in seq %}{% set x = 1 %}{% endfor %}{{ x }}'));
end;

procedure TTestGingerRender.TestWith;
begin
  AssertEquals('42 = 23', RenderOf('{% with a=42, b=23 %}{{ a }} = {{ b }}{% endwith %}'));
  // The bindings do not survive past endwith.
  AssertEquals(' = ', RenderOf('{% with a=42, b=23 %}{% endwith %}{{ a }} = {{ b }}'));
end;

procedure TTestGingerRender.TestWithArgumentScoping;
begin
  Ctx.SetVar('e', GingerStr('E'));
  AssertEquals('1 = 2 = 2 = E = 5', RenderOf(
    '{% with a=1, b=2, c=b, d=e, e=5 %}{{ a }} = {{ b }} = {{ c }} = {{ d }} = {{ e }}{% endwith %}'));
end;

initialization
  RegisterTest(TTestGingerRender);

end.
