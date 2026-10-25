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
  TGingerTplNodeArrayArray = array of TGingerTplNodeArray;

  // Bodies holds every level's override for this name, nearest-first --
  // not just the nearest winner -- so super() (ADR-0008) can walk from a
  // block's override to whatever it is overriding.
  TGingerBlockOverride = record
    Name: string;
    Bodies: TGingerTplNodeArrayArray;
  end;
  TGingerBlockOverrideArray = array of TGingerBlockOverride;

function OverrideIndex(const Overrides: TGingerBlockOverrideArray; const Name: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(Overrides) do
    if Overrides[I].Name = Name then Exit(I);
  Result := -1;
end;

function FindBlockOverride(const Overrides: TGingerBlockOverrideArray;
  const Name: string; out Bodies: TGingerTplNodeArrayArray): Boolean;
var
  Idx: Integer;
begin
  Idx := OverrideIndex(Overrides, Name);
  if Idx < 0 then Exit(False);
  Bodies := Overrides[Idx].Bodies;
  Result := True;
end;

function RenderBody(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup; const Overrides: TGingerBlockOverrideArray): string; forward;

// Renders one link of a block's override chain (Chain[Index]), making
// "super" available inside it as a callable that renders Chain[Index+1]
// -- an ordinary frame-scoped template variable for the duration of this
// one render, exactly like a {% with %} binding. Calling super() past
// the chain's last link raises, matching Jinja's "no parent block".
type
  TGingerSuperChain = class
  private
    Chain: TGingerTplNodeArrayArray;
    Index: Integer;
    Ctx: TGingerContext;
    Lookup: TGingerTemplateLookup;
    Overrides: TGingerBlockOverrideArray;
    function RenderSuperHook: string;
  public
    function RenderCurrent: string;
  end;

function TGingerSuperChain.RenderSuperHook: string;
var
  Next: TGingerSuperChain;
begin
  if Index + 1 > High(Chain) then
    raise EGingerEvalError.Create('Ginger: super() called with no parent block to call');
  Next := TGingerSuperChain.Create;
  try
    Next.Chain := Chain;
    Next.Index := Index + 1;
    Next.Ctx := Ctx;
    Next.Lookup := Lookup;
    Next.Overrides := Overrides;
    Result := Next.RenderCurrent;
  finally
    Next.Free;
  end;
end;

function TGingerSuperChain.RenderCurrent: string;
begin
  Ctx.PushFrame;
  try
    Ctx.SetVar('super', GingerCallable(@RenderSuperHook));
    Result := RenderBody(Chain[Index], Ctx, Lookup, Overrides);
  finally
    Ctx.PopFrame;
  end;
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
  I, Idx: Integer;
begin
  if (Length(Nodes) <> 1) or not (Nodes[0] is TGingerTplExtends) then
    Exit(Nodes);

  Ext := TGingerTplExtends(Nodes[0]);
  for I := 0 to High(Ext.BlockNames) do
  begin
    Idx := OverrideIndex(Overrides, Ext.BlockNames[I]);
    if Idx < 0 then
    begin
      SetLength(Overrides, Length(Overrides) + 1);
      Idx := High(Overrides);
      Overrides[Idx].Name := Ext.BlockNames[I];
    end;
    SetLength(Overrides[Idx].Bodies, Length(Overrides[Idx].Bodies) + 1);
    Overrides[Idx].Bodies[High(Overrides[Idx].Bodies)] := Ext.BlockBodies[I];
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
  OverrideBodies, FullChain: TGingerTplNodeArrayArray;
  SuperChain: TGingerSuperChain;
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
      // The full super() chain: every override, nearest-first, with this
      // template's own body as the implicit last link (see ADR-0008).
      if FindBlockOverride(Overrides, TGingerTplBlock(Node).BlockName, OverrideBodies) then
        FullChain := OverrideBodies
      else
        FullChain := nil;
      SetLength(FullChain, Length(FullChain) + 1);
      FullChain[High(FullChain)] := TGingerTplBlock(Node).Body;

      SuperChain := TGingerSuperChain.Create;
      try
        SuperChain.Chain := FullChain;
        SuperChain.Index := 0;
        SuperChain.Ctx := Ctx;
        SuperChain.Lookup := Lookup;
        SuperChain.Overrides := Overrides;
        Result := Result + SuperChain.RenderCurrent;
      finally
        SuperChain.Free;
      end;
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
