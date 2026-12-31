{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerEval;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, GingerValue, GingerContext, GingerAst, GingerFilters, GingerUtf8,
  GingerGlobals;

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

// *DynArgs's value coerced to a positional-argument array -- same
// list/string/dict-keys coercion GingerIterableToItems (GingerRender.pas)
// uses for "{% for %}", including its leniency of iterating Undefined as
// empty rather than raising; a concrete non-iterable value (int/float/
// bool/None/callable) raises, matching real Jinja's "value after * must
// be an iterable" (ADR-0049).
function DynArgsToPositional(const V: TGingerValue): TGingerValueArray;
var
  Chars: TGingerCharArray;
  J: Integer;
begin
  case V.Kind of
    gvUndefined: Result := nil;
    gvList: Result := V.ListVal;
    gvString:
      begin
        Chars := Utf8SplitChars(V.StrVal);
        SetLength(Result, Length(Chars));
        for J := 0 to High(Result) do
          Result[J] := GingerStr(Chars[J]);
      end;
    gvDict:
      begin
        SetLength(Result, Length(V.DictKeys));
        for J := 0 to High(Result) do
          Result[J] := GingerStr(V.DictKeys[J]);
      end;
  else
    raise EGingerEvalError.Create('Ginger: value after "*" must be an iterable');
  end;
end;

// **DynKwargs's value merged into KwNames/KwValues -- only a dict is
// accepted as a mapping (ADR-0049; Undefined included, unlike *DynArgs's
// leniency, since real Jinja's ** also fails on an undefined mapping).
// A key already present as an explicit name=value kwarg raises, matching
// Python's own "got multiple values for keyword argument" TypeError.
procedure ApplyDynKwargs(const V: TGingerValue; var KwNames: TGingerStringArray;
  var KwValues: TGingerValueArray);
var
  J, K: Integer;
begin
  if V.Kind <> gvDict then
    raise EGingerEvalError.Create('Ginger: argument after "**" must be a mapping');
  for J := 0 to High(V.DictKeys) do
  begin
    for K := 0 to High(KwNames) do
      if KwNames[K] = V.DictKeys[J] then
        raise EGingerEvalError.CreateFmt(
          'Ginger: got multiple values for keyword argument "%s"', [V.DictKeys[J]]);
    SetLength(KwNames, Length(KwNames) + 1);
    KwNames[High(KwNames)] := V.DictKeys[J];
    SetLength(KwValues, Length(KwValues) + 1);
    KwValues[High(KwValues)] := V.DictVals[J];
  end;
end;

procedure GingerEvalArgs(const Args: TGingerArgs; Ctx: TGingerContext;
  out Positional: TGingerValueArray; out KwNames: TGingerStringArray;
  out KwValues: TGingerValueArray);
var
  I: Integer;
  Unpacked: TGingerValueArray;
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
  if Args.DynArgs <> nil then
  begin
    Unpacked := DynArgsToPositional(GingerEvalExpr(Args.DynArgs, Ctx));
    for I := 0 to High(Unpacked) do
    begin
      SetLength(Positional, Length(Positional) + 1);
      Positional[High(Positional)] := Unpacked[I];
    end;
  end;
  if Args.DynKwargs <> nil then
    ApplyDynKwargs(GingerEvalExpr(Args.DynKwargs, Ctx), KwNames, KwValues);
end;

// PyFloorDiv/PyMod moved to GingerValue.pas (ADR-0040) for sharing with
// GingerFilters.pas's even/odd/divisibleby tests; still used here as-is.

// Safe-propagating concatenation (ADR-0021), matching Python markupsafe's
// own Markup.__add__/__radd__: if either side is already Safe, the
// *other* side gets HTML-escaped (a Safe side is trusted as-is, never
// re-escaped) and the result is Safe; if neither side is Safe, it's a
// plain concatenation, same as before this ADR. Used unconditionally by
// "+" (Python's `+` always goes through Markup.__add__ when either
// operand is Markup, autoescape or not); "~" only reaches this when
// autoescape is on -- see the "concat" branch in EvalBinary.
function GingerConcatStrings(const LStr, RStr: string; LSafe, RSafe: Boolean): TGingerValue;
var
  LOut, ROut: string;
begin
  if not LSafe and not RSafe then
    Exit(GingerStr(LStr + RStr));
  if LSafe then LOut := LStr else LOut := GingerEscapeHtml(LStr).StrVal;
  if RSafe then ROut := RStr else ROut := GingerEscapeHtml(RStr).StrVal;
  Result := GingerSafeStr(LOut + ROut);
end;

function EvalBinary(const Op: string; const L, R: TGingerValue; Autoescape: Boolean): TGingerValue;
var
  BothInt: Boolean;
  LF, RF: Double;
  I: Integer;
  N: Int64;
  Items: TGingerValueArray;
  LStr, RStr: string;
  LSafe, RSafe: Boolean;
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
  begin
    if L.Kind = gvString then LStr := L.StrVal else LStr := GingerToDisplayString(L);
    if R.Kind = gvString then RStr := R.StrVal else RStr := GingerToDisplayString(R);
    // Matches upstream's own split: "~" compiles to markup_join only when
    // autoescape is on; otherwise str_join just concatenates the plain
    // text, ignoring Safe on either side (unlike "+", which always goes
    // through Markup.__add__ regardless of autoescape).
    if not Autoescape then
      Exit(GingerStr(LStr + RStr));
    if L.Kind = gvString then LSafe := L.Safe else LSafe := False;
    if R.Kind = gvString then RSafe := R.Safe else RSafe := False;
    Exit(GingerConcatStrings(LStr, RStr, LSafe, RSafe));
  end;

  if Op = 'add' then
  begin
    if (L.Kind = gvString) and (R.Kind = gvString) then
      Exit(GingerConcatStrings(L.StrVal, R.StrVal, L.Safe, R.Safe));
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
  begin
    // ADR-0040: ground-truthed "9 / 0" raises ZeroDivisionError upstream --
    // left to FPC this would raise EZeroDivide/EDivByZero instead, the
    // wrong exception class for callers expecting EGingerEvalError.
    if RF = 0 then
      raise EGingerEvalError.Create('Ginger: division by zero');
    Exit(GingerFloat(LF / RF));
  end
  else if Op = 'floordiv' then
  begin
    if RF = 0 then
      raise EGingerEvalError.Create('Ginger: integer division or modulo by zero');
    // ADR-0040: exact Int64 arithmetic when both operands are int --
    // routing through LF/RF (Double) loses precision above 2^53.
    if BothInt then Exit(GingerInt(PyFloorDivInt(L.IntVal, R.IntVal)));
    Exit(GingerFloat(PyFloorDiv(LF, RF)));
  end
  else if Op = 'mod' then
  begin
    if RF = 0 then
      raise EGingerEvalError.Create('Ginger: integer division or modulo by zero');
    if BothInt then Exit(GingerInt(PyModInt(L.IntVal, R.IntVal)));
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

// eq/ne/in/notin/lt/lte/gt/gte all delegate to GingerValue.pas (ADR-0040),
// which GingerFilters.pas's "is" tests (eq/ne/lt/le/gt/ge/in) now share.
function EvalCompareOne(const Op: string; const L, R: TGingerValue): Boolean;
begin
  if Op = 'eq' then Exit(GingerValuesEqual(L, R));
  if Op = 'ne' then Exit(not GingerValuesEqual(L, R));
  if Op = 'in' then Exit(GingerValueIn(L, R));
  if Op = 'notin' then Exit(not GingerValueIn(L, R));
  if (Op = 'lt') or (Op = 'lte') or (Op = 'gt') or (Op = 'gte') then
    Exit(GingerCompareOrder(Op, L, R));
  raise EGingerEvalError.Create('Ginger: unsupported comparison operator "' + Op + '"');
end;

// A dict's built-in "methods" (ADR-0019) -- items/keys/values/get.
// Dispatched only when GetAttr on the dict found no key by that name
// (key-first, documented as a deliberate deviation from real Jinja,
// which checks the attribute before the key): a dict genuinely holding
// its own "items" binding -- an {% import %} namespace exposing a
// macro literally named `items`, say -- is never shadowed by this.
// Returns False (ResultVal untouched) for any other method name, so
// the caller falls through to the usual "not callable" error.
function GingerCallDictMethod(const D: TGingerValue; const MethodName: string;
  const Positional: TGingerValueArray; out ResultVal: TGingerValue): Boolean;
var
  I: Integer;
  Pair: TGingerValueArray;
  Items: TGingerValueArray;
  Key: string;
  Found: Boolean;
begin
  Result := True;
  if MethodName = 'items' then
  begin
    SetLength(Items, Length(D.DictKeys));
    for I := 0 to High(D.DictKeys) do
    begin
      SetLength(Pair, 2);
      Pair[0] := GingerStr(D.DictKeys[I]);
      Pair[1] := D.DictVals[I];
      Items[I] := GingerList(Pair);
    end;
    ResultVal := GingerList(Items);
  end
  else if MethodName = 'keys' then
  begin
    SetLength(Items, Length(D.DictKeys));
    for I := 0 to High(D.DictKeys) do
      Items[I] := GingerStr(D.DictKeys[I]);
    ResultVal := GingerList(Items);
  end
  else if MethodName = 'values' then
    ResultVal := GingerList(Copy(D.DictVals, 0, Length(D.DictVals)))
  else if MethodName = 'get' then
  begin
    if Length(Positional) = 0 then
      raise EGingerEvalError.Create('Ginger: dict.get() needs a key argument');
    if Positional[0].Kind = gvString then
      Key := Positional[0].StrVal
    else
      Key := GingerToDisplayString(Positional[0]);
    ResultVal := GingerDictGet(D, Key, Found);
    if not Found then
    begin
      if Length(Positional) > 1 then
        ResultVal := Positional[1]
      else
        ResultVal := GingerUndefined;
    end;
  end
  else
    Result := False;
end;

function GingerEvalExpr(Node: TGingerNode; Ctx: TGingerContext): TGingerValue;
var
  I: Integer;
  Items: TGingerValueArray;
  D: TGingerValue;
  L, R, V, Cur: TGingerValue;
  OK: Boolean;
  FilterFunc: TGingerFilterFunc;
  EvalCtxFilterFunc: TGingerEvalCtxFilterFunc;
  EnvAwareFilterFunc: TGingerEnvAwareFilterFunc;
  TestFunc: TGingerTestFunc;
  Positional, KwValues: TGingerValueArray;
  KwNames: TGingerStringArray;
  IdxI: Int64;
  BaseVal, MethodResult: TGingerValue;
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
  begin
    // ADR-0038: globals (range/dict/cycler/joiner) are a fallback, only
    // consulted when nothing is bound under that name in any frame --
    // a context variable of the same spelling always wins, matching
    // upstream's context-over-globals resolution order.
    Result := Ctx.GetVar(TGingerNameNode(Node).Name);
    if Result.Kind = gvUndefined then
      GingerLookupGlobal(TGingerNameNode(Node).Name, Ctx, Result);
    Exit(Result);
  end;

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
    // ADR-0024: the "~" branch inside EvalBinary is a lexical decision
    // (upstream's visit_Concat reads frame.eval_ctx, not context.eval_ctx) --
    // EffectiveAutoescape, not the live/dynamic Autoescape, so a macro/
    // caller()/block body concatenating with "~" escapes according to
    // where it was written, not wherever it happens to be called from.
    Exit(EvalBinary(TGingerBinary(Node).Op, L, R, Ctx.EffectiveAutoescape));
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
      if OK then
      begin
        // ADR-0038: a cycler's "current" is a live @property upstream,
        // not a stored snapshot -- see AutoInvoke's own doc comment.
        if (Result.Kind = gvCallable) and Result.AutoInvoke then
          Exit(TGingerCallableFunc(Result.CallableVal)([], [], []));
        Exit(Result);
      end;
    end
    else if V.Kind = gvNamespace then
    begin
      // ADR-0039: a missing attribute is plain Undefined, not a raise --
      // ground-truthed: "{{ ns.missing }}" on a freshly created
      // namespace() renders empty, same lenient shape every other
      // Undefined access in this codebase already has.
      Result := V.NamespaceVal.Get(TGingerGetAttr(Node).AttrName, OK);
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
          if IdxI < 0 then IdxI := IdxI + Utf8Length(V.StrVal);
          if (IdxI >= 0) and (IdxI < Utf8Length(V.StrVal)) then
          begin
            // Markup.__getitem__ (markupsafe.py:252-253) wraps its
            // result in self.__class__(...), so indexing a Safe string
            // keeps it Safe -- confirmed against a real Jinja render:
            // ("<b>"|safe)[0] renders '<' unescaped under autoescape,
            // while "<b>"[0] renders '&lt;'. Same mechanism ADR-0021's
            // first/last follow-up already found for |last.
            if V.Safe then
              Exit(GingerSafeStr(Utf8CharAt(V.StrVal, IdxI + 1)))
            else
              Exit(GingerStr(Utf8CharAt(V.StrVal, IdxI + 1)));
          end;
          Exit(GingerUndefined);
        end;
      gvDict:
        begin
          Result := GingerDictGet(V, GingerToDisplayString(R), OK);
          if OK then Exit(Result);
          Exit(GingerUndefined);
        end;
      // ADR-0039: ground-truthed -- "{% set ns = namespace(a=1) %}
      // {{ ns['a'] }}" prints "1" upstream too. Namespace has no
      // __getitem__ of its own, so Environment.getitem falls back to
      // getattr -- same fallback this branch takes here.
      gvNamespace:
        begin
          Result := V.NamespaceVal.Get(GingerToDisplayString(R), OK);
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
    // Environment-registered filters (Ctx.EnvFilters/EnvEvalCtxFilters,
    // via TGingerEnvironment.RegisterFilter/RegisterEvalCtxFilter) are
    // checked first, in full before falling back to the process-wide
    // registry below -- so one of either kind, registered on this
    // render's Environment, shadows a process-wide filter of the same
    // name outright, regardless of which of the two kinds either one
    // is. A direct GingerRenderTemplate caller with no Environment at
    // all sees both EnvFilters arrays empty and behaves exactly as
    // before this feature existed.
    if GingerLookupEnvEvalCtxFilter(Ctx, TGingerFilter(Node).FilterName, EvalCtxFilterFunc) then
      Exit(EvalCtxFilterFunc(V, Positional, KwNames, KwValues, Ctx.Autoescape, Ctx.Locale, Ctx.TitlecaseWords));
    if GingerLookupEnvFilter(Ctx, TGingerFilter(Node).FilterName, FilterFunc) then
      Exit(FilterFunc(V, Positional, KwNames, KwValues));
    if GingerLookupEvalCtxFilter(TGingerFilter(Node).FilterName, EvalCtxFilterFunc) then
      Exit(EvalCtxFilterFunc(V, Positional, KwNames, KwValues, Ctx.Autoescape, Ctx.Locale, Ctx.TitlecaseWords));
    if GingerLookupFilter(TGingerFilter(Node).FilterName, FilterFunc) then
      Exit(FilterFunc(V, Positional, KwNames, KwValues));
    // ADR-0053: the env-aware registry (map/select/reject/selectattr/
    // rejectattr -- the only filters that need to look another
    // filter/test up by name) is checked last, same tier as the plain
    // registry above it would otherwise occupy; it is always
    // process-wide, never Environment-registerable itself.
    if not GingerLookupEnvAwareFilter(TGingerFilter(Node).FilterName, EnvAwareFilterFunc) then
      raise EGingerEvalError.Create('Ginger: no filter named "' + TGingerFilter(Node).FilterName + '"');
    Exit(EnvAwareFilterFunc(V, Positional, KwNames, KwValues, Ctx.Autoescape, Ctx.Locale,
      Ctx.TitlecaseWords, Ctx.EnvFilters, Ctx.EnvEvalCtxFilters, Ctx.EnvTests));
  end;

  if Node is TGingerTest then
  begin
    V := GingerEvalExpr(TGingerTest(Node).Node, Ctx);
    GingerEvalArgs(TGingerTest(Node).Args, Ctx, Positional, KwNames, KwValues);
    if not (GingerLookupEnvTest(Ctx, TGingerTest(Node).TestName, TestFunc)
      or GingerLookupTest(TGingerTest(Node).TestName, TestFunc)) then
      raise EGingerEvalError.Create('Ginger: no test named "' + TGingerTest(Node).TestName + '"');
    OK := TestFunc(V, Positional);
    if TGingerTest(Node).Negated then OK := not OK;
    Exit(GingerBool(OK));
  end;

  if Node is TGingerCall then
  begin
    // Method-call dispatch (ADR-0019): only when the callee is itself
    // an attribute access and the base value is a dict with no key by
    // that name -- key-first, so a dict's own binding always wins over
    // a built-in method of the same name. Bypasses the gvCallable/
    // TGingerCallableFunc machinery entirely -- a dict has no single
    // bound callable per method name the way a macro/super()/caller()
    // binding does, so dispatch has to happen here by name instead.
    if TGingerCall(Node).Callee is TGingerGetAttr then
    begin
      BaseVal := GingerEvalExpr(TGingerGetAttr(TGingerCall(Node).Callee).Obj, Ctx);
      if BaseVal.Kind = gvDict then
      begin
        GingerDictGet(BaseVal, TGingerGetAttr(TGingerCall(Node).Callee).AttrName, OK);
        if not OK then
        begin
          GingerEvalArgs(TGingerCall(Node).Args, Ctx, Positional, KwNames, KwValues);
          if GingerCallDictMethod(BaseVal, TGingerGetAttr(TGingerCall(Node).Callee).AttrName,
            Positional, MethodResult) then
            Exit(MethodResult);
        end;
      end;
    end;

    V := GingerEvalExpr(TGingerCall(Node).Callee, Ctx);
    if V.Kind = gvCallable then
    begin
      GingerEvalArgs(TGingerCall(Node).Args, Ctx, Positional, KwNames, KwValues);
      Exit(TGingerCallableFunc(V.CallableVal)(Positional, KwNames, KwValues));
    end;
    // ADR-0033: "loop" is a dict (index/first/last/... keys) that is
    // *also* callable, matching upstream's LoopContext (a plain class
    // with both @property accessors and __call__, not a dict at all --
    // but TGingerValue is a flat record, so the existing CallableVal
    // field already exists on a gvDict value; every dict-constructing
    // site in this codebase starts from Default(TGingerValue)/
    // GingerEmptyDict, so CallableVal.Code is never garbage here).
    if (V.Kind = gvDict) and Assigned(TMethod(V.CallableVal).Code) then
    begin
      GingerEvalArgs(TGingerCall(Node).Args, Ctx, Positional, KwNames, KwValues);
      Exit(TGingerCallableFunc(V.CallableVal)(Positional, KwNames, KwValues));
    end;
    raise EGingerEvalError.Create('Ginger: function calls are not supported yet');
  end;

  raise EGingerEvalError.Create('Ginger: cannot evaluate this expression node yet');
end;

end.
