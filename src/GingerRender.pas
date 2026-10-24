unit GingerRender;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerValue, GingerContext, GingerTemplateAst, GingerEval;

// Renders a parsed template body against Ctx. Mirrors Jinja's default
// keep_trailing_newline=False: a single trailing newline on the whole
// rendered output is stripped (see ADR-0004).
function GingerRenderTemplate(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext): string;

implementation

function RenderBody(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext): string;
var
  I, J: Integer;
  Node: TGingerTplNode;
  Items: TGingerValueArray;
  IterVal: TGingerValue;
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
          Result := Result + RenderBody(TGingerTplIf(Node).Branches[J].Body, Ctx);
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
        Result := Result + RenderBody(TGingerTplFor(Node).ElseBody, Ctx)
      else
      begin
        Ctx.PushFrame;
        for J := 0 to High(Items) do
        begin
          Ctx.SetVar(TGingerTplFor(Node).VarName, Items[J]);
          Result := Result + RenderBody(TGingerTplFor(Node).Body, Ctx);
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
          GingerStr(RenderBody(TGingerTplSet(Node).Body, Ctx)));
    end
    else if Node is TGingerTplWith then
    begin
      Ctx.PushFrame;
      for J := 0 to High(TGingerTplWith(Node).Names) do
        Ctx.SetVar(TGingerTplWith(Node).Names[J],
          GingerEvalExpr(TGingerTplWith(Node).Exprs[J], Ctx));
      Result := Result + RenderBody(TGingerTplWith(Node).Body, Ctx);
      Ctx.PopFrame;
    end;
  end;
end;

function GingerRenderTemplate(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext): string;
begin
  Result := RenderBody(Nodes, Ctx);
  if (Result <> '') and (Result[Length(Result)] = #10) then
  begin
    if (Length(Result) >= 2) and (Result[Length(Result) - 1] = #13) then
      Delete(Result, Length(Result) - 1, 2)
    else
      Delete(Result, Length(Result), 1);
  end;
end;

end.
