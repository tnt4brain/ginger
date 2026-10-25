unit GingerEval;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, GingerValue, GingerContext, GingerAst, GingerFilters;

type
  TGingerStringArray = array of string;

function GingerEvalExpr(Node: TGingerNode; Ctx: TGingerContext): TGingerValue;

// Evaluates a call/filter/test's Args into the (Positional, KwNames,
// KwValues) shape every TGingerCallableFunc takes. Exported (not just
// GingerEvalExpr's own implementation helper) so GingerRender.pas can
// reuse it for {% call %} (ADR-0010) instead of re-evaluating args itself.
procedure GingerEvalArgs(const Args: TGingerArgs; Ctx: TGingerContext;
  out Positional: TGingerValueArray; out KwNames: TGingerStringArray;
  out KwValues: TGingerValueArray);

implementation

procedure GingerEvalArgs(const Args: TGingerArgs; Ctx: TGingerContext;
  out Positional: TGingerValueArray; out KwNames: TGingerStringArray;
  out KwValues: TGingerValueArray);
var
  I: Integer;
begin
  SetLength(Positional, Length(Args.Positional));
  for I := 0 to High(Args.Positional) do
    Positional[I] := GingerEvalExpr(Args.Positional[I], Ctx);
  SetLength(KwNames, Length(Args.KwNames));
  SetLength(KwValues, Length(Args.KwValues));
  for I := 0 to High(Args.KwNames) do
    KwNames[I] := Args.KwNames[I];
  for I := 0 to High(Args.KwValues) do
    KwValues[I] := GingerEvalExpr(Args.KwValues[I], Ctx);
end;

// Python-semantics floor division: rounds toward negative infinity, unlike
// Pascal's `div`/`/` which truncate toward zero. See ADR-0004.
function PyFloorDiv(A, B: Double): Double;
begin
  Result := Floor(A / B);
end;

// Python-semantics modulo: result takes the sign of the divisor B, unlike
// Pascal's `mod` which takes the sign of the dividend. See ADR-0004.
function PyMod(A, B: Double): Double;
begin
  Result := A - PyFloorDiv(A, B) * B;
end;

function EvalBinary(const Op: string; const L, R: TGingerValue): TGingerValue;
var
  BothInt: Boolean;
  LF, RF: Double;
  I, N: Int64;
  Items: TGingerValueArray;
begin
  if Op = 'and' then
  begin
    if not GingerIsTruthy(L) then Exit(L);
    Exit(R);
  end;
  if Op = 'or' then
  begin
    if GingerIsTruthy(L) then Exit(L);
    Exit(R);
  end;
  if Op = 'concat' then
    Exit(GingerStr(GingerToDisplayString(L) + GingerToDisplayString(R)));

  if Op = 'add' then
  begin
    if (L.Kind = gvString) and (R.Kind = gvString) then
      Exit(GingerStr(L.StrVal + R.StrVal));
    if (L.Kind = gvList) and (R.Kind = gvList) then
    begin
      Items := Copy(L.ListVal, 0, Length(L.ListVal));
      SetLength(Items, Length(Items) + Length(R.ListVal));
      for I := 0 to High(R.ListVal) do
        Items[Length(L.ListVal) + I] := R.ListVal[I];
      Exit(GingerList(Items));
    end;
  end;

  BothInt := (L.Kind = gvInt) and (R.Kind = gvInt);
  LF := GingerNumAsFloat(L);
  RF := GingerNumAsFloat(R);

  if Op = 'add' then
  begin
    if BothInt then Exit(GingerInt(L.IntVal + R.IntVal));
    Exit(GingerFloat(LF + RF));
  end
  else if Op = 'sub' then
  begin
    if BothInt then Exit(GingerInt(L.IntVal - R.IntVal));
    Exit(GingerFloat(LF - RF));
  end
  else if Op = 'mul' then
  begin
    if BothInt then Exit(GingerInt(L.IntVal * R.IntVal));
    Exit(GingerFloat(LF * RF));
  end
  else if Op = 'div' then
    Exit(GingerFloat(LF / RF))
  else if Op = 'floordiv' then
  begin
    if BothInt then Exit(GingerInt(Trunc(PyFloorDiv(LF, RF))));
    Exit(GingerFloat(PyFloorDiv(LF, RF)));
  end
  else if Op = 'mod' then
  begin
    if BothInt then Exit(GingerInt(Trunc(PyMod(LF, RF))));
    Exit(GingerFloat(PyMod(LF, RF)));
  end
  else if Op = 'pow' then
  begin
    if BothInt and (R.IntVal >= 0) then
    begin
      N := 1;
      for I := 1 to R.IntVal do N := N * L.IntVal;
      Exit(GingerInt(N));
    end;
    Exit(GingerFloat(Power(LF, RF)));
  end;

  raise EGingerEvalError.Create('Ginger: unsupported binary operator "' + Op + '"');
