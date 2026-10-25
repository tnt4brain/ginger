unit GingerRender;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerValue, GingerContext, GingerTemplateAst, GingerEval;

// Loads and parses a template by name (TGingerEnvironment.GetTemplate already
// has exactly this signature). Declared here, not in GingerLoader.pas, so
// GingerRender.pas does not need to depend on that unit at all -- it already
// depends the other way (GingerLoader needs GingerRenderTemplate for its own
// convenience RenderTemplate method), and a unit cannot depend on itself
// through a cycle (see ADR-0007).
type
  TGingerTemplateLookup = function(const Name: string): TGingerTplNodeArray of object;

// Renders a parsed template body against Ctx. Mirrors Jinja's default
// keep_trailing_newline=False: a single trailing newline on the whole
// rendered output is stripped (see ADR-0004).
//
// Lookup resolves {% include %}/{% extends %} by name (see ADR-0007); pass
// nil when the template is known not to use either (every existing caller
// before ADR-0007 does this). Using either tag with no Lookup raises.
function GingerRenderTemplate(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup = nil): string;

implementation

type
  TGingerBlockOverride = record
    Name: string;
    Body: TGingerTplNodeArray;
  end;
  TGingerBlockOverrideArray = array of TGingerBlockOverride;

function FindBlockOverride(const Overrides: TGingerBlockOverrideArray;
  const Name: string; out Body: TGingerTplNodeArray): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Overrides) do
    if Overrides[I].Name = Name then
    begin
      Body := Overrides[I].Body;
      Exit(True);
    end;
  Result := False;
end;

// Walks from Nodes upward through however many {% extends %} links are
// chained, merging block overrides as it goes (a name already present --
// from a closer descendant -- wins over one found further up), and returns
// the Nodes of whichever template is *not* itself a single extends node --
// the one that actually gets rendered.
function ResolveExtendsChain(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup; var Overrides: TGingerBlockOverrideArray): TGingerTplNodeArray;
var
  Ext: TGingerTplExtends;
  ParentName: TGingerValue;
  I: Integer;
  Existing: TGingerTplNodeArray;
begin
  if (Length(Nodes) <> 1) or not (Nodes[0] is TGingerTplExtends) then
    Exit(Nodes);

  Ext := TGingerTplExtends(Nodes[0]);
  for I := 0 to High(Ext.BlockNames) do
    if not FindBlockOverride(Overrides, Ext.BlockNames[I], Existing) then
    begin
      SetLength(Overrides, Length(Overrides) + 1);
      Overrides[High(Overrides)].Name := Ext.BlockNames[I];
      Overrides[High(Overrides)].Body := Ext.BlockBodies[I];
    end;

  if not Assigned(Lookup) then
    raise EGingerEvalError.Create(
      'Ginger: {% extends %} needs an environment -- render via TGingerEnvironment.RenderTemplate');

  ParentName := GingerEvalExpr(Ext.ParentExpr, Ctx);
  if ParentName.Kind <> gvString then
    raise EGingerEvalError.Create('Ginger: {% extends %} name must be a string');

  Result := ResolveExtendsChain(Lookup(ParentName.StrVal), Ctx, Lookup, Overrides);
end;

function RenderBody(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup; const Overrides: TGingerBlockOverrideArray): string;
var
  I, J: Integer;
  Node: TGingerTplNode;
  Items: TGingerValueArray;
  IterVal, NameVal: TGingerValue;
  OverrideBody: TGingerTplNodeArray;
