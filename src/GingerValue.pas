unit GingerValue;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TGingerValueKind = (gvUndefined, gvNone, gvBool, gvInt, gvFloat, gvString,
    gvList, gvDict, gvCallable);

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
  end;

  TGingerValueArray = array of TGingerValue;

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
function GingerValuesEqual(const A, B: TGingerValue): Boolean;

implementation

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

function GingerValuesEqual(const A, B: TGingerValue): Boolean;
var
  I: Integer;
  Found: Boolean;
  BV: TGingerValue;
begin
  // Python's "1 == 1.0 == True" numeric cross-equality.
  if (A.Kind in [gvInt, gvFloat, gvBool]) and (B.Kind in [gvInt, gvFloat, gvBool]) then
  begin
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
  else
    Result := False;
  end;
end;

end.