end;

function CompareNumeric(const L, R: TGingerValue; out Cmp: Integer): Boolean;
var
  LF, RF: Double;
begin
  Result := (L.Kind in [gvInt, gvFloat, gvBool]) and (R.Kind in [gvInt, gvFloat, gvBool]);
  if not Result then Exit;
  LF := GingerNumAsFloat(L);
  RF := GingerNumAsFloat(R);
  if LF < RF then Cmp := -1
  else if LF > RF then Cmp := 1
  else Cmp := 0;
end;

function EvalCompareOne(const Op: string; const L, R: TGingerValue): Boolean;
var
  Cmp, I: Integer;
  Found: Boolean;
begin
  if Op = 'eq' then Exit(GingerValuesEqual(L, R));
  if Op = 'ne' then Exit(not GingerValuesEqual(L, R));

  if Op = 'in' then
  begin
    case R.Kind of
      gvString: Exit((L.Kind = gvString) and ((L.StrVal = '') or (Pos(L.StrVal, R.StrVal) > 0)));
      gvList:
        begin
          for I := 0 to High(R.ListVal) do
            if GingerValuesEqual(L, R.ListVal[I]) then Exit(True);
          Exit(False);
        end;
      gvDict:
        begin
          GingerDictGet(R, GingerToDisplayString(L), Found);
          Exit(Found);
        end;
    else
      Exit(False);
    end;
  end;
  if Op = 'notin' then Exit(not EvalCompareOne('in', L, R));

  if Op = 'lt' then
  begin
    if CompareNumeric(L, R, Cmp) then Exit(Cmp < 0);
    if (L.Kind = gvString) and (R.Kind = gvString) then Exit(L.StrVal < R.StrVal);
    raise EGingerEvalError.Create('Ginger: "<" not supported between these value kinds');
  end;
  if Op = 'lte' then
  begin
    if CompareNumeric(L, R, Cmp) then Exit(Cmp <= 0);
    if (L.Kind = gvString) and (R.Kind = gvString) then Exit(L.StrVal <= R.StrVal);
    raise EGingerEvalError.Create('Ginger: "<=" not supported between these value kinds');
  end;
  if Op = 'gt' then
  begin
    if CompareNumeric(L, R, Cmp) then Exit(Cmp > 0);
    if (L.Kind = gvString) and (R.Kind = gvString) then Exit(L.StrVal > R.StrVal);
    raise EGingerEvalError.Create('Ginger: ">" not supported between these value kinds');
  end;
  if Op = 'gte' then
  begin
    if CompareNumeric(L, R, Cmp) then Exit(Cmp >= 0);
    if (L.Kind = gvString) and (R.Kind = gvString) then Exit(L.StrVal >= R.StrVal);
    raise EGingerEvalError.Create('Ginger: ">=" not supported between these value kinds');
  end;

  raise EGingerEvalError.Create('Ginger: unsupported comparison operator "' + Op + '"');
