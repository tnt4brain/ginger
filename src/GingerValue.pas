{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerValue;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TGingerValueKind = (gvUndefined, gvNone, gvBool, gvInt, gvFloat, gvString,
    gvList, gvDict, gvCallable, gvNamespace);

  // ADR-0039: forward-declared so TGingerValue (below) can hold a
  // reference to it -- same chicken/egg problem CallableVal's TMethod
  // trick already sidesteps, but this one genuinely needs a real class,
  // not a generic Code/Data pair: namespace() is Jinja's one value with
  // true reference (not copy-on-write) semantics -- {% set ns.attr = x %}
  // must mutate the SAME object every alias of "ns" sees, surviving a
  // {% for %}/{% if %} frame pop on purpose. Declared for real, with its
  // own array-of-TGingerValue fields, right after TGingerValue below.
  TGingerNamespaceObject = class;

  TGingerValue = record
    Kind: TGingerValueKind;
    BoolVal: Boolean;
    IntVal: Int64;
    FloatVal: Double;
    StrVal: string;
    ListVal: array of TGingerValue;
    // Dicts are parallel arrays (small association list, linear scan) --
    // this sidesteps declaring a separate "TGingerDictEntry" record that
    // would mutually reference TGingerValue before either is complete.
    DictKeys: array of string;
    DictVals: array of TGingerValue;
    // Stored generically (TMethod -- Code+Data, same layout FPC gives any
    // "of object" method pointer) for the same reason: the *real* typed
    // signature, TGingerCallableFunc below, takes TGingerValue by value in
    // its parameters, so it cannot itself be a field of TGingerValue
    // (TGingerValue would still be incomplete at that point). Cast through
    // TGingerCallableFunc(CallableVal) / TMethod(SomeCallableFunc) to use it
    // as what it actually is.
    CallableVal: TMethod;
    // ADR-0021: true only for a gvString already HTML-escaped (or
    // explicitly marked trusted via the "safe" filter) -- autoescape's
    // {{ output }} site skips escaping it a second time. Meaningless
    // for every other Kind; always False unless a constructor sets it,
    // since every TGingerValue-returning function here starts from
    // Default(TGingerValue).
    Safe: Boolean;
    // ADR-0038: true only for a gvCallable meant to be read as a plain
    // attribute, not called explicitly -- e.g. cycler(...)'s "current",
    // which upstream's Cycler.current is a real @property (live, reflects
    // the object's mutable position), not a stored snapshot. A bare
    // GetAttr (GingerEval.pas) invokes it with no arguments and returns
    // that instead of the raw callable. `c.current()` (an explicit call)
    // raises "function calls are not supported yet" -- the GetAttr it
    // evaluates already auto-invokes, so the Call site sees a plain
    // value, not something gvCallable, and has nothing left to call.
    // Matches upstream's own shape (calling a non-callable also raises
    // there), just with a different message.
    // Always False unless a constructor sets it, same as Safe above.
    AutoInvoke: Boolean;
    // ADR-0039: only meaningful for Kind = gvNamespace -- see
    // TGingerNamespaceObject below. Never Freed/managed by TGingerValue
    // itself (classes aren't compiler-managed the way string/array
    // fields are); owned the same way a cycler/joiner object already
    // is (ADR-0038/ADR-0039), via Ctx.OwnObjectAtRoot -- the render's
    // own root frame, not whatever frame was live when namespace()
    // happened to be called. A namespace (like a cycler/joiner) can be
    // assigned onto another object that outlives its own creating
    // frame (a {% for %} body, say), so tying it to that frame would
    // dangle; tying it to the whole render instead safely over-
    // approximates Python's real "lives while referenced" lifetime.
    NamespaceVal: TGingerNamespaceObject;
  end;

  TGingerValueArray = array of TGingerValue;

  // ADR-0039: a namespace's attributes, as a small parallel-array
  // association list -- same shape as TGingerValue's own DictKeys/
  // DictVals, just living on a real object instead of inside the value
  // record, so every TGingerValue copy of a gvNamespace (e.g. each
  // alias bound by `{% set ns2 = ns %}`) shares the exact same storage.
  TGingerNamespaceObject = class
  private
    Keys: array of string;
    Vals: array of TGingerValue;
  public
    function Get(const Key: string; out Found: Boolean): TGingerValue;
    procedure SetAttr(const Key: string; const Value: TGingerValue);
  end;

  // Positional/KwNames/KwValues mirror EvalArgs's own output shape, so a
  // TGingerCall site (GingerEval.pas) can hand them through unchanged to a
  // builtin (super(), ADR-0008) or a template-defined macro (ADR-0009).
  // Returns a real TGingerValue (ADR-0020), not rendered text -- a macro/
  // super()/caller() wraps its rendered body in GingerStr, but a callable
  // like loop.cycle() can hand back the original, un-stringified value.
  TGingerCallableFunc = function(const Positional: TGingerValueArray;
    const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue of object;

  EGingerEvalError = class(Exception);

function GingerUndefined: TGingerValue;
function GingerNone: TGingerValue;
function GingerBool(V: Boolean): TGingerValue;
function GingerInt(V: Int64): TGingerValue;
function GingerFloat(V: Double): TGingerValue;
function GingerStr(const V: string): TGingerValue;
function GingerList(const Items: TGingerValueArray): TGingerValue;
function GingerEmptyDict: TGingerValue;
function GingerCallable(V: TGingerCallableFunc): TGingerValue;
// ADR-0038: see the AutoInvoke field's own doc comment above.
function GingerAutoInvokeCallable(V: TGingerCallableFunc): TGingerValue;
// ADR-0039: wraps an already-created TGingerNamespaceObject as a value.
function GingerNamespaceVal(Obj: TGingerNamespaceObject): TGingerValue;
// A string already safe to emit as-is under autoescape -- either
// pre-escaped HTML, or explicitly trusted via the "safe" filter.
function GingerSafeStr(const V: string): TGingerValue;
// Escapes &, <, >, ' and " in that order (matching Python markupsafe's
// own _escape_inner exactly -- & first, so the entities it introduces
// for the other four characters are never themselves re-escaped), and
// returns the result already marked Safe.
function GingerEscapeHtml(const V: string): TGingerValue;

function GingerIsTruthy(const V: TGingerValue): Boolean;
// Python str()-style rendering, used both for {{ output }} and for the
// "repr"-like display of list/dict elements (which quote strings).
function GingerToDisplayString(const V: TGingerValue): string;
function GingerToReprString(const V: TGingerValue): string;

function GingerDictGet(const D: TGingerValue; const Key: string; out Found: Boolean): TGingerValue;
function GingerDictSet(const D: TGingerValue; const Key: string; const Value: TGingerValue): TGingerValue;

function GingerNumAsFloat(const V: TGingerValue): Double;
// Exact Int64 reading of a gvInt/gvBool -- ADR-0040, see GingerValuesEqual.
function GingerNumAsInt(const V: TGingerValue): Int64;
function GingerValuesEqual(const A, B: TGingerValue): Boolean;

// ADR-0040: moved here from GingerEval.pas (which already depends on
// GingerFilters.pas) so GingerFilters.pas's "is" tests -- even/odd/
// divisibleby/eq/ne/lt/le/gt/ge/in -- can share these exact semantics
// without creating a GingerFilters -> GingerEval circular dependency.
function PyFloorDiv(A, B: Double): Double;
function PyMod(A, B: Double): Double;
// Exact Int64 floor-division/modulo (ADR-0040) -- for "//"/"%" on two
// actual gvInt operands, which must not lose precision above 2^53 the
// way routing through Double would (see PyFloorDiv's own comment).
function PyFloorDivInt(A, B: Int64): Int64;
function PyModInt(A, B: Int64): Int64;
function GingerCompareNumeric(const L, R: TGingerValue; out Cmp: Integer): Boolean;
function GingerCompareOrder(const Op: string; const L, R: TGingerValue): Boolean;
function GingerValueIn(const L, R: TGingerValue): Boolean;

implementation

var
  // ADR-0039: the stack of TGingerNamespaceObjects currently being
  // walked by GingerToDisplayString's gvNamespace branch -- a plain
  // unit-level var, not a parameter threaded through every value-
  // printing function. This introduces a new constraint: two renders
  // (on different threads) must never call GingerToDisplayString on a
  // namespace value concurrently, since they would share this one
  // stack. Always empty again once the outermost GingerToDisplayString
  // call for a given {{ }} returns (push/pop is a matched try/finally
  // around each recursion).
  NamespaceDisplayStack: array of TGingerNamespaceObject;

function NamespaceOnDisplayStack(Obj: TGingerNamespaceObject): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(NamespaceDisplayStack) do
    if NamespaceDisplayStack[I] = Obj then Exit(True);
end;

function GingerUndefined: TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvUndefined;
end;

function GingerNone: TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvNone;
end;

function GingerBool(V: Boolean): TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvBool;
  Result.BoolVal := V;
end;

function GingerInt(V: Int64): TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvInt;
  Result.IntVal := V;
end;

function GingerFloat(V: Double): TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvFloat;
  Result.FloatVal := V;
end;

function GingerStr(const V: string): TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvString;
  Result.StrVal := V;
end;

function GingerSafeStr(const V: string): TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvString;
  Result.StrVal := V;
  Result.Safe := True;
end;

function GingerEscapeHtml(const V: string): TGingerValue;
var
  S: string;
begin
  S := V;
  S := StringReplace(S, '&', '&amp;', [rfReplaceAll]);
  S := StringReplace(S, '>', '&gt;', [rfReplaceAll]);
  S := StringReplace(S, '<', '&lt;', [rfReplaceAll]);
  S := StringReplace(S, '''', '&#39;', [rfReplaceAll]);
  S := StringReplace(S, '"', '&#34;', [rfReplaceAll]);
  Result := GingerSafeStr(S);
end;

function GingerList(const Items: TGingerValueArray): TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvList;
  Result.ListVal := Items;
end;

function GingerEmptyDict: TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvDict;
end;

function GingerCallable(V: TGingerCallableFunc): TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvCallable;
  Result.CallableVal := TMethod(V);
end;

function GingerAutoInvokeCallable(V: TGingerCallableFunc): TGingerValue;
begin
  Result := GingerCallable(V);
  Result.AutoInvoke := True;
end;

function GingerNamespaceVal(Obj: TGingerNamespaceObject): TGingerValue;
begin
  Result := Default(TGingerValue);
  Result.Kind := gvNamespace;
  Result.NamespaceVal := Obj;
end;

function TGingerNamespaceObject.Get(const Key: string; out Found: Boolean): TGingerValue;
var
  I: Integer;
begin
  Found := False;
  Result := GingerUndefined;
  for I := 0 to High(Keys) do
    if Keys[I] = Key then
    begin
      Found := True;
      Result := Vals[I];
      Exit;
    end;
end;

procedure TGingerNamespaceObject.SetAttr(const Key: string; const Value: TGingerValue);
var
  I: Integer;
begin
  for I := 0 to High(Keys) do
    if Keys[I] = Key then
    begin
      Vals[I] := Value;
      Exit;
    end;
  SetLength(Keys, Length(Keys) + 1);
  SetLength(Vals, Length(Vals) + 1);
  Keys[High(Keys)] := Key;
  Vals[High(Vals)] := Value;
end;

function GingerIsTruthy(const V: TGingerValue): Boolean;
begin
  case V.Kind of
    gvUndefined, gvNone: Result := False;
    gvBool: Result := V.BoolVal;
    gvInt: Result := V.IntVal <> 0;
    gvFloat: Result := V.FloatVal <> 0;
    gvString: Result := V.StrVal <> '';
    gvList: Result := Length(V.ListVal) > 0;
    gvDict: Result := Length(V.DictKeys) > 0;
    // ADR-0039: ground-truthed -- an empty namespace() is still truthy
    // ("yes" if namespace() else "no" -> "yes"), unlike an empty dict.
    // jinja2.utils.Namespace's own __mro__ is just (Namespace, object)
    // -- a plain class, no Mapping/MutableMapping base at all (checked
    // directly, not assumed) -- so it gets object's default truthiness,
    // never anything keyed off its attribute count.
    gvNamespace: Result := True;
  else
    Result := False;
  end;
end;

// Shortest round-trip float formatting so 1.0 prints as "1.0" (not "1",
// which is what FloatToStr gives) and 0.1 prints as "0.1" (not full
// double precision noise). Mirrors Python's repr(float) closely enough
// for the ported test expectations.
function FormatGingerFloat(V: Double): string;
var
  S: string;
begin
  S := FloatToStr(V, DefaultFormatSettings);
  if (Pos('.', S) = 0) and (Pos('E', S) = 0) and (Pos('e', S) = 0) and
     (Pos('N', S) = 0) and (Pos('I', S) = 0) then
    S := S + '.0';
  Result := S;
end;

function GingerToDisplayString(const V: TGingerValue): string;
var
  I: Integer;
  Parts: string;
begin
  case V.Kind of
    gvUndefined: Result := '';
    gvNone: Result := 'None';
    gvBool: if V.BoolVal then Result := 'True' else Result := 'False';
    gvInt: Result := IntToStr(V.IntVal);
    gvFloat: Result := FormatGingerFloat(V.FloatVal);
    gvString: Result := V.StrVal;
    gvList:
      begin
        Parts := '';
        for I := 0 to High(V.ListVal) do
        begin
          if I > 0 then Parts := Parts + ', ';
          Parts := Parts + GingerToReprString(V.ListVal[I]);
        end;
        Result := '[' + Parts + ']';
      end;
    gvDict:
      begin
        Parts := '';
        for I := 0 to High(V.DictKeys) do
        begin
          if I > 0 then Parts := Parts + ', ';
          Parts := Parts + '''' + V.DictKeys[I] + ''': ' +
            GingerToReprString(V.DictVals[I]);
        end;
        Result := '{' + Parts + '}';
      end;
    // ADR-0039: ground-truthed -- "<Namespace {'a': 1}>", the dict-style
    // repr of its own attributes inside upstream's own Namespace.__repr__
    // wrapper. Low-value (no realistic template prints a bare namespace),
    // kept for completeness/consistency with gvDict's own display.
    // A namespace is the first Ginger value kind that can hold a
    // reference to itself (`{% set ns.me = ns %}`), since lists/dicts
    // are copy-on-write values with no such cycle -- NamespaceDisplayStack
    // (below) detects re-entry into the same object and prints "{...}"
    // there instead of recursing without bound, matching upstream's own
    // dict-repr re-entry guard exactly (ground-truthed: a real
    // self-referential namespace renders "<Namespace {'me': <Namespace
    // {...}>}>", not a RecursionError).
    gvNamespace:
      begin
        if NamespaceOnDisplayStack(V.NamespaceVal) then
          Result := '<Namespace {...}>'
        else
        begin
          SetLength(NamespaceDisplayStack, Length(NamespaceDisplayStack) + 1);
          NamespaceDisplayStack[High(NamespaceDisplayStack)] := V.NamespaceVal;
          try
            Parts := '';
            for I := 0 to High(V.NamespaceVal.Keys) do
            begin
              if I > 0 then Parts := Parts + ', ';
              Parts := Parts + '''' + V.NamespaceVal.Keys[I] + ''': ' +
                GingerToReprString(V.NamespaceVal.Vals[I]);
            end;
            Result := '<Namespace {' + Parts + '}>';
          finally
            SetLength(NamespaceDisplayStack, Length(NamespaceDisplayStack) - 1);
          end;
        end;
      end;
  else
    Result := '';
  end;
end;

function GingerToReprString(const V: TGingerValue): string;
begin
  if V.Kind = gvString then
    Result := '''' + V.StrVal + ''''
  else
    Result := GingerToDisplayString(V);
end;

function GingerDictGet(const D: TGingerValue; const Key: string; out Found: Boolean): TGingerValue;
var
  I: Integer;
begin
  Found := False;
  Result := GingerUndefined;
  for I := 0 to High(D.DictKeys) do
    if D.DictKeys[I] = Key then
    begin
      Found := True;
      Result := D.DictVals[I];
      Exit;
    end;
end;

function GingerDictSet(const D: TGingerValue; const Key: string; const Value: TGingerValue): TGingerValue;
var
  I: Integer;
begin
  Result := D;
  for I := 0 to High(Result.DictKeys) do
    if Result.DictKeys[I] = Key then
    begin
      Result.DictVals[I] := Value;
      Exit;
    end;
  SetLength(Result.DictKeys, Length(Result.DictKeys) + 1);
  SetLength(Result.DictVals, Length(Result.DictVals) + 1);
  Result.DictKeys[High(Result.DictKeys)] := Key;
  Result.DictVals[High(Result.DictVals)] := Value;
end;

function GingerNumAsFloat(const V: TGingerValue): Double;
begin
  case V.Kind of
    gvInt: Result := V.IntVal;
    gvFloat: Result := V.FloatVal;
    gvBool: if V.BoolVal then Result := 1 else Result := 0;
  else
    Result := 0;
  end;
end;

function GingerNumAsInt(const V: TGingerValue): Int64;
begin
  if V.Kind = gvInt then Result := V.IntVal
  else if V.Kind = gvBool then Result := Ord(V.BoolVal)
  else Result := 0;
end;

function GingerValuesEqual(const A, B: TGingerValue): Boolean;
var
  I: Integer;
  Found: Boolean;
  BV: TGingerValue;
begin
  // Python's "1 == 1.0 == True" numeric cross-equality.
  if (A.Kind in [gvInt, gvFloat, gvBool]) and (B.Kind in [gvInt, gvFloat, gvBool]) then
  begin
    // ADR-0040: exact Int64 when both sides are int/bool -- routing
    // through Double loses precision above 2^53, e.g. ground-truthed
    // "9007199254740993 == 9007199254740992" is False upstream, but
    // both values round to the same Double.
    if (A.Kind in [gvInt, gvBool]) and (B.Kind in [gvInt, gvBool]) then
    begin
      Result := GingerNumAsInt(A) = GingerNumAsInt(B);
      Exit;
    end;
    Result := GingerNumAsFloat(A) = GingerNumAsFloat(B);
    Exit;
  end;
  if A.Kind <> B.Kind then
  begin
    Result := (A.Kind in [gvUndefined, gvNone]) and (B.Kind in [gvUndefined, gvNone]);
    Exit;
  end;
  case A.Kind of
    gvUndefined, gvNone: Result := True;
    gvString: Result := A.StrVal = B.StrVal;
    gvList:
      begin
        Result := Length(A.ListVal) = Length(B.ListVal);
        if Result then
          for I := 0 to High(A.ListVal) do
            if not GingerValuesEqual(A.ListVal[I], B.ListVal[I]) then
            begin
              Result := False;
              Break;
            end;
      end;
    gvDict:
      begin
        Result := Length(A.DictKeys) = Length(B.DictKeys);
        if Result then
          for I := 0 to High(A.DictKeys) do
          begin
            BV := GingerDictGet(B, A.DictKeys[I], Found);
            if not Found or not GingerValuesEqual(A.DictVals[I], BV) then
            begin
              Result := False;
              Break;
            end;
          end;
      end;
    // ADR-0039: identity, not structural equality -- ground-truthed:
    // namespace(a=1) == namespace(a=1) is False (two distinct objects,
    // same content); a namespace compared against itself (or an alias
    // bound to the same object) is True.
    gvNamespace: Result := A.NamespaceVal = B.NamespaceVal;
  else
    Result := False;
  end;
end;

// Python-semantics floor division: rounds toward negative infinity, unlike
// Pascal's `div`/`/` which truncate toward zero. See ADR-0004.
// ADR-0040: NOT `Floor(A / B)` -- Math.Floor's result lands in a 32-bit
// Integer in objfpc mode, silently wrapping for any quotient at or beyond
// 2^31 (e.g. "10000000000 // 3" came back -961633963 instead of
// 3333333333, exactly 2^32 off). Int() stays a Double throughout.
function PyFloorDiv(A, B: Double): Double;
var
  Q: Double;
begin
  Q := A / B;
  Result := Int(Q);
  if Result > Q then Result := Result - 1;
end;

// Python-semantics modulo: result takes the sign of the divisor B, unlike
// Pascal's `mod` which takes the sign of the dividend. See ADR-0004.
function PyMod(A, B: Double): Double;
begin
  Result := A - PyFloorDiv(A, B) * B;
end;

function PyFloorDivInt(A, B: Int64): Int64;
begin
  Result := A div B;
  if ((A mod B) <> 0) and ((A < 0) <> (B < 0)) then Dec(Result);
end;

function PyModInt(A, B: Int64): Int64;
begin
  Result := A - PyFloorDivInt(A, B) * B;
end;

function GingerCompareNumeric(const L, R: TGingerValue; out Cmp: Integer): Boolean;
var
  LF, RF: Double;
  LI, RI: Int64;
begin
  Result := (L.Kind in [gvInt, gvFloat, gvBool]) and (R.Kind in [gvInt, gvFloat, gvBool]);
  if not Result then Exit;
  // ADR-0040: exact Int64 when both sides are int/bool -- same precision
  // concern as GingerValuesEqual above.
  if (L.Kind in [gvInt, gvBool]) and (R.Kind in [gvInt, gvBool]) then
  begin
    LI := GingerNumAsInt(L);
    RI := GingerNumAsInt(R);
    if LI < RI then Cmp := -1
    else if LI > RI then Cmp := 1
    else Cmp := 0;
    Exit;
  end;
  LF := GingerNumAsFloat(L);
  RF := GingerNumAsFloat(R);
  if LF < RF then Cmp := -1
  else if LF > RF then Cmp := 1
  else Cmp := 0;
end;

function GingerCompareOrderOpSymbol(const Op: string): string;
begin
  if Op = 'lt' then Exit('<');
  if Op = 'lte' then Exit('<=');
  if Op = 'gt' then Exit('>');
  if Op = 'gte' then Exit('>=');
  Result := Op;
end;

function GingerCompareOrder(const Op: string; const L, R: TGingerValue): Boolean;
var
  Cmp: Integer;
begin
  if GingerCompareNumeric(L, R, Cmp) then
  begin
    if Op = 'lt' then Exit(Cmp < 0);
    if Op = 'lte' then Exit(Cmp <= 0);
    if Op = 'gt' then Exit(Cmp > 0);
    if Op = 'gte' then Exit(Cmp >= 0);
  end;
  if (L.Kind = gvString) and (R.Kind = gvString) then
  begin
    if Op = 'lt' then Exit(L.StrVal < R.StrVal);
    if Op = 'lte' then Exit(L.StrVal <= R.StrVal);
    if Op = 'gt' then Exit(L.StrVal > R.StrVal);
    if Op = 'gte' then Exit(L.StrVal >= R.StrVal);
  end;
  raise EGingerEvalError.Create('Ginger: "' + GingerCompareOrderOpSymbol(Op) +
    '" not supported between these value kinds');
end;

function GingerValueIn(const L, R: TGingerValue): Boolean;
var
  I: Integer;
  Found: Boolean;
begin
  case R.Kind of
    gvString: Result := (L.Kind = gvString) and ((L.StrVal = '') or (Pos(L.StrVal, R.StrVal) > 0));
    gvList:
      begin
        Result := False;
        for I := 0 to High(R.ListVal) do
          if GingerValuesEqual(L, R.ListVal[I]) then
          begin
            Result := True;
            Break;
          end;
      end;
    gvDict:
      begin
        GingerDictGet(R, GingerToDisplayString(L), Found);
        Result := Found;
      end;
  else
    Result := False;
  end;
end;

end.