begin
  Result := '';
  for I := 0 to High(Nodes) do
  begin
    Node := Nodes[I];
    if Node is TGingerTplText then
      Result := Result + TGingerTplText(Node).Text
    else if Node is TGingerTplOutput then
      Result := Result + GingerToDisplayString(GingerEvalExpr(TGingerTplOutput(Node).Expr, Ctx))
    else if Node is TGingerTplIf then
    begin
      for J := 0 to High(TGingerTplIf(Node).Branches) do
      begin
        if (TGingerTplIf(Node).Branches[J].Cond = nil) or
           GingerIsTruthy(GingerEvalExpr(TGingerTplIf(Node).Branches[J].Cond, Ctx)) then
        begin
          Result := Result + RenderBody(TGingerTplIf(Node).Branches[J].Body, Ctx, Lookup, Overrides);
          Break;
        end;
      end;
    end
    else if Node is TGingerTplFor then
    begin
      IterVal := GingerEvalExpr(TGingerTplFor(Node).Iterable, Ctx);
      case IterVal.Kind of
        gvList: Items := IterVal.ListVal;
        gvString:
          begin
            SetLength(Items, Length(IterVal.StrVal));
            for J := 0 to High(Items) do
              Items[J] := GingerStr(IterVal.StrVal[J + 1]);
          end;
        gvDict:
          begin
            SetLength(Items, Length(IterVal.DictKeys));
            for J := 0 to High(Items) do
              Items[J] := GingerStr(IterVal.DictKeys[J]);
          end;
      else
        Items := nil;
      end;

      if Length(Items) = 0 then
        Result := Result + RenderBody(TGingerTplFor(Node).ElseBody, Ctx, Lookup, Overrides)
      else
      begin
        Ctx.PushFrame;
        for J := 0 to High(Items) do
        begin
          Ctx.SetVar(TGingerTplFor(Node).VarName, Items[J]);
          Result := Result + RenderBody(TGingerTplFor(Node).Body, Ctx, Lookup, Overrides);
        end;
        Ctx.PopFrame;
      end;
    end
    else if Node is TGingerTplSet then
    begin
      if Assigned(TGingerTplSet(Node).Expr) then
        Ctx.SetVar(TGingerTplSet(Node).VarName,
          GingerEvalExpr(TGingerTplSet(Node).Expr, Ctx))
      else
        Ctx.SetVar(TGingerTplSet(Node).VarName,
          GingerStr(RenderBody(TGingerTplSet(Node).Body, Ctx, Lookup, Overrides)));
    end
    else if Node is TGingerTplWith then
    begin
      Ctx.PushFrame;
      for J := 0 to High(TGingerTplWith(Node).Names) do
        Ctx.SetVar(TGingerTplWith(Node).Names[J],
          GingerEvalExpr(TGingerTplWith(Node).Exprs[J], Ctx));
      Result := Result + RenderBody(TGingerTplWith(Node).Body, Ctx, Lookup, Overrides);
      Ctx.PopFrame;
    end
    else if Node is TGingerTplBlock then
    begin
      if FindBlockOverride(Overrides, TGingerTplBlock(Node).BlockName, OverrideBody) then
        Result := Result + RenderBody(OverrideBody, Ctx, Lookup, Overrides)
      else
        Result := Result + RenderBody(TGingerTplBlock(Node).Body, Ctx, Lookup, Overrides);
    end
    else if Node is TGingerTplInclude then
    begin
      NameVal := GingerEvalExpr(TGingerTplInclude(Node).NameExpr, Ctx);
      if NameVal.Kind <> gvString then
        raise EGingerEvalError.Create('Ginger: {% include %} name must be a string');
      if not Assigned(Lookup) then
        raise EGingerEvalError.Create(
          'Ginger: {% include %} needs an environment -- render via TGingerEnvironment.RenderTemplate');
      // Its own frame: "with context" (it can read the includer's
      // variables, the Jinja default), but a set/loop-var inside it does
      // not leak back once the include returns -- same scoping "for" and
      // "with" already give themselves.
      Ctx.PushFrame;
      try
        Result := Result + GingerRenderTemplate(Lookup(NameVal.StrVal), Ctx, Lookup);
      finally
        Ctx.PopFrame;
      end;
    end;
  end;
end;

function GingerRenderTemplate(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup): string;
var
  Overrides: TGingerBlockOverrideArray;
  ResolvedNodes: TGingerTplNodeArray;
begin
  Overrides := nil;
  ResolvedNodes := ResolveExtendsChain(Nodes, Ctx, Lookup, Overrides);
  Result := RenderBody(ResolvedNodes, Ctx, Lookup, Overrides);
  if (Result <> '') and (Result[Length(Result)] = #10) then
  begin
    if (Length(Result) >= 2) and (Result[Length(Result) - 1] = #13) then
      Delete(Result, Length(Result) - 1, 2)
    else
      Delete(Result, Length(Result), 1);
  end;
end;

end.
