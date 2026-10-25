unit GingerFilters;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerValue;

type
  TGingerFilterFunc = function(const Value: TGingerValue;
    const Args: TGingerValueArray; const KwNames: array of string;
    const KwValues: TGingerValueArray): TGingerValue;
  TGingerTestFunc = function(const Value: TGingerValue;
    const Args: TGingerValueArray): Boolean;

procedure GingerRegisterFilter(const Name: string; Func: TGingerFilterFunc);
function GingerLookupFilter(const Name: string; out Func: TGingerFilterFunc): Boolean;

procedure GingerRegisterTest(const Name: string; Func: TGingerTestFunc);
function GingerLookupTest(const Name: string; out Func: TGingerTestFunc): Boolean;

procedure GingerRegisterBuiltins;

implementation

type
  TFilterEntry = record
    Name: string;
    Func: TGingerFilterFunc;
  end;
  TTestEntry = record
    Name: string;
    Func: TGingerTestFunc;
  end;

var
  Filters: array of TFilterEntry;
  Tests: array of TTestEntry;

procedure GingerRegisterFilter(const Name: string; Func: TGingerFilterFunc);
begin
  SetLength(Filters, Length(Filters) + 1);
  Filters[High(Filters)].Name := Name;
  Filters[High(Filters)].Func := Func;
end;

function GingerLookupFilter(const Name: string; out Func: TGingerFilterFunc): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Filters) do
    if Filters[I].Name = Name then
    begin
      Func := Filters[I].Func;
      Exit(True);
    end;
  Result := False;
end;

procedure GingerRegisterTest(const Name: string; Func: TGingerTestFunc);
begin
  SetLength(Tests, Length(Tests) + 1);
  Tests[High(Tests)].Name := Name;
  Tests[High(Tests)].Func := Func;
end;

function GingerLookupTest(const Name: string; out Func: TGingerTestFunc): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Tests) do
    if Tests[I].Name = Name then
    begin
      Func := Tests[I].Func;
      Exit(True);
    end;
  Result := False;
end;

{ Builtin filters }

function FilterUpper(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := GingerStr(UpperCase(GingerToDisplayString(Value)));
end;

function FilterLower(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := GingerStr(LowerCase(GingerToDisplayString(Value)));
end;

function FilterDefault(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  FallbackIsBoolean: Boolean;
  I: Integer;
begin
  FallbackIsBoolean := False;
  for I := 0 to High(KwNames) do
    if (KwNames[I] = 'boolean') and (I <= High(KwValues)) then
      FallbackIsBoolean := GingerIsTruthy(KwValues[I]);

  if (Value.Kind = gvUndefined) or (FallbackIsBoolean and not GingerIsTruthy(Value)) then
  begin
    if Length(Args) > 0 then
      Result := Args[0]
    else
      Result := GingerStr('');
  end
  else
    Result := Value;
end;

// ADR-0021: marks Value trusted as-is -- {{ output }} under autoescape
// will not HTML-escape it a second time.
function FilterSafe(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := GingerSafeStr(GingerToDisplayString(Value));
end;

// ADR-0021: HTML-escapes Value explicitly, e.g. inside an expression
// where autoescape alone wouldn't reach it. Idempotent on an already-
// Safe string (matching markupsafe's own Markup.escape), so
// {{ x|e|e }} never double-escapes.
function FilterEscape(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  if (Value.Kind = gvString) and Value.Safe then
    Result := Value
  else
    Result := GingerEscapeHtml(GingerToDisplayString(Value));
end;

function FilterLength(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  case Value.Kind of
    gvString: Result := GingerInt(Length(Value.StrVal));
    gvList: Result := GingerInt(Length(Value.ListVal));
    gvDict: Result := GingerInt(Length(Value.DictKeys));
  else
    Result := GingerInt(0);
  end;
end;

function FilterFirst(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  if (Value.Kind = gvList) and (Length(Value.ListVal) > 0) then
    Result := Value.ListVal[0]
  else if (Value.Kind = gvString) and (Value.StrVal <> '') then
    Result := GingerStr(Value.StrVal[1])
  else
    Result := GingerUndefined;
end;

function FilterLast(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  if (Value.Kind = gvList) and (Length(Value.ListVal) > 0) then
    Result := Value.ListVal[High(Value.ListVal)]
  else if (Value.Kind = gvString) and (Value.StrVal <> '') then
    Result := GingerStr(Value.StrVal[Length(Value.StrVal)])
  else
    Result := GingerUndefined;
end;

function FilterJoin(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Sep, S: string;
  I: Integer;
begin
  if Length(Args) > 0 then
    Sep := GingerToDisplayString(Args[0])
  else
    Sep := '';
  S := '';
  if Value.Kind = gvList then
    for I := 0 to High(Value.ListVal) do
    begin
      if I > 0 then S := S + Sep;
      S := S + GingerToDisplayString(Value.ListVal[I]);
    end;
  Result := GingerStr(S);
end;

{ Builtin tests }

function TestDefined(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind <> gvUndefined;
end;

function TestUndefined(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind = gvUndefined;
end;

function TestNone(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind = gvNone;
end;

function TestEven(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := (Value.Kind = gvInt) and (Value.IntVal mod 2 = 0);
end;

function TestOdd(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := (Value.Kind = gvInt) and (Value.IntVal mod 2 <> 0);
end;

var
  BuiltinsRegistered: Boolean = False;

procedure GingerRegisterBuiltins;
begin
  if BuiltinsRegistered then Exit;
  BuiltinsRegistered := True;
  GingerRegisterFilter('upper', @FilterUpper);
  GingerRegisterFilter('lower', @FilterLower);
  GingerRegisterFilter('default', @FilterDefault);
  GingerRegisterFilter('d', @FilterDefault);
  GingerRegisterFilter('length', @FilterLength);
  GingerRegisterFilter('count', @FilterLength);
  GingerRegisterFilter('first', @FilterFirst);
  GingerRegisterFilter('last', @FilterLast);
  GingerRegisterFilter('join', @FilterJoin);
  GingerRegisterFilter('safe', @FilterSafe);
  GingerRegisterFilter('escape', @FilterEscape);
  GingerRegisterFilter('e', @FilterEscape);

  GingerRegisterTest('defined', @TestDefined);
  GingerRegisterTest('undefined', @TestUndefined);
  GingerRegisterTest('none', @TestNone);
  GingerRegisterTest('even', @TestEven);
  GingerRegisterTest('odd', @TestOdd);
end;

end.