end;

function GingerEvalExpr(Node: TGingerNode; Ctx: TGingerContext): TGingerValue;
var
  I: Integer;
  Items: TGingerValueArray;
  D: TGingerValue;
  L, R, V, Cur: TGingerValue;
  OK: Boolean;
  FilterFunc: TGingerFilterFunc;
  TestFunc: TGingerTestFunc;
  Positional, KwValues: TGingerValueArray;
  KwNames: TGingerStringArray;
  IdxI: Int64;
begin
  if Node = nil then
    Exit(GingerUndefined);

  if Node is TGingerConst then
  begin
    case TGingerConst(Node).Kind of
      ckInt: Exit(GingerInt(TGingerConst(Node).IntVal));
      ckFloat: Exit(GingerFloat(TGingerConst(Node).FloatVal));
      ckString: Exit(GingerStr(TGingerConst(Node).StrVal));
      ckBool: Exit(GingerBool(TGingerConst(Node).BoolVal));
      ckNone: Exit(GingerNone);
    end;
  end;

  if Node is TGingerNameNode then
    Exit(Ctx.GetVar(TGingerNameNode(Node).Name));

  if Node is TGingerTuple then
  begin
    SetLength(Items, Length(TGingerTuple(Node).Items));
    for I := 0 to High(Items) do
      Items[I] := GingerEvalExpr(TGingerTuple(Node).Items[I], Ctx);
    Exit(GingerList(Items));
  end;

  if Node is TGingerList then
  begin
    SetLength(Items, Length(TGingerList(Node).Items));
    for I := 0 to High(Items) do
      Items[I] := GingerEvalExpr(TGingerList(Node).Items[I], Ctx);
    Exit(GingerList(Items));
  end;

  if Node is TGingerDict then
  begin
    D := GingerEmptyDict;
    for I := 0 to High(TGingerDict(Node).Keys) do
      D := GingerDictSet(D, GingerToDisplayString(
        GingerEvalExpr(TGingerDict(Node).Keys[I], Ctx)),
        GingerEvalExpr(TGingerDict(Node).Values[I], Ctx));
    Exit(D);
  end;

  if Node is TGingerUnary then
  begin
    V := GingerEvalExpr(TGingerUnary(Node).Operand, Ctx);
    if TGingerUnary(Node).Op = 'not' then
      Exit(GingerBool(not GingerIsTruthy(V)));
    if TGingerUnary(Node).Op = 'neg' then
    begin
      if V.Kind = gvInt then Exit(GingerInt(-V.IntVal));
      Exit(GingerFloat(-GingerNumAsFloat(V)));
    end;
    if TGingerUnary(Node).Op = 'pos' then
      Exit(V);
    raise EGingerEvalError.Create('Ginger: unsupported unary operator "' + TGingerUnary(Node).Op + '"');
  end;

  if Node is TGingerBinary then
  begin
    L := GingerEvalExpr(TGingerBinary(Node).Left, Ctx);
    // and/or still need their own short-circuit skip of the right side,
    // but EvalBinary needs both sides evaluated eagerly here since
    // GingerBinary already parsed both operands at parse time; Jinja
    // templates don't rely on side effects in expressions, so eager
    // evaluation of R is harmless.
    R := GingerEvalExpr(TGingerBinary(Node).Right, Ctx);
    Exit(EvalBinary(TGingerBinary(Node).Op, L, R));
  end;

  if Node is TGingerCompare then
  begin
    Cur := GingerEvalExpr(TGingerCompare(Node).Left, Ctx);
    for I := 0 to High(TGingerCompare(Node).Ops) do
    begin
      R := GingerEvalExpr(TGingerCompare(Node).Comparators[I], Ctx);
      if not EvalCompareOne(TGingerCompare(Node).Ops[I], Cur, R) then
        Exit(GingerBool(False));
      Cur := R;
    end;
    Exit(GingerBool(True));
  end;

  if Node is TGingerCondExpr then
  begin
    if GingerIsTruthy(GingerEvalExpr(TGingerCondExpr(Node).Test, Ctx)) then
      Exit(GingerEvalExpr(TGingerCondExpr(Node).ThenExpr, Ctx))
    else if TGingerCondExpr(Node).ElseExpr <> nil then
      Exit(GingerEvalExpr(TGingerCondExpr(Node).ElseExpr, Ctx))
    else
      Exit(GingerUndefined);
  end;

  if Node is TGingerGetAttr then
  begin
    V := GingerEvalExpr(TGingerGetAttr(Node).Obj, Ctx);
    if V.Kind = gvDict then
    begin
      Result := GingerDictGet(V, TGingerGetAttr(Node).AttrName, OK);
      if OK then Exit(Result);
    end;
    Exit(GingerUndefined);
  end;

  if Node is TGingerGetItem then
  begin
    V := GingerEvalExpr(TGingerGetItem(Node).Obj, Ctx);
    R := GingerEvalExpr(TGingerGetItem(Node).Index, Ctx);
    case V.Kind of
      gvList:
        begin
          IdxI := Trunc(GingerNumAsFloat(R));
          if IdxI < 0 then IdxI := IdxI + Length(V.ListVal);
          if (IdxI >= 0) and (IdxI <= High(V.ListVal)) then
            Exit(V.ListVal[IdxI]);
          Exit(GingerUndefined);
        end;
      gvString:
        begin
          IdxI := Trunc(GingerNumAsFloat(R));
          if IdxI < 0 then IdxI := IdxI + Length(V.StrVal);
          if (IdxI >= 0) and (IdxI < Length(V.StrVal)) then
            Exit(GingerStr(V.StrVal[IdxI + 1]));
          Exit(GingerUndefined);
        end;
      gvDict:
        begin
          Result := GingerDictGet(V, GingerToDisplayString(R), OK);
          if OK then Exit(Result);
          Exit(GingerUndefined);
        end;
    else
      Exit(GingerUndefined);
    end;
  end;

  if Node is TGingerFilter then
  begin
    V := GingerEvalExpr(TGingerFilter(Node).Node, Ctx);
    GingerEvalArgs(TGingerFilter(Node).Args, Ctx, Positional, KwNames, KwValues);
    if not GingerLookupFilter(TGingerFilter(Node).FilterName, FilterFunc) then
      raise EGingerEvalError.Create('Ginger: no filter named "' + TGingerFilter(Node).FilterName + '"');
    Exit(FilterFunc(V, Positional, KwNames, KwValues));
  end;

  if Node is TGingerTest then
  begin
    V := GingerEvalExpr(TGingerTest(Node).Node, Ctx);
    GingerEvalArgs(TGingerTest(Node).Args, Ctx, Positional, KwNames, KwValues);
    if not GingerLookupTest(TGingerTest(Node).TestName, TestFunc) then
      raise EGingerEvalError.Create('Ginger: no test named "' + TGingerTest(Node).TestName + '"');
    OK := TestFunc(V, Positional);
    if TGingerTest(Node).Negated then OK := not OK;
    Exit(GingerBool(OK));
  end;

  if Node is TGingerCall then
  begin
    V := GingerEvalExpr(TGingerCall(Node).Callee, Ctx);
    if V.Kind = gvCallable then
    begin
      GingerEvalArgs(TGingerCall(Node).Args, Ctx, Positional, KwNames, KwValues);
      Exit(GingerStr(TGingerCallableFunc(V.CallableVal)(Positional, KwNames, KwValues)));
    end;
    raise EGingerEvalError.Create('Ginger: function calls are not supported yet');
  end;

  raise EGingerEvalError.Create('Ginger: cannot evaluate this expression node yet');
end;

end.
