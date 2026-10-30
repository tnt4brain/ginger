{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerFilters;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, GingerValue, GingerUtf8;

type
  TGingerFilterFunc = function(const Value: TGingerValue;
    const Args: TGingerValueArray; const KwNames: array of string;
    const KwValues: TGingerValueArray): TGingerValue;
  // Opt-in second filter signature (ADR-0022), mirroring upstream's
  // @pass_eval_context decorator: a filter whose result depends on
  // whether autoescape is on (e.g. "join", which must decide whether to
  // HTML-escape at all) registers here instead of as a plain
  // TGingerFilterFunc, rather than widening that public signature and
  // breaking every already-registered user filter. ADR-0027 added
  // Locale to this same signature rather than a third one -- only one
  // built-in filter ("join") used it before upper/lower needed Locale
  // too, so there was no broad "already-registered user filter" base
  // to protect here the way there was for the plain signature above.
  // ADR-0031 widened this signature a second time (after ADR-0027's
  // Locale) to carry TitlecaseWords -- same reasoning as ADR-0027: only
  // FilterTitle actually reads it (FilterCapitalize does NOT -- true
  // titlecase is already |capitalize's unconditional, parity-fix
  // behavior per ADR-0029, not gated by this flag at all), but Ginger
  // is unpublished/pre-1.0, so a breaking signature change outright
  // beats a third filter type.
  TGingerEvalCtxFilterFunc = function(const Value: TGingerValue;
    const Args: TGingerValueArray; const KwNames: array of string;
    const KwValues: TGingerValueArray; Autoescape: Boolean;
    const Locale: string; TitlecaseWords: Boolean): TGingerValue;
  TGingerTestFunc = function(const Value: TGingerValue;
    const Args: TGingerValueArray): Boolean;

  // ADR-0053: entries for TGingerEnvironment.RegisterFilter/
  // RegisterEvalCtxFilter/RegisterTest (GingerLoader.pas) -- moved here
  // from GingerContext.pas (which still owns the Ctx.EnvFilters/
  // EnvEvalCtxFilters/EnvTests fields and the Ctx-aware
  // GingerLookupEnvFilter/EvalCtxFilter/Test lookups built on them) so
  // that TGingerEnvAwareFilterFunc below can reference these array
  // types directly without a unit-dependency cycle: GingerContext
  // depends on GingerFilters, not the other way round.
  TGingerEnvFilterEntry = record
    Name: string;
    Func: TGingerFilterFunc;
  end;
  TGingerEnvFilterArray = array of TGingerEnvFilterEntry;
  TGingerEnvEvalCtxFilterEntry = record
    Name: string;
    Func: TGingerEvalCtxFilterFunc;
  end;
  TGingerEnvEvalCtxFilterArray = array of TGingerEnvEvalCtxFilterEntry;
  TGingerEnvTestEntry = record
    Name: string;
    Func: TGingerTestFunc;
  end;
  TGingerEnvTestArray = array of TGingerEnvTestEntry;

  // ADR-0053: a third filter kind, for the handful of built-ins that
  // look another filter/test up BY NAME at call time -- map's
  // filter-name mode (GingerDispatchFilterByName) and select/reject/
  // selectattr/rejectattr's test-name argument. These are the only
  // filters that need to see Ctx's own Environment-registered
  // filters/tests (the three array types above) to do that lookup
  // correctly, so they get a dedicated function type carrying those
  // arrays, rather than widening TGingerFilterFunc/TGingerEvalCtxFilterFunc
  // itself -- which would touch every already-registered plain/eval-ctx
  // filter (built-in or user) for a capability only these five use.
  TGingerEnvAwareFilterFunc = function(const Value: TGingerValue;
    const Args: TGingerValueArray; const KwNames: array of string;
    const KwValues: TGingerValueArray; Autoescape: Boolean;
    const Locale: string; TitlecaseWords: Boolean;
    const EnvFilters: TGingerEnvFilterArray;
    const EnvEvalCtxFilters: TGingerEnvEvalCtxFilterArray;
    const EnvTests: TGingerEnvTestArray): TGingerValue;

procedure GingerRegisterFilter(const Name: string; Func: TGingerFilterFunc);
function GingerLookupFilter(const Name: string; out Func: TGingerFilterFunc): Boolean;

procedure GingerRegisterEvalCtxFilter(const Name: string; Func: TGingerEvalCtxFilterFunc);
function GingerLookupEvalCtxFilter(const Name: string; out Func: TGingerEvalCtxFilterFunc): Boolean;

procedure GingerRegisterEnvAwareFilter(const Name: string; Func: TGingerEnvAwareFilterFunc);
function GingerLookupEnvAwareFilter(const Name: string; out Func: TGingerEnvAwareFilterFunc): Boolean;

procedure GingerRegisterTest(const Name: string; Func: TGingerTestFunc);
function GingerLookupTest(const Name: string; out Func: TGingerTestFunc): Boolean;

procedure GingerRegisterBuiltins;

implementation

type
  TFilterEntry = record
    Name: string;
    Func: TGingerFilterFunc;
  end;
  TEvalCtxFilterEntry = record
    Name: string;
    Func: TGingerEvalCtxFilterFunc;
  end;
  TTestEntry = record
    Name: string;
    Func: TGingerTestFunc;
  end;
  TEnvAwareFilterEntry = record
    Name: string;
    Func: TGingerEnvAwareFilterFunc;
  end;

var
  Filters: array of TFilterEntry;
  EvalCtxFilters: array of TEvalCtxFilterEntry;
  Tests: array of TTestEntry;
  EnvAwareFilters: array of TEnvAwareFilterEntry;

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

procedure GingerRegisterEvalCtxFilter(const Name: string; Func: TGingerEvalCtxFilterFunc);
begin
  SetLength(EvalCtxFilters, Length(EvalCtxFilters) + 1);
  EvalCtxFilters[High(EvalCtxFilters)].Name := Name;
  EvalCtxFilters[High(EvalCtxFilters)].Func := Func;
end;

function GingerLookupEvalCtxFilter(const Name: string; out Func: TGingerEvalCtxFilterFunc): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(EvalCtxFilters) do
    if EvalCtxFilters[I].Name = Name then
    begin
      Func := EvalCtxFilters[I].Func;
      Exit(True);
    end;
  Result := False;
end;

procedure GingerRegisterEnvAwareFilter(const Name: string; Func: TGingerEnvAwareFilterFunc);
begin
  SetLength(EnvAwareFilters, Length(EnvAwareFilters) + 1);
  EnvAwareFilters[High(EnvAwareFilters)].Name := Name;
  EnvAwareFilters[High(EnvAwareFilters)].Func := Func;
end;

function GingerLookupEnvAwareFilter(const Name: string; out Func: TGingerEnvAwareFilterFunc): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(EnvAwareFilters) do
    if EnvAwareFilters[I].Name = Name then
    begin
      Func := EnvAwareFilters[I].Func;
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

// ADR-0042: shared positional+keyword argument binder for filters that
// take more than the implicit Value -- maps Args/KwNames/KwValues onto
// ParamNames (in declared order), falling back to Defaults, and raises
// the same way Python's own argument binding does: too many positional
// arguments, an unknown keyword name, or a name given both positionally
// and by keyword. Every group-A filter below goes through this instead
// of hand-rolling its own KwNames scan (which is how FilterDefault's
// "boolean" bug -- only ever read by keyword, never Args[1] -- happened
// in the first place).
function GingerBindFilterArgs(const FilterName: string;
  const Args: TGingerValueArray; const KwNames: array of string;
  const KwValues: TGingerValueArray; const ParamNames: array of string;
  const Defaults: TGingerValueArray): TGingerValueArray;
var
  I, J, Idx: Integer;
  Filled: array of Boolean;
begin
  if Length(Args) > Length(ParamNames) then
    raise EGingerEvalError.CreateFmt(
      'Ginger: "%s" takes at most %d argument(s)', [FilterName, Length(ParamNames)]);
  SetLength(Result, Length(ParamNames));
  SetLength(Filled, Length(ParamNames));
  for I := 0 to High(ParamNames) do
    Result[I] := Defaults[I];
  for I := 0 to High(Args) do
  begin
    Result[I] := Args[I];
    Filled[I] := True;
  end;
  for I := 0 to High(KwNames) do
  begin
    Idx := -1;
    for J := 0 to High(ParamNames) do
      if ParamNames[J] = KwNames[I] then
      begin
        Idx := J;
        Break;
      end;
    if Idx < 0 then
      raise EGingerEvalError.CreateFmt(
        'Ginger: "%s" got an unexpected keyword argument "%s"', [FilterName, KwNames[I]]);
    if Filled[Idx] then
      raise EGingerEvalError.CreateFmt(
        'Ginger: "%s" got multiple values for argument "%s"', [FilterName, KwNames[I]]);
    if I <= High(KwValues) then
    begin
      Result[Idx] := KwValues[I];
      Filled[Idx] := True;
    end;
  end;
end;

// Python filters that check "is not None" (fill_with, attribute, ...) treat
// an explicitly-passed literal `none` the same as the argument being absent
// altogether. GingerBindFilterArgs's own "not given" sentinel is gvUndefined,
// so callers that mirror an "is not None" check must also accept gvNone here.
function GingerArgAbsent(const V: TGingerValue): Boolean;
begin
  Result := V.Kind in [gvUndefined, gvNone];
end;

// Python-style int(s, base) for the subset do_int actually needs: optional
// surrounding whitespace, a single leading sign, an explicit base-marking
// prefix (0x/0o/0b) only when it matches the requested base (or when
// Base=0, which also picks the base from the prefix, defaulting to 10
// with none) and digits for any base 2..36. Underscores between digits
// are accepted the way Python 3's int() accepts them. Does NOT attempt
// Python's "no prefix but base=0 and leading 0" octal-literal edge case
// (Python itself rejects bare "010" with base 0) -- out of scope for
// do_int, which never calls int(s, 0) with a literal leading zero like that.
function TryPythonIntParse(S: string; Base: Integer; out V: Int64): Boolean;
var
  Neg, HasDigits: Boolean;
  I, Digit: Integer;
  C: Char;
begin
  Result := False;
  S := Trim(S);
  if S = '' then Exit;
  I := 1;
  Neg := False;
  if (S[1] = '+') or (S[1] = '-') then
  begin
    Neg := S[1] = '-';
    Inc(I);
  end;
  if Base = 0 then
  begin
    if (I + 1 <= Length(S)) and (S[I] = '0') and (UpCase(S[I + 1]) = 'X') then
    begin Base := 16; Inc(I, 2); end
    else if (I + 1 <= Length(S)) and (S[I] = '0') and (UpCase(S[I + 1]) = 'O') then
    begin Base := 8; Inc(I, 2); end
    else if (I + 1 <= Length(S)) and (S[I] = '0') and (UpCase(S[I + 1]) = 'B') then
    begin Base := 2; Inc(I, 2); end
    else
      Base := 10;
  end
  else if (Base = 16) and (I + 1 <= Length(S)) and (S[I] = '0') and (UpCase(S[I + 1]) = 'X') then
    Inc(I, 2)
  else if (Base = 8) and (I + 1 <= Length(S)) and (S[I] = '0') and (UpCase(S[I + 1]) = 'O') then
    Inc(I, 2)
  else if (Base = 2) and (I + 1 <= Length(S)) and (S[I] = '0') and (UpCase(S[I + 1]) = 'B') then
    Inc(I, 2);

  V := 0;
  HasDigits := False;
  while I <= Length(S) do
  begin
    C := S[I];
    if (C = '_') and HasDigits then
    begin
      Inc(I);
      Continue;
    end;
    if C in ['0'..'9'] then Digit := Ord(C) - Ord('0')
    else if C in ['a'..'z'] then Digit := Ord(C) - Ord('a') + 10
    else if C in ['A'..'Z'] then Digit := Ord(C) - Ord('A') + 10
    else Exit(False);
    if Digit >= Base then Exit(False);
    // Overflow guard: Python ints are arbitrary precision, this codebase's
    // are not (Int64) -- raise explicitly rather than silently wrapping.
    if V > (High(Int64) - Digit) div Base then
      raise EGingerEvalError.Create('Ginger: "int" literal exceeds the supported 64-bit integer range');
    V := V * Base + Digit;
    HasDigits := True;
    Inc(I);
  end;
  if not HasDigits then Exit(False);
  if Neg then V := -V;
  Result := True;
end;

function TryPythonFloatParse(const S: string; out V: Double): Boolean;
var
  FS: TFormatSettings;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  FS.ThousandSeparator := #0;
  Result := TryStrToFloat(Trim(S), V, FS);
end;

// Codepoint-aware (ADR-0025 convention): Chars is split into whole
// characters via Utf8SplitChars and stripping compares whole characters,
// not bytes -- byte-wise Pos() would falsely match a continuation byte
// that happens to equal a byte inside a different multi-byte Chars
// character, corrupting the UTF-8 (ground-truthed: "hiЫ"|trim("«") must
// stay "hiЫ" unchanged -- "Ы" and "«" are unrelated codepoints that
// happen to share a trailing byte).
function TrimCharsBoth(const S, Chars: string): string;
var
  SChars, CharsChars: TGingerCharArray;
  StartI, EndI, I: Integer;
  Found: Boolean;
begin
  SChars := Utf8SplitChars(S);
  CharsChars := Utf8SplitChars(Chars);
  StartI := 0;
  EndI := High(SChars);
  repeat
    Found := False;
    if StartI > EndI then Break;
    for I := 0 to High(CharsChars) do
      if SChars[StartI] = CharsChars[I] then
      begin
        Found := True;
        Break;
      end;
    if Found then Inc(StartI);
  until not Found;
  repeat
    Found := False;
    if EndI < StartI then Break;
    for I := 0 to High(CharsChars) do
      if SChars[EndI] = CharsChars[I] then
      begin
        Found := True;
        Break;
      end;
    if Found then Dec(EndI);
  until not Found;
  Result := '';
  for I := StartI to EndI do Result := Result + SChars[I];
end;

// Splits on bare "\n" only, like the rest of this codebase's known,
// documented deviation from upstream's Unicode-aware str.splitlines()
// (no \r handling) -- then drops a single trailing empty element the
// way splitlines() drops the "line" that would follow a final newline,
// without dropping genuine empty lines in the middle of the text.
function SplitLinesOnLF(const S: string): TGingerCharArray;
var
  Parts: TGingerCharArray;
  StartI, I, Cnt: Integer;
begin
  Cnt := 0;
  SetLength(Parts, 0);
  StartI := 1;
  for I := 1 to Length(S) do
    if S[I] = #10 then
    begin
      SetLength(Parts, Cnt + 1);
      Parts[Cnt] := Copy(S, StartI, I - StartI);
      Inc(Cnt);
      StartI := I + 1;
    end;
  SetLength(Parts, Cnt + 1);
  Parts[Cnt] := Copy(S, StartI, Length(S) - StartI + 1);
  if (Length(Parts) > 0) and (Parts[High(Parts)] = '') then
    SetLength(Parts, Length(Parts) - 1);
  Result := Parts;
end;

// do_wordcount's upstream regex is "\w+" under Python's Unicode-aware re
// (any Unicode letter/digit/underscore counts as a word character). This
// codebase has no general Unicode category table (GingerUtf8's helpers
// classify for case folding, not general word-ness), so a non-ASCII
// character counts as a word character UNLESS it's in this small,
// explicit deny-list of common punctuation/dash/quote/space codepoints
// that are NOT \w upstream -- ground-truthed against a real Jinja render
// ("Привет — мир"|wordcount == 2, not 3: the earlier "any non-ASCII byte
// is a word character" approximation wrongly joined the em-dash onto a
// word). Still not a full Unicode category table -- an uncommon
// punctuation mark outside this list is a documented, accepted deviation.
function IsWordByte(B: Byte): Boolean; inline;
begin
  Result := ((B >= Ord('0')) and (B <= Ord('9'))) or
            ((B >= Ord('A')) and (B <= Ord('Z'))) or
            ((B >= Ord('a')) and (B <= Ord('z'))) or
            (B = Ord('_'));
end;

function IsWordChar(const Ch: string): Boolean;
var
  WS: UnicodeString;
  Cp: Cardinal;
begin
  if Length(Ch) = 1 then Exit(IsWordByte(Ord(Ch[1])));
  WS := Utf8ToUnicodeString(Ch);
  if WS = '' then Exit(True);
  Cp := Ord(WS[1]);
  case Cp of
    $00A0, $00AB, $00BB, $2010..$2015, $2018..$201F, $2022, $2026: Exit(False);
  else
    Exit(True);
  end;
end;

// Count-bounded string replace: Count < 0 replaces every occurrence
// (matching Python's str.replace(old, new, -1)); Count >= 0 replaces at
// most that many, left to right. OldS = '' is left as a no-op rather than
// reproducing Python's char-interleaving insert behavior for an empty
// search string -- not exercised by do_replace's own ground-truthed cases.
function ReplaceCount(const S, OldS, NewS: string; Count: Integer): string;
var
  P: Integer;
  Remaining: string;
begin
  if OldS = '' then Exit(S);
  if Count < 0 then Exit(StringReplace(S, OldS, NewS, [rfReplaceAll]));
  Result := '';
  Remaining := S;
  while Count > 0 do
  begin
    P := Pos(OldS, Remaining);
    if P = 0 then Break;
    Result := Result + Copy(Remaining, 1, P - 1) + NewS;
    Delete(Remaining, 1, P - 1 + Length(OldS));
    Dec(Count);
  end;
  Result := Result + Remaining;
end;

// ADR-0043: shared ordering for min/max/unique/sort/dictsort-by-value --
// numeric cross-type comparison reuses GingerCompareNumeric (ADR-0040),
// string comparison is case-insensitive by default (lowercased via
// Utf8LowerCase, matching upstream's `ignore_case` postprocessor) unless
// CaseSensitive. Raises on any other pairing (matches Python's own
// TypeError on e.g. "1 < 'x'" inside sorted()/min()/max()).
function GingerCompareForSort(const L, R: TGingerValue; CaseSensitive: Boolean): Integer;
var
  Cmp: Integer;
  LS, RS: string;
begin
  if GingerCompareNumeric(L, R, Cmp) then Exit(Cmp);
  if (L.Kind = gvString) and (R.Kind = gvString) then
  begin
    if CaseSensitive then
    begin
      LS := L.StrVal;
      RS := R.StrVal;
    end
    else
    begin
      LS := Utf8LowerCase(L.StrVal);
      RS := Utf8LowerCase(R.StrVal);
    end;
    if LS < RS then Exit(-1);
    if LS > RS then Exit(1);
    Exit(0);
  end;
  raise EGingerEvalError.Create('Ginger: values of these kinds cannot be compared for sorting');
end;

function GingerCompareForSortMulti(const LKeys, RKeys: TGingerValueArray;
  CaseSensitive: Boolean): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(LKeys) do
  begin
    Result := GingerCompareForSort(LKeys[I], RKeys[I], CaseSensitive);
    if Result <> 0 then Exit;
  end;
end;

function IsAllDigits(const S: string): Boolean;
var
  I: Integer;
begin
  Result := S <> '';
  for I := 1 to Length(S) do
    if not (S[I] in ['0'..'9']) then Exit(False);
end;

// Ground-truthed: upstream splits an attribute path on "." (integer parts
// looked up as integers, everything else as a string key/attr name) --
// GingerSplitAttrPath mirrors _prepare_attribute_parts's splitting, minus
// the int/string typing (GingerAttrPathLookup below decides that per-Kind
// instead, since Ginger's dict keys are always strings -- ADR-0025).
function GingerSplitOnChar(const S: string; Sep: Char): TGingerCharArray;
var
  Parts: array of string;
  N: Integer;
  Start, I: Integer;
begin
  SetLength(Parts, 0);
  N := 0;
  Start := 1;
  for I := 1 to Length(S) + 1 do
    if (I > Length(S)) or (S[I] = Sep) then
    begin
      SetLength(Parts, N + 1);
      Parts[N] := Copy(S, Start, I - Start);
      Inc(N);
      Start := I + 1;
    end;
  Result := Parts;
end;

function GingerSplitAttrPath(const AttrPath: string): TGingerCharArray;
begin
  Result := GingerSplitOnChar(AttrPath, '.');
end;

// One path segment of make_attrgetter/environment.getitem's "prefer item"
// lookup: a purely-numeric segment indexes a list/string by position;
// otherwise it's a dict key or namespace attribute. Ginger has no general
// object type, so (unlike upstream's getitem-falls-back-to-getattr) there
// is nothing further to fall back to for a Kind that doesn't match --
// Undefined, same as every other out-of-range/wrong-kind access here.
function GingerAttrPathLookup(const Obj: TGingerValue; const Part: string): TGingerValue;
var
  IdxI: Integer;
  OK: Boolean;
begin
  case Obj.Kind of
    gvList:
      if IsAllDigits(Part) then
      begin
        IdxI := StrToInt(Part);
        if (IdxI >= 0) and (IdxI <= High(Obj.ListVal)) then Exit(Obj.ListVal[IdxI]);
      end;
    gvString:
      if IsAllDigits(Part) then
      begin
        IdxI := StrToInt(Part);
        if (IdxI >= 0) and (IdxI < Utf8Length(Obj.StrVal)) then
        begin
          if Obj.Safe then Exit(GingerSafeStr(Utf8CharAt(Obj.StrVal, IdxI + 1)))
          else Exit(GingerStr(Utf8CharAt(Obj.StrVal, IdxI + 1)));
        end;
      end;
    gvDict:
      begin
        Result := GingerDictGet(Obj, Part, OK);
        if OK then Exit(Result);
      end;
    gvNamespace:
      begin
        Result := Obj.NamespaceVal.Get(Part, OK);
        if OK then Exit(Result);
      end;
  end;
  Result := GingerUndefined;
end;

// make_attrgetter: walks a dotted path ("address.city") one segment at a
// time via the "prefer item" lookup above; the "default" substitution (if
// given and non-None) only applies once, to the FINAL result, matching
// upstream's attrgetter closure which checks only after the whole path has
// resolved, not per-segment.
function GingerApplyAttrPath(const Obj: TGingerValue; const AttrPath: string;
  HasDefault: Boolean; const Default: TGingerValue): TGingerValue;
var
  Parts: TGingerCharArray;
  I: Integer;
  Cur: TGingerValue;
begin
  Parts := GingerSplitAttrPath(AttrPath);
  Cur := Obj;
  for I := 0 to High(Parts) do
    Cur := GingerAttrPathLookup(Cur, Parts[I]);
  if HasDefault and (Cur.Kind = gvUndefined) then Cur := Default;
  Result := Cur;
end;

// The "attr" filter's single-level, attribute-only lookup ("foo|attr('bar')"
// works like "foo.bar" but -- ground-truthed -- never falls back to a list/
// string's numeric-index item lookup the way GingerAttrPathLookup above
// does for make_attrgetter's dotted paths). Matches upstream's
// environment.getattr, which only ever reaches Ginger's dict/namespace
// kinds since Ginger's other kinds have no real attributes at all.
function GingerAttrOnlyLookup(const Obj: TGingerValue; const Name: string): TGingerValue;
var
  OK: Boolean;
begin
  case Obj.Kind of
    gvDict:
      begin
        Result := GingerDictGet(Obj, Name, OK);
        if OK then Exit(Result);
      end;
    gvNamespace:
      begin
        Result := Obj.NamespaceVal.Get(Name, OK);
        if OK then Exit(Result);
      end;
  end;
  Result := GingerUndefined;
end;

{ Builtin filters }

// ADR-0022: keeps Safe unconditionally, autoescape or not -- matches
// real Jinja, where `soft_str(s).upper()` on a Markup value returns
// another Markup via Markup.upper(), regardless of context.
// ADR-0026: case mapping is codepoint-based (GingerUtf8.Utf8UpperCase),
// not FPC's byte-wise UpperCase, so it handles non-ASCII letters (e.g.
// Cyrillic) correctly. Known deviation from upstream, see ADR-0026:
// Unicode's length-changing SpecialCasing rules ("ß" -> "SS") aren't
// applied -- only simple 1:1 codepoint case mapping.
// ADR-0027: registered as an eval-ctx filter (not a plain one) purely
// to reach Ctx.Locale -- Autoescape is accepted but unused, same as
// FilterJoin ignoring Locale below.
function FilterUpper(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean): TGingerValue;
begin
  if (Value.Kind = gvString) and Value.Safe then
    Result := GingerSafeStr(Utf8UpperCase(Value.StrVal, Locale))
  else
    Result := GingerStr(Utf8UpperCase(GingerToDisplayString(Value), Locale));
end;

function FilterLower(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean): TGingerValue;
begin
  if (Value.Kind = gvString) and Value.Safe then
    Result := GingerSafeStr(Utf8LowerCase(Value.StrVal, Locale))
  else
    Result := GingerStr(Utf8LowerCase(GingerToDisplayString(Value), Locale));
end;

// ADR-0029: mirrors upstream's str.capitalize() exactly, including
// Markup.capitalize() wrapping its result back in Markup -- Safe is
// preserved, ground-truthed against a real Jinja render under
// autoescape (unlike FilterTitle below, which drops it). Locale is a
// Ginger-only extension beyond upstream, same reasoning as
// FilterUpper/FilterLower above.
function FilterCapitalize(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean): TGingerValue;
begin
  if (Value.Kind = gvString) and Value.Safe then
    Result := GingerSafeStr(Utf8Capitalize(Value.StrVal, Locale))
  else
    Result := GingerStr(Utf8Capitalize(GingerToDisplayString(Value), Locale));
end;

// ADR-0029: mirrors upstream's do_title exactly, including dropping
// Safe unconditionally -- upstream's own word-splitting regex returns
// plain str pieces even for Markup input, so Safe never survives the
// round trip regardless of the input, ground-truthed against a real
// Jinja render under autoescape.
// ADR-0031: TitlecaseWords is the one deliberate, opt-in divergence
// from that upstream parity -- see Utf8Title's own doc comment.
function FilterTitle(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean): TGingerValue;
begin
  Result := GingerStr(Utf8Title(GingerToDisplayString(Value), Locale, TitlecaseWords));
end;

// ADR-0042: now goes through GingerBindFilterArgs, so "boolean" can be
// given positionally (Args[1], e.g. "{{ false|default('no', true) }}")
// as well as by keyword -- the original version only ever read it from
// KwNames, ground-truthed as wrong against a real Jinja render.
function FilterDefault(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
begin
  Bound := GingerBindFilterArgs('default', Args, KwNames, KwValues,
    ['default_value', 'boolean'], [GingerStr(''), GingerBool(False)]);
  if (Value.Kind = gvUndefined) or (GingerIsTruthy(Bound[1]) and not GingerIsTruthy(Value)) then
    Result := Bound[0]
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
    gvString: Result := GingerInt(Utf8Length(Value.StrVal));
    gvList: Result := GingerInt(Length(Value.ListVal));
    gvDict: Result := GingerInt(Length(Value.DictKeys));
  else
    Result := GingerInt(0);
  end;
end;

// Upstream's sync_do_first is "next(iter(seq))" (filters.py) -- for a
// string, Python's str.__iter__ (inherited unchanged by Markup, which
// overrides __getitem__ but not __iter__/__reversed__ -- markupsafe.py)
// always yields plain str characters, never Markup, regardless of
// whether the input was Safe. Confirmed against a real Jinja render
// (Environment(autoescape=True), '{{ ("<b>"|safe)|first }}' -> '&lt;',
// escaped -- Safe genuinely dropped). Do NOT "fix" this to match
// FilterLast below -- the asymmetry is upstream's, not a Ginger bug.
// ADR-0025 closed-out gap: on a dict, both filters iterate by key
// (insertion order, same as {% for k in d %} -- GingerRender.pas's
// gvDict branch of TGingerTplFor confirms this) -- ground-truthed
// against a real Jinja render, dict keys are always plain strings in
// Ginger's model so there's no Safe to propagate either way.
function FilterFirst(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  if (Value.Kind = gvList) and (Length(Value.ListVal) > 0) then
    Result := Value.ListVal[0]
  else if (Value.Kind = gvString) and (Value.StrVal <> '') then
    Result := GingerStr(Utf8CharAt(Value.StrVal, 1))
  else if (Value.Kind = gvDict) and (Length(Value.DictKeys) > 0) then
    Result := GingerStr(Value.DictKeys[0])
  else
    Result := GingerUndefined;
end;

// Upstream's do_last is "next(iter(reversed(seq)))" -- str has no
// __reversed__, so reversed() falls back to the generic sequence
// protocol (__len__ + __getitem__), and Markup *does* override
// __getitem__ to return self.__class__(...) (markupsafe.py:252-253),
// so reversed() on a Markup string yields Markup-wrapped characters.
// Confirmed against a real Jinja render: '{{ ("<b>"|safe)|last }}'
// under autoescape renders '>' unescaped (Safe kept), while plain
// '{{ "<b>"|last }}' renders '&gt;' (not Safe) -- first and last
// genuinely behave differently on a string in upstream itself.
function FilterLast(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  if (Value.Kind = gvList) and (Length(Value.ListVal) > 0) then
    Result := Value.ListVal[High(Value.ListVal)]
  else if (Value.Kind = gvString) and (Value.StrVal <> '') then
  begin
    if Value.Safe then
      Result := GingerSafeStr(Utf8CharAt(Value.StrVal, Utf8Length(Value.StrVal)))
    else
      Result := GingerStr(Utf8CharAt(Value.StrVal, Utf8Length(Value.StrVal)));
  end
  else if (Value.Kind = gvDict) and (Length(Value.DictKeys) > 0) then
    Result := GingerStr(Value.DictKeys[High(Value.DictKeys)])
  else
    Result := GingerUndefined;
end;

// ADR-0022: registered as an eval-ctx filter (needs Autoescape) rather
// than a plain one, matching upstream's sync_do_join:
//   - autoescape off: plain join, never Safe (unchanged from before
//     this ADR).
//   - autoescape on, nothing Safe (not the separator, no item): still
//     a plain join, not Safe -- {{ output }} escapes it anyway.
//   - autoescape on, separator or any item Safe: every non-Safe part
//     (separator included) gets HTML-escaped, the rest join as-is,
//     result is Safe. Mirrors markupsafe's own Markup.join(), which
//     maps Markup.escape (idempotent on an already-Safe part) over
//     every item once the join is known to involve Markup at all.
function FilterJoin(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean): TGingerValue;
var
  Sep, S: string;
  SepSafe, AnySafe: Boolean;
  Parts: array of string;
  PartSafe: array of Boolean;
  I: Integer;
begin
  if (Length(Args) > 0) and (Args[0].Kind = gvString) then
  begin
    Sep := Args[0].StrVal;
    SepSafe := Args[0].Safe;
  end
  else if Length(Args) > 0 then
  begin
    Sep := GingerToDisplayString(Args[0]);
    SepSafe := False;
  end
  else
  begin
    Sep := '';
    SepSafe := False;
  end;

  if Value.Kind <> gvList then
    Exit(GingerStr(''));

  SetLength(Parts, Length(Value.ListVal));
  SetLength(PartSafe, Length(Value.ListVal));
  AnySafe := Autoescape and SepSafe;
  for I := 0 to High(Value.ListVal) do
  begin
    if Value.ListVal[I].Kind = gvString then
    begin
      Parts[I] := Value.ListVal[I].StrVal;
      PartSafe[I] := Value.ListVal[I].Safe;
    end
    else
    begin
      Parts[I] := GingerToDisplayString(Value.ListVal[I]);
      PartSafe[I] := False;
    end;
    if Autoescape and PartSafe[I] then AnySafe := True;
  end;

  if not AnySafe then
  begin
    S := '';
    for I := 0 to High(Parts) do
    begin
      if I > 0 then S := S + Sep;
      S := S + Parts[I];
    end;
    Exit(GingerStr(S));
  end;

  if not SepSafe then Sep := GingerEscapeHtml(Sep).StrVal;
  S := '';
  for I := 0 to High(Parts) do
  begin
    if I > 0 then S := S + Sep;
    if PartSafe[I] then
      S := S + Parts[I]
    else
      S := S + GingerEscapeHtml(Parts[I]).StrVal;
  end;
  Result := GingerSafeStr(S);
end;

function FilterAbs(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  case Value.Kind of
    gvInt: Result := GingerInt(Abs(Value.IntVal));
    gvFloat: Result := GingerFloat(Abs(Value.FloatVal));
    gvBool: Result := GingerInt(Ord(Value.BoolVal));
  else
    raise EGingerEvalError.Create('Ginger: "abs" requires a number');
  end;
end;

// Mirrors do_int: for a string, parse with the given base (default 10 --
// the base does NOT auto-detect a 0x/0o/0b prefix unless it matches, or
// Base=0 is passed explicitly); on failure fall through to float-parse
// then Trunc ("42.23"|int -> 42, the "quirk" upstream's own docstring
// names); any other failure, or an unsupported Value kind, returns the
// (possibly positional-or-keyword, via the binder) default. Ground-
// truthed: Undefined raises (matches real Jinja -- int(Undefined())
// invokes Undefined's overridden __int__, which always raises), unlike
// most other group-A filters where Undefined quietly renders empty.
// Values outside Int64's range (Python ints are arbitrary precision;
// this codebase's are not) raise explicitly rather than silently
// wrapping or truncating garbage -- a documented, accepted deviation.
function FilterInt(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  BaseV: Integer;
  IV: Int64;
  FV: Double;
begin
  if Value.Kind = gvUndefined then
    raise EGingerEvalError.Create('Ginger: "int" requires a defined value');
  Bound := GingerBindFilterArgs('int', Args, KwNames, KwValues,
    ['default', 'base'], [GingerInt(0), GingerInt(10)]);
  BaseV := GingerNumAsInt(Bound[1]);

  if Value.Kind = gvString then
  begin
    if TryPythonIntParse(Value.StrVal, BaseV, IV) then Exit(GingerInt(IV));
    if TryPythonFloatParse(Value.StrVal, FV) then
    begin
      if (FV > 9.2e18) or (FV < -9.2e18) then
        raise EGingerEvalError.Create('Ginger: "int" literal exceeds the supported 64-bit integer range');
      Exit(GingerInt(Trunc(FV)));
    end;
    Exit(Bound[0]);
  end;
  case Value.Kind of
    gvInt: Exit(Value);
    gvBool: Exit(GingerInt(Ord(Value.BoolVal)));
    gvFloat: Exit(GingerInt(Trunc(Value.FloatVal)));
  else
    Exit(Bound[0]);
  end;
end;

function FilterFloat(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  FV: Double;
begin
  if Value.Kind = gvUndefined then
    raise EGingerEvalError.Create('Ginger: "float" requires a defined value');
  Bound := GingerBindFilterArgs('float', Args, KwNames, KwValues,
    ['default'], [GingerFloat(0.0)]);
  case Value.Kind of
    gvInt: Exit(GingerFloat(Value.IntVal));
    gvBool: Exit(GingerFloat(Ord(Value.BoolVal)));
    gvFloat: Exit(Value);
    gvString:
      if TryPythonFloatParse(Value.StrVal, FV) then Exit(GingerFloat(FV)) else Exit(Bound[0]);
  else
    Exit(Bound[0]);
  end;
end;

function FilterString(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  if Value.Kind = gvString then
    Result := Value
  else
    Result := GingerStr(GingerToDisplayString(Value));
end;

// Ground-truthed: a Safe subject stays Safe through |trim (Markup.strip()
// returns Markup), same as |upper/|lower/|reverse above.
function FilterTrim(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  S, Trimmed: string;
  Safe: Boolean;
begin
  Bound := GingerBindFilterArgs('trim', Args, KwNames, KwValues,
    ['chars'], [GingerUndefined]);
  S := GingerToDisplayString(Value);
  Safe := (Value.Kind = gvString) and Value.Safe;
  if Bound[0].Kind = gvUndefined then
    Trimmed := SysUtils.Trim(S)
  else
    Trimmed := TrimCharsBoth(S, GingerToDisplayString(Bound[0]));
  if Safe then Result := GingerSafeStr(Trimmed) else Result := GingerStr(Trimmed);
end;

// Exact port of CPython's str.center() padding formula (left gets the
// smaller half on an odd margin, biased by width's own parity) -- ground-
// truthed against a real Jinja render. Codepoint-aware via Utf8Length so
// e.g. Cyrillic text centers correctly; padding itself is plain ASCII
// spaces, same as upstream's center().
function FilterCenter(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  S: string;
  Width, SLen, Marg, Left, Right: Integer;
  Safe: Boolean;
begin
  Bound := GingerBindFilterArgs('center', Args, KwNames, KwValues,
    ['width'], [GingerInt(80)]);
  Width := GingerNumAsInt(Bound[0]);
  S := GingerToDisplayString(Value);
  Safe := (Value.Kind = gvString) and Value.Safe;
  SLen := Utf8Length(S);
  if SLen >= Width then
  begin
    if Safe then Exit(GingerSafeStr(S)) else Exit(GingerStr(S));
  end;
  Marg := Width - SLen;
  Left := (Marg div 2) + (Marg and Width and 1);
  Right := Marg - Left;
  S := StringOfChar(' ', Left) + S + StringOfChar(' ', Right);
  if Safe then Result := GingerSafeStr(S) else Result := GingerStr(S);
end;

// Mirrors do_indent: a trailing "\n" is appended first (upstream's own
// "quirk...for splitlines"), lines are indented except the first (unless
// First) and blank ones (unless Blank), then joined back on "\n". Uses
// SplitLinesOnLF's documented \n-only deviation, same as the rest of this
// codebase.
function FilterIndent(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  Indention, S, Rv: string;
  First, Blank: Boolean;
  Lines: TGingerCharArray;
  I: Integer;
begin
  Bound := GingerBindFilterArgs('indent', Args, KwNames, KwValues,
    ['width', 'first', 'blank'], [GingerInt(4), GingerBool(False), GingerBool(False)]);
  if Bound[0].Kind = gvString then
    Indention := Bound[0].StrVal
  else
    Indention := StringOfChar(' ', GingerNumAsInt(Bound[0]));
  First := GingerIsTruthy(Bound[1]);
  Blank := GingerIsTruthy(Bound[2]);

  S := GingerToDisplayString(Value) + #10;
  Lines := SplitLinesOnLF(S);

  if Length(Lines) = 0 then
    Rv := ''
  else if Blank then
  begin
    Rv := Lines[0];
    for I := 1 to High(Lines) do
      Rv := Rv + #10 + Indention + Lines[I];
  end
  else
  begin
    Rv := Lines[0];
    for I := 1 to High(Lines) do
    begin
      Rv := Rv + #10;
      if Lines[I] <> '' then
        Rv := Rv + Indention + Lines[I]
      else
        Rv := Rv + Lines[I];
    end;
  end;

  if First then Rv := Indention + Rv;
  if (Value.Kind = gvString) and Value.Safe then
    Result := GingerSafeStr(Rv)
  else
    Result := GingerStr(Rv);
end;

function FilterReverse(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Chars: TGingerCharArray;
  I, N: Integer;
  S: string;
  NewList: TGingerValueArray;
  NewKeys: array of string;
  NewVals: TGingerValueArray;
begin
  case Value.Kind of
    gvString:
    begin
      Chars := Utf8SplitChars(Value.StrVal);
      S := '';
      for I := High(Chars) downto 0 do S := S + Chars[I];
      if Value.Safe then Exit(GingerSafeStr(S)) else Exit(GingerStr(S));
    end;
    gvList:
    begin
      N := Length(Value.ListVal);
      SetLength(NewList, N);
      for I := 0 to N - 1 do NewList[I] := Value.ListVal[N - 1 - I];
      Exit(GingerList(NewList));
    end;
    gvDict:
    begin
      N := Length(Value.DictKeys);
      SetLength(NewKeys, N);
      SetLength(NewVals, N);
      for I := 0 to N - 1 do
      begin
        NewKeys[I] := Value.DictKeys[N - 1 - I];
        NewVals[I] := Value.DictVals[N - 1 - I];
      end;
      Result := Value;
      Result.DictKeys := NewKeys;
      Result.DictVals := NewVals;
    end;
    // Ground-truthed: upstream's default Undefined has __len__/__getitem__,
    // so reversed() on it yields nothing rather than raising -- "reverse"
    // on Undefined is empty, matching |list on Undefined above.
    gvUndefined: Result := GingerList([]);
  else
    raise EGingerEvalError.Create('Ginger: "reverse" requires a string, list, or dict');
  end;
end;

function FilterList(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Chars: TGingerCharArray;
  I: Integer;
  Items: TGingerValueArray;
begin
  case Value.Kind of
    gvString:
    begin
      Chars := Utf8SplitChars(Value.StrVal);
      SetLength(Items, Length(Chars));
      for I := 0 to High(Chars) do Items[I] := GingerStr(Chars[I]);
      Result := GingerList(Items);
    end;
    gvList: Result := GingerList(Copy(Value.ListVal, 0, Length(Value.ListVal)));
    gvDict:
    begin
      SetLength(Items, Length(Value.DictKeys));
      for I := 0 to High(Value.DictKeys) do Items[I] := GingerStr(Value.DictKeys[I]);
      Result := GingerList(Items);
    end;
    gvUndefined: Result := GingerList([]);
  else
    raise EGingerEvalError.Create('Ginger: "list" requires an iterable');
  end;
end;

// Mirrors do_forceescape: unconditionally re-escapes the literal display
// text, even when Value is already Safe -- deliberately double-escapes,
// matching upstream's own docstring ("will probably double escape").
function FilterForceEscape(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := GingerEscapeHtml(GingerToDisplayString(Value));
end;

// Mirrors do_truncate (with upstream's current default leeway of 5, not
// the older 0). Codepoint-aware cut via Utf8SplitChars; killwords=false
// backtracks to the last ASCII space in the cut region (rsplit(' ',1)[0]
// semantics -- keep the whole cut if no space is found), byte-scanning for
// ' ' is UTF-8-safe since a space byte never appears inside a multi-byte
// codepoint.
function FilterTruncate(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  LengthP, Leeway, SLen, CutLen, I, P: Integer;
  KillWords, Safe: Boolean;
  EndStr, S, Cut: string;
  Chars: TGingerCharArray;
begin
  Bound := GingerBindFilterArgs('truncate', Args, KwNames, KwValues,
    ['length', 'killwords', 'end', 'leeway'],
    [GingerInt(255), GingerBool(False), GingerStr('...'), GingerInt(5)]);
  LengthP := GingerNumAsInt(Bound[0]);
  KillWords := GingerIsTruthy(Bound[1]);
  EndStr := GingerToDisplayString(Bound[2]);
  Leeway := GingerNumAsInt(Bound[3]);

  S := GingerToDisplayString(Value);
  Safe := (Value.Kind = gvString) and Value.Safe;
  Chars := Utf8SplitChars(S);
  SLen := Length(Chars);

  // Ground-truthed: a Safe subject that fits unchanged stays Safe (no
  // truncation happened at all, so nothing to escape), and a Safe
  // subject that IS cut also stays Safe through the cut + appended end
  // marker -- mirrors Markup slicing/rsplit/"+" all staying Markup.
  if SLen <= LengthP + Leeway then
  begin
    if Safe then Exit(GingerSafeStr(S)) else Exit(GingerStr(S));
  end;

  CutLen := LengthP - Utf8Length(EndStr);
  if CutLen < 0 then CutLen := 0;

  Cut := '';
  for I := 0 to CutLen - 1 do
    if I < SLen then Cut := Cut + Chars[I];

  if not KillWords then
  begin
    P := 0;
    for I := Length(Cut) downto 1 do
      if Cut[I] = ' ' then
      begin
        P := I;
        Break;
      end;
    if P > 0 then Cut := Copy(Cut, 1, P - 1);
  end;

  if Safe then
    Result := GingerSafeStr(Cut + EndStr)
  else
    Result := GingerStr(Cut + EndStr);
end;

// Exact port of do_filesizeformat's decimal/binary prefix-table algorithm.
function FilterFileSizeFormat(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  Binary: Boolean;
  Bytes, Base, UnitV: Double;
  Prefixes: array[0..7] of string;
  I: Integer;
  FS: TFormatSettings;
begin
  if Value.Kind = gvUndefined then
    raise EGingerEvalError.Create('Ginger: "filesizeformat" requires a defined value');
  Bound := GingerBindFilterArgs('filesizeformat', Args, KwNames, KwValues,
    ['binary'], [GingerBool(False)]);
  Binary := GingerIsTruthy(Bound[0]);
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  // Ground-truthed: upstream calls float(value), so a numeric STRING
  // ("1000"|filesizeformat -> "1.0 kB") must parse the same way |float
  // does, not go through GingerNumAsFloat (which only handles already-
  // numeric kinds).
  if Value.Kind = gvString then
  begin
    if not TryPythonFloatParse(Value.StrVal, Bytes) then
      raise EGingerEvalError.Create('Ginger: "filesizeformat" requires a number');
  end
  else
    Bytes := GingerNumAsFloat(Value);
  if Binary then
  begin
    Base := 1024;
    Prefixes[0] := 'KiB'; Prefixes[1] := 'MiB'; Prefixes[2] := 'GiB'; Prefixes[3] := 'TiB';
    Prefixes[4] := 'PiB'; Prefixes[5] := 'EiB'; Prefixes[6] := 'ZiB'; Prefixes[7] := 'YiB';
  end
  else
  begin
    Base := 1000;
    Prefixes[0] := 'kB'; Prefixes[1] := 'MB'; Prefixes[2] := 'GB'; Prefixes[3] := 'TB';
    Prefixes[4] := 'PB'; Prefixes[5] := 'EB'; Prefixes[6] := 'ZB'; Prefixes[7] := 'YB';
  end;

  if Bytes = 1 then Exit(GingerStr('1 Byte'));
  if Bytes < Base then Exit(GingerStr(IntToStr(Trunc(Bytes)) + ' Bytes'));

  UnitV := 0;
  for I := 0 to 7 do
  begin
    UnitV := Power(Base, I + 2);
    if Bytes < UnitV then
      Exit(GingerStr(FormatFloat('0.0', Base * Bytes / UnitV, FS) + ' ' + Prefixes[I]));
  end;
  Result := GingerStr(FormatFloat('0.0', Base * Bytes / UnitV, FS) + ' ' + Prefixes[7]);
end;

function FilterWordCount(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Chars: TGingerCharArray;
  I, Count: Integer;
  InWord: Boolean;
begin
  Chars := Utf8SplitChars(GingerToDisplayString(Value));
  Count := 0;
  InWord := False;
  for I := 0 to High(Chars) do
  begin
    if IsWordChar(Chars[I]) then
    begin
      if not InWord then
      begin
        Inc(Count);
        InWord := True;
      end;
    end
    else
      InWord := False;
  end;
  Result := GingerInt(Count);
end;

// ADR-0042: registered as an eval-ctx filter -- mirrors do_replace exactly,
// including the real Markup.replace() auto-escaping semantics it relies
// on (ground-truthed against a real Jinja render under autoescape, not
// inferred from the source alone): the "old"/search text is always used
// literally, never escaped; the "new"/replacement text gets HTML-escaped
// only when the result is going to be Safe and "new" isn't already Safe
// itself; "s" is forced through escape() (becoming Safe) when "old" is
// Safe, or "new" is Safe while "s" itself isn't -- otherwise s's own
// Safe flag (and un-escaped text) just passes through.
function FilterReplace(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean): TGingerValue;
var
  Bound: TGingerValueArray;
  OldV, NewV, CountV: TGingerValue;
  OldSafe, NewSafe, SSafe, Condition, ResultSafe: Boolean;
  SText, OldText, NewText, ResultText: string;
  Count: Integer;
begin
  Bound := GingerBindFilterArgs('replace', Args, KwNames, KwValues,
    ['old', 'new', 'count'], [GingerUndefined, GingerUndefined, GingerUndefined]);
  OldV := Bound[0];
  NewV := Bound[1];
  CountV := Bound[2];
  if CountV.Kind = gvUndefined then Count := -1 else Count := GingerNumAsInt(CountV);

  if not Autoescape then
  begin
    ResultText := ReplaceCount(GingerToDisplayString(Value), GingerToDisplayString(OldV),
      GingerToDisplayString(NewV), Count);
    Exit(GingerStr(ResultText));
  end;

  OldSafe := (OldV.Kind = gvString) and OldV.Safe;
  NewSafe := (NewV.Kind = gvString) and NewV.Safe;
  SSafe := (Value.Kind = gvString) and Value.Safe;
  Condition := OldSafe or (NewSafe and not SSafe);
  ResultSafe := Condition or SSafe;

  if Condition then
    SText := GingerEscapeHtml(GingerToDisplayString(Value)).StrVal
  else
    SText := GingerToDisplayString(Value);

  OldText := GingerToDisplayString(OldV);

  if ResultSafe and not NewSafe then
    NewText := GingerEscapeHtml(GingerToDisplayString(NewV)).StrVal
  else
    NewText := GingerToDisplayString(NewV);

  ResultText := ReplaceCount(SText, OldText, NewText, Count);
  if ResultSafe then
    Result := GingerSafeStr(ResultText)
  else
    Result := GingerStr(ResultText);
end;

// ADR-0043: group B (sum/min/max/unique/sort/dictsort/batch/slice/random).
// Every one of these accepts an "attribute" argument upstream (sort by/
// aggregate by an object's attribute or a dict's key); that needs the
// shared attribute-getter infrastructure planned for group C, so each
// filter below raises if "attribute" is actually given rather than
// silently ignoring it or guessing at a partial implementation.

function AddNumeric(const FilterName: string; const A, B: TGingerValue): TGingerValue;
begin
  if not (A.Kind in [gvInt, gvFloat, gvBool]) or not (B.Kind in [gvInt, gvFloat, gvBool]) then
    raise EGingerEvalError.CreateFmt('Ginger: "%s" requires numeric items', [FilterName]);
  if (A.Kind = gvFloat) or (B.Kind = gvFloat) then
    Result := GingerFloat(GingerNumAsFloat(A) + GingerNumAsFloat(B))
  else
    Result := GingerInt(GingerNumAsInt(A) + GingerNumAsInt(B));
end;

function FilterSum(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  Acc, Item: TGingerValue;
  HasAttribute: Boolean;
  I: Integer;
begin
  // Upstream's do_sum param order is (attribute, start) -- "attribute"
  // comes first positionally, not "start".
  Bound := GingerBindFilterArgs('sum', Args, KwNames, KwValues,
    ['attribute', 'start'], [GingerUndefined, GingerInt(0)]);
  HasAttribute := not GingerArgAbsent(Bound[0]);
  if Value.Kind <> gvList then
    raise EGingerEvalError.Create('Ginger: "sum" requires a list');
  Acc := Bound[1];
  for I := 0 to High(Value.ListVal) do
  begin
    if HasAttribute then
      Item := GingerApplyAttrPath(Value.ListVal[I], GingerToDisplayString(Bound[0]), False, GingerUndefined)
    else
      Item := Value.ListVal[I];
    Acc := AddNumeric('sum', Acc, Item);
  end;
  Result := Acc;
end;

// Shared by FilterMin/FilterMax. Ground-truthed: an empty (or non-list)
// sequence renders empty (Undefined), not a raise -- matches upstream's
// default Undefined class, which the no-items branch returns. Only
// updates "Best" on a STRICT improvement, so the first occurrence wins
// on a tie -- matches Python's min()/max() scanning left to right.
function MinOrMax(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray; WantMax: Boolean): TGingerValue;
var
  Bound: TGingerValueArray;
  CaseSensitive, HasAttribute: Boolean;
  AttrPath: string;
  Best, BestKey, ItemKey: TGingerValue;
  I: Integer;
  Cmp: Integer;
  FilterName: string;

  function KeyOf(const Item: TGingerValue): TGingerValue;
  begin
    if HasAttribute then
      Result := GingerApplyAttrPath(Item, AttrPath, False, GingerUndefined)
    else
      Result := Item;
  end;

begin
  if WantMax then FilterName := 'max' else FilterName := 'min';
  Bound := GingerBindFilterArgs(FilterName, Args, KwNames, KwValues,
    ['case_sensitive', 'attribute'], [GingerBool(False), GingerUndefined]);
  HasAttribute := not GingerArgAbsent(Bound[1]);
  if HasAttribute then AttrPath := GingerToDisplayString(Bound[1]);
  if (Value.Kind <> gvList) or (Length(Value.ListVal) = 0) then
    Exit(GingerUndefined);
  CaseSensitive := GingerIsTruthy(Bound[0]);
  Best := Value.ListVal[0];
  BestKey := KeyOf(Best);
  for I := 1 to High(Value.ListVal) do
  begin
    ItemKey := KeyOf(Value.ListVal[I]);
    Cmp := GingerCompareForSort(ItemKey, BestKey, CaseSensitive);
    if (WantMax and (Cmp > 0)) or ((not WantMax) and (Cmp < 0)) then
    begin
      Best := Value.ListVal[I];
      BestKey := ItemKey;
    end;
  end;
  Result := Best;
end;

function FilterMin(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := MinOrMax(Value, Args, KwNames, KwValues, False);
end;

function FilterMax(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := MinOrMax(Value, Args, KwNames, KwValues, True);
end;

// Ground-truthed: dedupe key is the (optionally lowercased) item itself,
// first-occurrence order preserved. Numeric cross-type dedupe (Python's
// set treats 1 == 1.0, so {1, 1.0} collapses to one element) is a
// documented, accepted deviation -- Ginger dedupes by Kind-specific repr
// text instead, not by GingerValuesEqual's cross-type numeric equality.
function FilterUnique(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  CaseSensitive, HasAttribute: Boolean;
  AttrPath: string;
  OutItems: TGingerValueArray;
  SeenKeys: array of string;
  I, J, OutN: Integer;
  Key: TGingerValue;
  KeyStr: string;
  Found: Boolean;
begin
  Bound := GingerBindFilterArgs('unique', Args, KwNames, KwValues,
    ['case_sensitive', 'attribute'], [GingerBool(False), GingerUndefined]);
  HasAttribute := not GingerArgAbsent(Bound[1]);
  if HasAttribute then AttrPath := GingerToDisplayString(Bound[1]);
  if Value.Kind <> gvList then
    raise EGingerEvalError.Create('Ginger: "unique" requires a list');
  CaseSensitive := GingerIsTruthy(Bound[0]);

  SetLength(OutItems, Length(Value.ListVal));
  SetLength(SeenKeys, 0);
  OutN := 0;
  for I := 0 to High(Value.ListVal) do
  begin
    if HasAttribute then
      Key := GingerApplyAttrPath(Value.ListVal[I], AttrPath, False, GingerUndefined)
    else
      Key := Value.ListVal[I];
    if (Key.Kind = gvString) and not CaseSensitive then
      KeyStr := 's:' + Utf8LowerCase(Key.StrVal)
    else
      KeyStr := GingerToReprString(Key);
    Found := False;
    for J := 0 to High(SeenKeys) do
      if SeenKeys[J] = KeyStr then
      begin
        Found := True;
        Break;
      end;
    if not Found then
    begin
      SetLength(SeenKeys, Length(SeenKeys) + 1);
      SeenKeys[High(SeenKeys)] := KeyStr;
      OutItems[OutN] := Value.ListVal[I];
      Inc(OutN);
    end;
  end;
  SetLength(OutItems, OutN);
  Result := GingerList(OutItems);
end;

// Stable insertion sort: only shifts an element past another on a
// STRICT comparison result, in either direction -- this is what makes
// Reverse=True keep tied elements in their ORIGINAL relative order
// rather than mirroring the ascending result, ground-truthed against a
// real Jinja render ("['b','A','a','B']"|sort(reverse=true) with
// case-insensitive keys gives "['b','B','A','a']", grouping by key with
// each group's own original order preserved -- not a plain reverse of
// the ascending-sorted list).
// "attribute" also accepts upstream's comma-separated multi-attribute
// shortcut ("age,name" -- sorts by age, ties broken by name, both same
// Reverse/CaseSensitive direction), ground-truthed against
// make_multi_attrgetter: each comma segment is its own dotted path,
// compared lexicographically left to right (GingerCompareForSortMulti).
function FilterSort(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  Reverse, CaseSensitive, HasAttribute, ShouldShift: Boolean;
  AttrPaths: TGingerCharArray;
  Arr: TGingerValueArray;
  Keys: array of TGingerValueArray;
  I, J: Integer;
  Key: TGingerValue;
  KeyArr: TGingerValueArray;
  Cmp: Integer;

  function KeyOf(const Item: TGingerValue): TGingerValueArray;
  var
    R: TGingerValueArray;
    N: Integer;
  begin
    if HasAttribute then
    begin
      SetLength(R, Length(AttrPaths));
      for N := 0 to High(AttrPaths) do
        R[N] := GingerApplyAttrPath(Item, AttrPaths[N], False, GingerUndefined);
    end
    else
    begin
      SetLength(R, 1);
      R[0] := Item;
    end;
    Result := R;
  end;

begin
  Bound := GingerBindFilterArgs('sort', Args, KwNames, KwValues,
    ['reverse', 'case_sensitive', 'attribute'],
    [GingerBool(False), GingerBool(False), GingerUndefined]);
  HasAttribute := not GingerArgAbsent(Bound[2]);
  if HasAttribute then AttrPaths := GingerSplitOnChar(GingerToDisplayString(Bound[2]), ',');
  if Value.Kind <> gvList then
    raise EGingerEvalError.Create('Ginger: "sort" requires a list');
  Reverse := GingerIsTruthy(Bound[0]);
  CaseSensitive := GingerIsTruthy(Bound[1]);
  Arr := Copy(Value.ListVal, 0, Length(Value.ListVal));
  SetLength(Keys, Length(Arr));
  for I := 0 to High(Arr) do Keys[I] := KeyOf(Arr[I]);
  for J := 1 to High(Arr) do
  begin
    Key := Arr[J];
    KeyArr := Keys[J];
    I := J - 1;
    while I >= 0 do
    begin
      Cmp := GingerCompareForSortMulti(KeyArr, Keys[I], CaseSensitive);
      if Reverse then ShouldShift := Cmp > 0 else ShouldShift := Cmp < 0;
      if not ShouldShift then Break;
      Arr[I + 1] := Arr[I];
      Keys[I + 1] := Keys[I];
      Dec(I);
    end;
    Arr[I + 1] := Key;
    Keys[I + 1] := KeyArr;
  end;
  Result := GingerList(Arr);
end;

// Same stable-insertion-sort shape as FilterSort, applied to an index
// permutation of the dict's entries instead of a value array directly
// (dict keys are always plain strings in Ginger's model, per ADR-0025).
// Output pairs are 2-element lists, matching GingerCallDictMethod's own
// ".items()" representation (GingerEval.pas) -- Ginger has no tuple kind.
function FilterDictSort(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  CaseSensitive, Reverse, ShouldShift: Boolean;
  By: string;
  N, I, J: Integer;
  Idx: array of Integer;
  TmpIdx: Integer;
  Cmp: Integer;
  Pair, Items: TGingerValueArray;

  function KeyCmp(A, B: Integer): Integer;
  var
    KA, KB: string;
  begin
    if By = 'key' then
    begin
      if CaseSensitive then
      begin
        KA := Value.DictKeys[A];
        KB := Value.DictKeys[B];
      end
      else
      begin
        KA := Utf8LowerCase(Value.DictKeys[A]);
        KB := Utf8LowerCase(Value.DictKeys[B]);
      end;
      if KA < KB then Exit(-1);
      if KA > KB then Exit(1);
      Exit(0);
    end
    else
      Exit(GingerCompareForSort(Value.DictVals[A], Value.DictVals[B], CaseSensitive));
  end;

begin
  Bound := GingerBindFilterArgs('dictsort', Args, KwNames, KwValues,
    ['case_sensitive', 'by', 'reverse'], [GingerBool(False), GingerStr('key'), GingerBool(False)]);
  if Value.Kind <> gvDict then
    raise EGingerEvalError.Create('Ginger: "dictsort" requires a dict');
  CaseSensitive := GingerIsTruthy(Bound[0]);
  By := GingerToDisplayString(Bound[1]);
  Reverse := GingerIsTruthy(Bound[2]);
  if (By <> 'key') and (By <> 'value') then
    raise EGingerEvalError.Create('Ginger: "dictsort" by must be "key" or "value"');

  N := Length(Value.DictKeys);
  SetLength(Idx, N);
  for I := 0 to N - 1 do Idx[I] := I;
  for J := 1 to N - 1 do
  begin
    TmpIdx := Idx[J];
    I := J - 1;
    while I >= 0 do
    begin
      Cmp := KeyCmp(TmpIdx, Idx[I]);
      if Reverse then ShouldShift := Cmp > 0 else ShouldShift := Cmp < 0;
      if not ShouldShift then Break;
      Idx[I + 1] := Idx[I];
      Dec(I);
    end;
    Idx[I + 1] := TmpIdx;
  end;

  SetLength(Items, N);
  for I := 0 to N - 1 do
  begin
    SetLength(Pair, 2);
    Pair[0] := GingerStr(Value.DictKeys[Idx[I]]);
    Pair[1] := Value.DictVals[Idx[I]];
    Items[I] := GingerList(Pair);
  end;
  Result := GingerList(Items);
end;

// Exact port of do_batch's accumulate-and-flush loop.
function FilterBatch(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  LineCount: Integer;
  HasFill: Boolean;
  FillWith: TGingerValue;
  Tmp, Out_: TGingerValueArray;
  I, OutN, TmpN: Integer;
begin
  Bound := GingerBindFilterArgs('batch', Args, KwNames, KwValues,
    ['linecount', 'fill_with'], [GingerUndefined, GingerUndefined]);
  if Bound[0].Kind = gvUndefined then
    raise EGingerEvalError.Create('Ginger: "batch" requires a linecount argument');
  LineCount := GingerNumAsInt(Bound[0]);
  if LineCount <= 0 then
    raise EGingerEvalError.Create('Ginger: "batch" requires a positive linecount');
  HasFill := not GingerArgAbsent(Bound[1]);
  FillWith := Bound[1];
  if Value.Kind <> gvList then
    raise EGingerEvalError.Create('Ginger: "batch" requires a list');

  SetLength(Out_, 0);
  OutN := 0;
  SetLength(Tmp, 0);
  TmpN := 0;
  for I := 0 to High(Value.ListVal) do
  begin
    if TmpN = LineCount then
    begin
      SetLength(Out_, OutN + 1);
      Out_[OutN] := GingerList(Copy(Tmp, 0, TmpN));
      Inc(OutN);
      TmpN := 0;
    end;
    SetLength(Tmp, TmpN + 1);
    Tmp[TmpN] := Value.ListVal[I];
    Inc(TmpN);
  end;
  if TmpN > 0 then
  begin
    if HasFill and (TmpN < LineCount) then
    begin
      SetLength(Tmp, LineCount);
      for I := TmpN to LineCount - 1 do Tmp[I] := FillWith;
      TmpN := LineCount;
    end;
    SetLength(Out_, OutN + 1);
    Out_[OutN] := GingerList(Copy(Tmp, 0, TmpN));
    Inc(OutN);
  end;
  Result := GingerList(Out_);
end;

// Exact port of sync_do_slice's offset/items-per-slice formula.
function FilterSlice(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  Slices, LengthV, ItemsPerSlice, SlicesWithExtra, Offset, StartI, EndI, SliceNum: Integer;
  HasFill: Boolean;
  FillWith: TGingerValue;
  Out_, Tmp: TGingerValueArray;
begin
  Bound := GingerBindFilterArgs('slice', Args, KwNames, KwValues,
    ['slices', 'fill_with'], [GingerUndefined, GingerUndefined]);
  if Bound[0].Kind = gvUndefined then
    raise EGingerEvalError.Create('Ginger: "slice" requires a slices argument');
  Slices := GingerNumAsInt(Bound[0]);
  if Slices <= 0 then
    raise EGingerEvalError.Create('Ginger: "slice" requires a positive slices count');
  HasFill := not GingerArgAbsent(Bound[1]);
  FillWith := Bound[1];
  if Value.Kind <> gvList then
    raise EGingerEvalError.Create('Ginger: "slice" requires a list');

  LengthV := Length(Value.ListVal);
  ItemsPerSlice := LengthV div Slices;
  SlicesWithExtra := LengthV mod Slices;
  Offset := 0;
  SetLength(Out_, Slices);
  for SliceNum := 0 to Slices - 1 do
  begin
    StartI := Offset + SliceNum * ItemsPerSlice;
    if SliceNum < SlicesWithExtra then Inc(Offset);
    EndI := Offset + (SliceNum + 1) * ItemsPerSlice;
    Tmp := Copy(Value.ListVal, StartI, EndI - StartI);
    if HasFill and (SliceNum >= SlicesWithExtra) then
    begin
      SetLength(Tmp, Length(Tmp) + 1);
      Tmp[High(Tmp)] := FillWith;
    end;
    Out_[SliceNum] := GingerList(Tmp);
  end;
  Result := GingerList(Out_);
end;

// Ground-truthed: an empty sequence renders empty (Undefined), matching
// upstream's "No random item, sequence was empty" Undefined return, not
// a raise.
function FilterRandom(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  if (Value.Kind <> gvList) or (Length(Value.ListVal) = 0) then
    Exit(GingerUndefined);
  Result := Value.ListVal[Random(Length(Value.ListVal))];
end;

// "foo|attr('bar')" -- single-level, attribute-only lookup (GingerAttrOnlyLookup
// above), never a dotted path and never falling back to a list/string's
// numeric-index item lookup -- matches do_attr/environment.getattr exactly.
function FilterAttr(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
begin
  Bound := GingerBindFilterArgs('attr', Args, KwNames, KwValues, ['name'], [GingerUndefined]);
  if GingerArgAbsent(Bound[0]) then
    raise EGingerEvalError.Create('Ginger: "attr" requires a name argument');
  Result := GingerAttrOnlyLookup(Value, GingerToDisplayString(Bound[0]));
end;

// Group C only implements map's "attribute=" mode (prepare_map's other
// branch) -- upstream's "pass a filter name" mode ("|map('lower')") is
// deliberately deferred to group D alongside select/reject, which need the
// same by-name filter dispatch. Ground-truthed: prepare_map picks the
// attribute-mode branch only when NO positional args were given at all
// (even if "attribute" was also passed by keyword, any positional arg
// routes to filter-name mode instead) -- an empty "Args" is the same
// discriminator Ginger uses here.
// Dispatches a filter by name the same way GingerEval.pas's TGingerFilter
// AST node does: an Environment-registered filter (of either kind) wins
// over a process-wide one of the same name -- ADR-0053 -- then eval-ctx
// filters (which need Autoescape/Locale/TitlecaseWords) are tried before
// the plain registry, then the env-aware registry itself (so
// "{{ items | map('select', ...) }}" or the like dispatches correctly
// too, however unusual in practice). Shared by FilterMap's filter-name
// mode (the only caller today).
function GingerDispatchFilterByName(const Name: string; const V: TGingerValue;
  const Args: TGingerValueArray; const KwNames: array of string;
  const KwValues: TGingerValueArray; Autoescape: Boolean; const Locale: string;
  TitlecaseWords: Boolean; const EnvFilters: TGingerEnvFilterArray;
  const EnvEvalCtxFilters: TGingerEnvEvalCtxFilterArray;
  const EnvTests: TGingerEnvTestArray): TGingerValue;
var
  FilterFunc: TGingerFilterFunc;
  EvalCtxFilterFunc: TGingerEvalCtxFilterFunc;
  EnvAwareFilterFunc: TGingerEnvAwareFilterFunc;
  I: Integer;
begin
  for I := 0 to High(EnvEvalCtxFilters) do
    if EnvEvalCtxFilters[I].Name = Name then
      Exit(EnvEvalCtxFilters[I].Func(V, Args, KwNames, KwValues, Autoescape, Locale, TitlecaseWords));
  for I := 0 to High(EnvFilters) do
    if EnvFilters[I].Name = Name then
      Exit(EnvFilters[I].Func(V, Args, KwNames, KwValues));
  if GingerLookupEvalCtxFilter(Name, EvalCtxFilterFunc) then
    Exit(EvalCtxFilterFunc(V, Args, KwNames, KwValues, Autoescape, Locale, TitlecaseWords));
  if GingerLookupFilter(Name, FilterFunc) then
    Exit(FilterFunc(V, Args, KwNames, KwValues));
  if GingerLookupEnvAwareFilter(Name, EnvAwareFilterFunc) then
    Exit(EnvAwareFilterFunc(V, Args, KwNames, KwValues, Autoescape, Locale, TitlecaseWords,
      EnvFilters, EnvEvalCtxFilters, EnvTests));
  raise EGingerEvalError.Create('Ginger: no filter named "' + Name + '"');
end;

// Registered as an eval-ctx filter (ADR-0044) purely so the filter-name
// mode below can dispatch to an eval-ctx filter like "replace"/"join" with
// the right Autoescape/Locale/TitlecaseWords -- the attribute-mode branch
// ignores all three. Ground-truthed: prepare_map picks attribute mode only
// when NO positional argument was given at all (even with "attribute"
// also passed by keyword, any positional argument routes to filter-name
// mode instead) -- "Length(Args) > 0" is the same discriminator here.
// Also ground-truthed: "if value:" guards upstream's whole generator, so a
// falsy/Undefined "value" renders an empty list even with no filter name
// or "attribute" given at all -- the falsy check runs before any argument
// validation, not after.
function FilterMap(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean;
  const EnvFilters: TGingerEnvFilterArray;
  const EnvEvalCtxFilters: TGingerEnvEvalCtxFilterArray;
  const EnvTests: TGingerEnvTestArray): TGingerValue;
var
  Bound: TGingerValueArray;
  HasDefault: Boolean;
  AttrPath, MapFilterName: string;
  RestArgs, OutItems, Empty: TGingerValueArray;
  I: Integer;
begin
  if not GingerIsTruthy(Value) then
  begin
    SetLength(Empty, 0);
    Exit(GingerList(Empty));
  end;
  if Value.Kind <> gvList then
    raise EGingerEvalError.Create('Ginger: "map" requires a list');
  SetLength(OutItems, Length(Value.ListVal));
  if Length(Args) = 0 then
  begin
    Bound := GingerBindFilterArgs('map', Args, KwNames, KwValues,
      ['attribute', 'default'], [GingerUndefined, GingerNone]);
    if GingerArgAbsent(Bound[0]) then
      raise EGingerEvalError.Create('Ginger: "map" requires a filter name or an "attribute" argument');
    AttrPath := GingerToDisplayString(Bound[0]);
    HasDefault := Bound[1].Kind <> gvNone;
    for I := 0 to High(Value.ListVal) do
      OutItems[I] := GingerApplyAttrPath(Value.ListVal[I], AttrPath, HasDefault, Bound[1]);
  end
  else
  begin
    MapFilterName := GingerToDisplayString(Args[0]);
    RestArgs := Copy(Args, 1, Length(Args) - 1);
    for I := 0 to High(Value.ListVal) do
      OutItems[I] := GingerDispatchFilterByName(MapFilterName, Value.ListVal[I], RestArgs,
        KwNames, KwValues, Autoescape, Locale, TitlecaseWords,
        EnvFilters, EnvEvalCtxFilters, EnvTests);
  end;
  Result := GingerList(OutItems);
end;

// Shared by selectattr/rejectattr: args[0] is the (dotted) attribute path,
// args[1] (optional) a registered test name, args[2..] that test's own
// positional args -- exact shape of prepare_select_or_reject's lookup_attr
// branch. No test given means "truthy", matching upstream's `func = bool`
// fallback. Ground-truthed: an Undefined/falsy "value" yields an empty
// list rather than raising ("if value:" guards upstream's whole generator),
// but a truthy non-list still raises -- Ginger has no general iteration
// protocol to fall back to the way Python would.
function SelectOrRejectAttr(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  WantReject: Boolean; const FilterName: string;
  const EnvTests: TGingerEnvTestArray): TGingerValue;
var
  AttrPath, TestName: string;
  TestArgs: TGingerValueArray;
  TF: TGingerTestFunc;
  HasTest, FoundTest: Boolean;
  OutItems, Empty: TGingerValueArray;
  OutN, I: Integer;
  AttrVal: TGingerValue;
  Passed: Boolean;
begin
  if Length(KwNames) > 0 then
    raise EGingerEvalError.CreateFmt('Ginger: "%s" does not support keyword arguments', [FilterName]);
  if Length(Args) = 0 then
    raise EGingerEvalError.CreateFmt('Ginger: "%s" requires an attribute name', [FilterName]);
  AttrPath := GingerToDisplayString(Args[0]);
  HasTest := Length(Args) > 1;
  TestArgs := nil;
  if HasTest then
  begin
    TestName := GingerToDisplayString(Args[1]);
    // ADR-0053: an Environment-registered test (Ctx.EnvTests) shadows a
    // process-wide one of the same name, same precedence rule
    // GingerEval.pas's own TGingerTest dispatch already uses.
    FoundTest := False;
    for I := 0 to High(EnvTests) do
      if EnvTests[I].Name = TestName then
      begin
        TF := EnvTests[I].Func;
        FoundTest := True;
        Break;
      end;
    if not FoundTest and not GingerLookupTest(TestName, TF) then
      raise EGingerEvalError.CreateFmt('Ginger: no test named "%s"', [TestName]);
    TestArgs := Copy(Args, 2, Length(Args) - 2);
  end;
  if Value.Kind = gvUndefined then
  begin
    SetLength(Empty, 0);
    Exit(GingerList(Empty));
  end;
  if Value.Kind <> gvList then
    raise EGingerEvalError.CreateFmt('Ginger: "%s" requires a list', [FilterName]);
  SetLength(OutItems, Length(Value.ListVal));
  OutN := 0;
  for I := 0 to High(Value.ListVal) do
  begin
    AttrVal := GingerApplyAttrPath(Value.ListVal[I], AttrPath, False, GingerUndefined);
    if HasTest then Passed := TF(AttrVal, TestArgs)
    else Passed := GingerIsTruthy(AttrVal);
    if WantReject then Passed := not Passed;
    if Passed then
    begin
      OutItems[OutN] := Value.ListVal[I];
      Inc(OutN);
    end;
  end;
  SetLength(OutItems, OutN);
  Result := GingerList(OutItems);
end;

function FilterSelectAttr(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean;
  const EnvFilters: TGingerEnvFilterArray;
  const EnvEvalCtxFilters: TGingerEnvEvalCtxFilterArray;
  const EnvTests: TGingerEnvTestArray): TGingerValue;
begin
  Result := SelectOrRejectAttr(Value, Args, KwNames, KwValues, False, 'selectattr', EnvTests);
end;

function FilterRejectAttr(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean;
  const EnvFilters: TGingerEnvFilterArray;
  const EnvEvalCtxFilters: TGingerEnvEvalCtxFilterArray;
  const EnvTests: TGingerEnvTestArray): TGingerValue;
begin
  Result := SelectOrRejectAttr(Value, Args, KwNames, KwValues, True, 'rejectattr', EnvTests);
end;

// select/reject: same shape as selectattr/rejectattr but test the item
// itself (prepare_select_or_reject's lookup_attr=False branch -- transfunc
// is identity, no attribute lookup at all). args[0] (optional) is a
// registered test name, args[1..] that test's own positional args; no
// test given falls back to the item's own truthiness.
function SelectOrReject(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  WantReject: Boolean; const FilterName: string;
  const EnvTests: TGingerEnvTestArray): TGingerValue;
var
  TestName: string;
  TestArgs: TGingerValueArray;
  TF: TGingerTestFunc;
  HasTest, FoundTest: Boolean;
  OutItems, Empty: TGingerValueArray;
  OutN, I: Integer;
  Passed: Boolean;
begin
  if Length(KwNames) > 0 then
    raise EGingerEvalError.CreateFmt('Ginger: "%s" does not support keyword arguments', [FilterName]);
  HasTest := Length(Args) > 0;
  TestArgs := nil;
  if HasTest then
  begin
    TestName := GingerToDisplayString(Args[0]);
    FoundTest := False;
    for I := 0 to High(EnvTests) do
      if EnvTests[I].Name = TestName then
      begin
        TF := EnvTests[I].Func;
        FoundTest := True;
        Break;
      end;
    if not FoundTest and not GingerLookupTest(TestName, TF) then
      raise EGingerEvalError.CreateFmt('Ginger: no test named "%s"', [TestName]);
    TestArgs := Copy(Args, 1, Length(Args) - 1);
  end;
  if not GingerIsTruthy(Value) then
  begin
    SetLength(Empty, 0);
    Exit(GingerList(Empty));
  end;
  if Value.Kind <> gvList then
    raise EGingerEvalError.CreateFmt('Ginger: "%s" requires a list', [FilterName]);
  SetLength(OutItems, Length(Value.ListVal));
  OutN := 0;
  for I := 0 to High(Value.ListVal) do
  begin
    if HasTest then Passed := TF(Value.ListVal[I], TestArgs)
    else Passed := GingerIsTruthy(Value.ListVal[I]);
    if WantReject then Passed := not Passed;
    if Passed then
    begin
      OutItems[OutN] := Value.ListVal[I];
      Inc(OutN);
    end;
  end;
  SetLength(OutItems, OutN);
  Result := GingerList(OutItems);
end;

function FilterSelect(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean;
  const EnvFilters: TGingerEnvFilterArray;
  const EnvEvalCtxFilters: TGingerEnvEvalCtxFilterArray;
  const EnvTests: TGingerEnvTestArray): TGingerValue;
begin
  Result := SelectOrReject(Value, Args, KwNames, KwValues, False, 'select', EnvTests);
end;

function FilterReject(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean;
  const EnvFilters: TGingerEnvFilterArray;
  const EnvEvalCtxFilters: TGingerEnvEvalCtxFilterArray;
  const EnvTests: TGingerEnvTestArray): TGingerValue;
begin
  Result := SelectOrReject(Value, Args, KwNames, KwValues, True, 'reject', EnvTests);
end;

// Ground-truthed against sync_do_groupby: sorts by the attribute (case-
// insensitive by default, same ignore_case postprocessing as sort/min/max/
// unique), then collapses consecutive equal-key runs into (grouper, list)
// pairs -- same 2-element-GingerList pair shape as dictsort/.items()
// (Ginger has no tuple kind). Case-insensitive mode reports each group's
// REAL (non-lowercased) key from its first member, not the lowercased sort
// key -- ground-truthed: cities ["CA","NY","ca"] group under one key
// spelled "CA" (the first occurrence's own case), not "ca".
function FilterGroupBy(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  AttrPath: string;
  HasDefault, CaseSensitive: Boolean;
  Default: TGingerValue;
  Arr, SortKeys: TGingerValueArray;
  I, J, GroupStart: Integer;
  Cmp: Integer;
  ElemJ, KeyJ: TGingerValue;
  Pairs: TGingerValueArray;
  PairN: Integer;
  GroupItems: TGingerValueArray;
  Pair: TGingerValueArray;
  Grouper: TGingerValue;

  function SortKeyOf(const Item: TGingerValue): TGingerValue;
  var
    V: TGingerValue;
  begin
    V := GingerApplyAttrPath(Item, AttrPath, HasDefault, Default);
    if (not CaseSensitive) and (V.Kind = gvString) then V := GingerStr(Utf8LowerCase(V.StrVal));
    Result := V;
  end;

begin
  Bound := GingerBindFilterArgs('groupby', Args, KwNames, KwValues,
    ['attribute', 'default', 'case_sensitive'],
    [GingerUndefined, GingerNone, GingerBool(False)]);
  if GingerArgAbsent(Bound[0]) then
    raise EGingerEvalError.Create('Ginger: "groupby" requires an attribute argument');
  AttrPath := GingerToDisplayString(Bound[0]);
  Default := Bound[1];
  HasDefault := Default.Kind <> gvNone;
  CaseSensitive := GingerIsTruthy(Bound[2]);
  if Value.Kind <> gvList then
    raise EGingerEvalError.Create('Ginger: "groupby" requires a list');

  Arr := Copy(Value.ListVal, 0, Length(Value.ListVal));
  SetLength(SortKeys, Length(Arr));
  for I := 0 to High(Arr) do SortKeys[I] := SortKeyOf(Arr[I]);

  // Stable ascending insertion sort, same strict-shift shape as FilterSort
  // (Reverse always False here -- groupby always sorts ascending before
  // collapsing runs); SortKeys already case-folded above, so the
  // comparator itself always runs case-sensitively.
  for J := 1 to High(Arr) do
  begin
    ElemJ := Arr[J];
    KeyJ := SortKeys[J];
    I := J - 1;
    while I >= 0 do
    begin
      Cmp := GingerCompareForSort(KeyJ, SortKeys[I], True);
      if Cmp >= 0 then Break;
      Arr[I + 1] := Arr[I];
      SortKeys[I + 1] := SortKeys[I];
      Dec(I);
    end;
    Arr[I + 1] := ElemJ;
    SortKeys[I + 1] := KeyJ;
  end;

  SetLength(Pairs, 0);
  PairN := 0;
  GroupStart := 0;
  I := 0;
  while I <= High(Arr) do
  begin
    if (I = High(Arr)) or (GingerCompareForSort(SortKeys[I + 1], SortKeys[GroupStart], True) <> 0) then
    begin
      GroupItems := Copy(Arr, GroupStart, I - GroupStart + 1);
      if CaseSensitive then
        Grouper := SortKeys[GroupStart]
      else
        Grouper := GingerApplyAttrPath(Arr[GroupStart], AttrPath, HasDefault, Default);
      SetLength(Pair, 2);
      Pair[0] := Grouper;
      Pair[1] := GingerList(GroupItems);
      SetLength(Pairs, PairN + 1);
      Pairs[PairN] := GingerList(Pair);
      Inc(PairN);
      GroupStart := I + 1;
    end;
    Inc(I);
  end;
  Result := GingerList(Pairs);
end;

// Increments a digit string ("999" -> "1000") -- used by GingerRoundCommon
// to round a decimal string up by one unit in its last kept place.
function GingerIncrementDigitString(const S: string): string;
var
  Digits: string;
  I: Integer;
  Carry: Boolean;
begin
  Digits := S;
  Carry := True;
  I := Length(Digits);
  while (I >= 1) and Carry do
  begin
    if Digits[I] = '9' then
      Digits[I] := '0'
    else
    begin
      Digits[I] := Chr(Ord(Digits[I]) + 1);
      Carry := False;
    end;
    Dec(I);
  end;
  if Carry then
    Digits := '1' + Digits;
  Result := Digits;
end;

// Ground-truthed against do_round: "common" on an int input returns that
// SAME int unchanged, at any precision (Python's round(int, n) is a no-op) --
// only "ceil"/"floor" promote an int to a float, since they always divide
// (true division is always float in Python 3, even int/int).
//
// "common" must match Python's round(), which is a *correctly-rounded*
// decimal rounding of the Double's true binary value, with round-half-
// to-even tie-breaking -- genuinely harder than either obvious shortcut:
// - A naive scale/Round/unscale through floating point (X * 10^precision,
//   then Round) FAILS: 42.55|round(1) must give 42.5, because the nearest
//   Double to the literal 42.55 is actually 42.549999999999997... --
//   just below the decimal midpoint. But multiplying that Double by 10
//   (even widened to FPC's "Extended", which is just Double again on
//   x86_64) lands EXACTLY on 425.5, a clean tie that erases the very
//   sub-ulp information needed to see which side of the midpoint the
//   true value is on, and Round()'s tie-break then picks the wrong side.
// - Reading digits straight out of FormatFloat (no manual tie handling)
//   fails the *other* way: FormatFloat itself rounds half-away-from-zero,
//   not half-to-even, so 2.5|round gives 3 instead of Python's 2.
// The fix: format X with many MORE decimal digits than requested
// (Precision + 25 -- comfortably past a Double's ~17 significant-digit
// precision), so the extra digits reveal whether the true value sits
// exactly on the rounding boundary or merely close to it (42.55's extra
// digits trail off as ...49999999999999715..., clearly below the
// boundary; 2.5's extra digits are all exactly zero, a genuine tie).
// Only a genuine tie (the digit right after the kept precision is '5'
// and every digit after THAT is '0') gets round-half-to-even; any other
// case rounds toward whichever side the extra digits actually point to.
function GingerRoundCommon(X: Double; Precision: Integer): Double;
const
  ExtraDigits = 25;
var
  S, IntPart, FracPart, AllDigits: string;
  FS: TFormatSettings;
  DotPos, KeepLen, I: Integer;
  RoundUp, Negative: Boolean;
  LastKept: Char;
begin
  if Precision < 0 then
    // Negative precision (round to tens/hundreds/...): no direct
    // FormatFloat spec for this, fall back to the scale/Round/unscale
    // approach -- an accepted, documented gap, since no ground-truthed
    // test exercises this path and it is far less exposed to the
    // representation-error edge the precision>=0 path above had to fix.
    Exit(Round(X * IntPower(10, Precision)) / IntPower(10, Precision));

  Negative := X < 0;
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  FS.ThousandSeparator := #0;
  S := FormatFloat('0.' + StringOfChar('0', Precision + ExtraDigits), Abs(X), FS);
  DotPos := Pos('.', S);
  IntPart := Copy(S, 1, DotPos - 1);
  FracPart := Copy(S, DotPos + 1, Length(S) - DotPos);

  KeepLen := Precision;
  RoundUp := False;
  if KeepLen < Length(FracPart) then
  begin
    if FracPart[KeepLen + 1] > '5' then
      RoundUp := True
    else if FracPart[KeepLen + 1] = '5' then
    begin
      RoundUp := False;
      for I := KeepLen + 2 to Length(FracPart) do
        if FracPart[I] <> '0' then
        begin
          RoundUp := True;
          Break;
        end;
      if not RoundUp then
      begin
        // Genuine tie: round-half-to-even on the last kept digit.
        if KeepLen = 0 then
          LastKept := IntPart[Length(IntPart)]
        else
          LastKept := FracPart[KeepLen];
        RoundUp := (Ord(LastKept) - Ord('0')) mod 2 <> 0;
      end;
    end;
  end;

  AllDigits := IntPart + Copy(FracPart, 1, KeepLen);
  if RoundUp then
    AllDigits := GingerIncrementDigitString(AllDigits);

  if KeepLen = 0 then
    S := AllDigits
  else
    S := Copy(AllDigits, 1, Length(AllDigits) - KeepLen) + '.' +
      Copy(AllDigits, Length(AllDigits) - KeepLen + 1, KeepLen);
  Result := StrToFloat(S, FS);
  if Negative then
    Result := -Result;
end;

function FilterRound(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  Precision: Integer;
  Method: string;
  X, Scale: Double;
begin
  Bound := GingerBindFilterArgs('round', Args, KwNames, KwValues,
    ['precision', 'method'], [GingerInt(0), GingerStr('common')]);
  Precision := GingerNumAsInt(Bound[0]);
  Method := GingerToDisplayString(Bound[1]);
  if not ((Method = 'common') or (Method = 'ceil') or (Method = 'floor')) then
    raise EGingerEvalError.Create('Ginger: "round" method must be common, ceil or floor');
  if not (Value.Kind in [gvInt, gvFloat, gvBool]) then
    raise EGingerEvalError.Create('Ginger: "round" requires a number');
  if (Method = 'common') and (Value.Kind in [gvInt, gvBool]) then
    Exit(GingerInt(GingerNumAsInt(Value)));
  X := GingerNumAsFloat(Value);
  if Method = 'common' then
    Exit(GingerFloat(GingerRoundCommon(X, Precision)));
  Scale := IntPower(10, Precision);
  if Method = 'ceil' then
    Result := GingerFloat(Ceil(X * Scale) / Scale)
  else
    Result := GingerFloat(Floor(X * Scale) / Scale);
end;

// Printf-style "%s, %s!"|format(a, b) -- ground-truthed against do_format.
// Documented, accepted subset: only %s/%r (display text), %d/%i (integer),
// %f (fixed 6-decimal, printf's own default precision), and a literal %%
// are supported; named "%(key)s" substitution (Python's dict-keyed mode)
// is not implemented at all -- raises explicitly rather than silently
// mishandling it, since upstream's keyword-argument mode needs it.
function FilterFormat(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  S, Out_: string;
  I, ArgIdx: Integer;
  Spec: Char;
begin
  if Length(KwNames) > 0 then
    raise EGingerEvalError.Create('Ginger: "format" with keyword ("%(name)s") arguments is not yet supported');
  S := GingerToDisplayString(Value);
  Out_ := '';
  ArgIdx := 0;
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '%') and (I < Length(S)) then
    begin
      Spec := S[I + 1];
      if Spec = '%' then
      begin
        Out_ := Out_ + '%';
        Inc(I, 2);
        Continue;
      end;
      if ArgIdx > High(Args) then
        raise EGingerEvalError.Create('Ginger: "format" not enough arguments');
      case Spec of
        's', 'r': Out_ := Out_ + GingerToDisplayString(Args[ArgIdx]);
        'd', 'i': Out_ := Out_ + IntToStr(GingerNumAsInt(Args[ArgIdx]));
        'f': Out_ := Out_ + FormatFloat('0.000000', GingerNumAsFloat(Args[ArgIdx]));
      else
        raise EGingerEvalError.CreateFmt('Ginger: "format" unsupported format spec "%%%s"', [Spec]);
      end;
      Inc(ArgIdx);
      Inc(I, 2);
    end
    else
    begin
      Out_ := Out_ + S[I];
      Inc(I);
    end;
  end;
  Result := GingerStr(Out_);
end;

// JSON string-escaping, ground-truthed against htmlsafe_json_dumps: plain
// json.dumps's own escapes (quote/backslash/control chars), PLUS every
// non-ASCII codepoint as \uXXXX (ensure_ascii=True, json.dumps's default --
// Utf8ToUnicodeString's UTF-16 code units are exactly what \uXXXX wants, so
// an astral codepoint's surrogate pair falls out for free), PLUS the extra
// HTML-unsafe-character pass htmlsafe_json_dumps applies on top of plain
// JSON (<, >, &, ' as </>/&/' -- JSON itself doesn't
// require escaping any of these, but rendering raw JSON inside an HTML
// <script> tag does).
function GingerJsonEscapeString(const S: string): string;
const
  BSlash = Chr(92);
var
  WS: UnicodeString;
  I: Integer;
  Code: Word;
begin
  WS := Utf8ToUnicodeString(S);
  Result := '"';
  for I := 1 to Length(WS) do
  begin
    Code := Ord(WS[I]);
    case Code of
      34: Result := Result + BSlash + '"';
      92: Result := Result + BSlash + BSlash;
      8: Result := Result + BSlash + 'b';
      9: Result := Result + BSlash + 't';
      10: Result := Result + BSlash + 'n';
      12: Result := Result + BSlash + 'f';
      13: Result := Result + BSlash + 'r';
      Ord('<'): Result := Result + BSlash + 'u003c';
      Ord('>'): Result := Result + BSlash + 'u003e';
      Ord('&'): Result := Result + BSlash + 'u0026';
      39: Result := Result + BSlash + 'u0027';
    else
      if (Code < 32) or (Code > 126) then
        Result := Result + BSlash + 'u' + LowerCase(IntToHex(Code, 4))
      else
        Result := Result + Chr(Code);
    end;
  end;
  Result := Result + '"';
end;

// Joins pre-rendered JSON member strings the same way json.dumps(indent=N)
// does: each member on its own line, indented by (Depth+1)*Indent spaces,
// the closing bracket back at Depth*Indent -- or, with no indent, Python's
// default compact ", "/": " separators (already baked into each member
// string by the caller for ": ").
function GingerJsonJoin(const Parts: array of string; OpenCh, CloseCh: Char;
  Indent, Depth: Integer): string;
var
  I: Integer;
  Pad, PadInner: string;
begin
  if Length(Parts) = 0 then
  begin
    Result := OpenCh + CloseCh;
    Exit;
  end;
  if Indent > 0 then
  begin
    Pad := StringOfChar(' ', Indent * Depth);
    PadInner := StringOfChar(' ', Indent * (Depth + 1));
    Result := OpenCh + #10;
    for I := 0 to High(Parts) do
    begin
      Result := Result + PadInner + Parts[I];
      if I < High(Parts) then Result := Result + ',';
      Result := Result + #10;
    end;
    Result := Result + Pad + CloseCh;
  end
  else
  begin
    Result := OpenCh;
    for I := 0 to High(Parts) do
    begin
      if I > 0 then Result := Result + ', ';
      Result := Result + Parts[I];
    end;
    Result := Result + CloseCh;
  end;
end;

// Ground-truthed against htmlsafe_json_dumps/do_tojson: list order is
// insertion order, but dict/object order is NOT -- do_tojson merges
// environment.policies["json.dumps_kwargs"], which DEFAULTS to
// {"sort_keys": True} (jinja2.defaults.DEFAULT_POLICIES), onto the
// json.dumps() call, so a dict's keys come out alphabetically sorted
// unless the policy is changed -- confirmed by an actual Jinja render
// ({'b':2,'a':1}|tojson -> '{"a": 1, "b": 2}'), not assumed from
// json.dumps' own (unsorted-by-default) behavior. Ginger has no
// environment-policies mechanism, so this always sorts, matching the
// upstream *default* rather than making the policy itself configurable.
// Undefined has no JSON representation upstream either
// (json.dumps(Undefined()) raises TypeError) -- raises here too, rather
// than inventing a lenient "renders as null/empty" convention the way most
// other filters do for Undefined.
function GingerToJson(const V: TGingerValue; Indent, Depth: Integer): string;
var
  I, J: Integer;
  Parts: array of string;
  Order: array of Integer;
  Tmp: Integer;
begin
  case V.Kind of
    gvUndefined:
      raise EGingerEvalError.Create('Ginger: "tojson" cannot serialize an undefined value');
    gvNone: Result := 'null';
    gvBool: if V.BoolVal then Result := 'true' else Result := 'false';
    gvInt: Result := IntToStr(V.IntVal);
    gvFloat: Result := GingerToDisplayString(V);
    gvString: Result := GingerJsonEscapeString(V.StrVal);
    gvList:
      begin
        SetLength(Parts, Length(V.ListVal));
        for I := 0 to High(V.ListVal) do
          Parts[I] := GingerToJson(V.ListVal[I], Indent, Depth + 1);
        Result := GingerJsonJoin(Parts, '[', ']', Indent, Depth);
      end;
    gvDict:
      begin
        SetLength(Order, Length(V.DictKeys));
        for I := 0 to High(Order) do Order[I] := I;
        for I := 0 to High(Order) - 1 do
          for J := 0 to High(Order) - 1 - I do
            if V.DictKeys[Order[J]] > V.DictKeys[Order[J + 1]] then
            begin
              Tmp := Order[J];
              Order[J] := Order[J + 1];
              Order[J + 1] := Tmp;
            end;
        SetLength(Parts, Length(V.DictKeys));
        for I := 0 to High(Order) do
          Parts[I] := GingerJsonEscapeString(V.DictKeys[Order[I]]) + ': ' +
            GingerToJson(V.DictVals[Order[I]], Indent, Depth + 1);
        Result := GingerJsonJoin(Parts, '{', '}', Indent, Depth);
      end;
  else
    raise EGingerEvalError.Create('Ginger: "tojson" cannot serialize this value');
  end;
end;

// Eval-ctx (needs Autoescape, ADR-0022 precedent) purely to decide whether
// the result is marked Safe -- ground-truthed: do_tojson always wraps its
// result in Markup regardless of eval_ctx.autoescape in upstream's own
// source (pass_eval_context + unconditional "return htmlsafe_json_dumps")
// -- but Ginger's "{{ output }}" only skips escaping a Safe value when
// Autoescape is already on, so marking it Safe when Autoescape is off would
// have no effect either way; Autoescape still gates it explicitly here to
// keep the "Safe is meaningless outside autoescape" invariant the rest of
// this codebase already relies on (ADR-0021).
function FilterToJson(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean): TGingerValue;
var
  Bound: TGingerValueArray;
  Indent: Integer;
  S: string;
begin
  Bound := GingerBindFilterArgs('tojson', Args, KwNames, KwValues, ['indent'], [GingerUndefined]);
  if GingerArgAbsent(Bound[0]) then Indent := 0
  else Indent := GingerNumAsInt(Bound[0]);
  S := GingerToJson(Value, Indent, 0);
  if Autoescape then Result := GingerSafeStr(S) else Result := GingerStr(S);
end;

// UTF-8-byte-wise percent-encoding (ADR-0025's existing byte-level
// convention for autoescape's own GingerEscapeHtml) -- operating on raw
// UTF-8 bytes naturally reproduces url_quote's own charset='utf-8'
// behavior (e.g. a Cyrillic character becomes %D0%BF, its own two UTF-8
// bytes each percent-encoded) without decoding codepoints first.
function GingerUrlQuote(const S: string; ForQs: Boolean): string;
var
  I: Integer;
  C: Char;
begin
  Result := '';
  for I := 1 to Length(S) do
  begin
    C := S[I];
    if C in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~'] then
      Result := Result + C
    else if (not ForQs) and (C = '/') then
      Result := Result + C
    else if ForQs and (C = ' ') then
      Result := Result + '+'
    else
      Result := Result + '%' + UpperCase(IntToHex(Ord(C), 2));
  end;
end;

// Ground-truthed against do_urlencode: a plain string is quoted directly
// (keeping "/" unescaped, ForQs=False); a dict or a list of [key, value]
// pairs becomes a "&"-joined query string (both sides percent-encoded with
// "/" escaped and spaces as "+", ForQs=True) -- a plain (non-pair) list
// raises upstream too (tried to unpack a bare item as (k, v)), so Ginger
// raises explicitly rather than silently misreading it.
function FilterUrlEncode(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  S: string;
  I: Integer;
  Pair: TGingerValueArray;
begin
  if Length(Args) > 0 then
    raise EGingerEvalError.Create('Ginger: "urlencode" takes no positional arguments');
  if Value.Kind = gvDict then
  begin
    S := '';
    for I := 0 to High(Value.DictKeys) do
    begin
      if I > 0 then S := S + '&';
      S := S + GingerUrlQuote(Value.DictKeys[I], True) + '=' +
        GingerUrlQuote(GingerToDisplayString(Value.DictVals[I]), True);
    end;
    Exit(GingerStr(S));
  end;
  if Value.Kind = gvList then
  begin
    S := '';
    for I := 0 to High(Value.ListVal) do
    begin
      if (Value.ListVal[I].Kind <> gvList) or (Length(Value.ListVal[I].ListVal) <> 2) then
        raise EGingerEvalError.Create('Ginger: "urlencode" list items must be [key, value] pairs');
      Pair := Value.ListVal[I].ListVal;
      if I > 0 then S := S + '&';
      S := S + GingerUrlQuote(GingerToDisplayString(Pair[0]), True) + '=' +
        GingerUrlQuote(GingerToDisplayString(Pair[1]), True);
    end;
    Exit(GingerStr(S));
  end;
  Result := GingerStr(GingerUrlQuote(GingerToDisplayString(Value), False));
end;

// Eval-ctx (needs Autoescape, same reasoning as "join"/"tojson") -- builds
// key="value" pairs from a dict, skipping a None/Undefined VALUE entirely
// (ground-truthed, not every falsy value -- a value of 0 or "" is kept).
// Rejects a key containing space/"/"/">"/"=" the same way do_xmlattr's
// ValueError does (never silently drop or mangle an attacker-influenced
// key). Both the key and the value go through GingerEscapeHtml.
function FilterXmlAttr(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean): TGingerValue;
var
  Bound: TGingerValueArray;
  Autospace: Boolean;
  S, Key: string;
  I: Integer;
begin
  Bound := GingerBindFilterArgs('xmlattr', Args, KwNames, KwValues, ['autospace'], [GingerBool(True)]);
  Autospace := GingerIsTruthy(Bound[0]);
  if Value.Kind <> gvDict then
    raise EGingerEvalError.Create('Ginger: "xmlattr" requires a dict');
  S := '';
  for I := 0 to High(Value.DictKeys) do
  begin
    if Value.DictVals[I].Kind in [gvNone, gvUndefined] then Continue;
    Key := Value.DictKeys[I];
    if (Pos(' ', Key) > 0) or (Pos('/', Key) > 0) or (Pos('>', Key) > 0) or (Pos('=', Key) > 0) then
      raise EGingerEvalError.CreateFmt('Ginger: invalid character in attribute name: "%s"', [Key]);
    if S <> '' then S := S + ' ';
    // Value, not Key, can arrive as an already-Safe string (e.g. a value
    // that passed through |escape earlier) -- escaping it again here would
    // double-escape, unlike upstream's idempotent markupsafe escape(). Same
    // Safe-aware check as FilterEscape.
    if (Value.DictVals[I].Kind = gvString) and Value.DictVals[I].Safe then
      S := S + GingerEscapeHtml(Key).StrVal + '="' + Value.DictVals[I].StrVal + '"'
    else
      S := S + GingerEscapeHtml(Key).StrVal + '="' +
        GingerEscapeHtml(GingerToDisplayString(Value.DictVals[I])).StrVal + '"';
  end;
  if Autospace and (S <> '') then S := ' ' + S;
  if Autoescape then Result := GingerSafeStr(S) else Result := GingerStr(S);
end;

// Ground-truthed against Markup.striptags: strips every "<...>" tag
// (unclosed tags/comments are NOT special-cased here, unlike upstream's
// own "<!--...-->"-aware scan -- a documented, accepted gap, since a plain
// "<" without a matching ">" is a rare input) and collapses any run of
// whitespace to a single space, trimming the ends. Upstream also HTML-
// unescapes entities afterwards (Markup.unescape()) -- not implemented
// here, another accepted gap; the result is always plain (never Safe),
// matching striptags's own "-> str" return type.
function FilterStripTags(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  S, Stripped, Out_: string;
  I: Integer;
  InTag, LastWasSpace: Boolean;
  C: Char;
begin
  if (Length(Args) > 0) or (Length(KwNames) > 0) then
    raise EGingerEvalError.Create('Ginger: "striptags" takes no arguments');
  S := GingerToDisplayString(Value);
  Stripped := '';
  InTag := False;
  for I := 1 to Length(S) do
  begin
    C := S[I];
    if InTag then
    begin
      if C = '>' then InTag := False;
    end
    else if C = '<' then InTag := True
    else Stripped := Stripped + C;
  end;
  Out_ := '';
  LastWasSpace := True;
  for I := 1 to Length(Stripped) do
  begin
    C := Stripped[I];
    if C in [' ', #9, #10, #13, #12] then
    begin
      if not LastWasSpace then
      begin
        Out_ := Out_ + ' ';
        LastWasSpace := True;
      end;
    end
    else
    begin
      Out_ := Out_ + C;
      LastWasSpace := False;
    end;
  end;
  if (Length(Out_) > 0) and (Out_[Length(Out_)] = ' ') then
    SetLength(Out_, Length(Out_) - 1);
  Result := GingerStr(Out_);
end;

// ADR-0047 (filters-parity group F): a greedy word-wrap, not a port of
// Python's textwrap.wrap. Splits on existing newlines first (each line
// wrapped separately, matching do_wordwrap's own per-paragraph split),
// then greedily packs whitespace-separated words into lines no longer
// than Width, breaking a single over-long word at the width boundary
// when BreakLongWords is set. Documented, accepted gap: textwrap's own
// hyphen-breaking (break_on_hyphens) is not implemented at all -- a
// hyphenated compound word is always treated as one unbreakable unit,
// which can make a line exceed Width when BreakLongWords is off and a
// hyphenated word alone is longer than Width (textwrap would instead
// split it at the hyphen in that case).
function GingerWrapParagraph(const Line: string; Width: Integer;
  BreakLongWords: Boolean; const WrapString: string): string;
var
  Words: array of string;
  WordCount: Integer;
  I, Start: Integer;
  CurLine, Word, Chunk: string;
  OutLines: array of string;

  procedure FlushLine;
  begin
    if CurLine <> '' then
    begin
      SetLength(OutLines, Length(OutLines) + 1);
      OutLines[High(OutLines)] := CurLine;
      CurLine := '';
    end;
  end;

begin
  WordCount := 0;
  SetLength(Words, 0);
  I := 1;
  while I <= Length(Line) do
  begin
    while (I <= Length(Line)) and (Line[I] = ' ') do Inc(I);
    Start := I;
    while (I <= Length(Line)) and (Line[I] <> ' ') do Inc(I);
    if I > Start then
    begin
      SetLength(Words, WordCount + 1);
      Words[WordCount] := Copy(Line, Start, I - Start);
      Inc(WordCount);
    end;
  end;

  CurLine := '';
  for I := 0 to WordCount - 1 do
  begin
    Word := Words[I];
    while BreakLongWords and (Length(Word) > Width) do
    begin
      if CurLine <> '' then FlushLine;
      Chunk := Copy(Word, 1, Width);
      Word := Copy(Word, Width + 1, Length(Word) - Width);
      SetLength(OutLines, Length(OutLines) + 1);
      OutLines[High(OutLines)] := Chunk;
    end;
    if CurLine = '' then
      CurLine := Word
    else if Length(CurLine) + 1 + Length(Word) <= Width then
      CurLine := CurLine + ' ' + Word
    else
    begin
      FlushLine;
      CurLine := Word;
    end;
  end;
  FlushLine;

  Result := '';
  for I := 0 to High(OutLines) do
  begin
    if I > 0 then Result := Result + WrapString;
    Result := Result + OutLines[I];
  end;
end;

function FilterWordwrap(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: TGingerValueArray;
  Width: Integer;
  BreakLongWords: Boolean;
  WrapString: string;
  S: string;
  Lines: TGingerCharArray;
  I: Integer;
  Out_: string;
begin
  Bound := GingerBindFilterArgs('wordwrap', Args, KwNames, KwValues,
    ['width', 'break_long_words', 'wrapstring', 'break_on_hyphens'],
    [GingerInt(79), GingerBool(True), GingerUndefined, GingerBool(True)]);
  Width := GingerNumAsInt(Bound[0]);
  BreakLongWords := GingerIsTruthy(Bound[1]);
  if GingerArgAbsent(Bound[2]) then WrapString := #10
  else WrapString := GingerToDisplayString(Bound[2]);
  S := GingerToDisplayString(Value);
  Lines := GingerSplitOnChar(S, #10);
  Out_ := '';
  for I := 0 to High(Lines) do
  begin
    if I > 0 then Out_ := Out_ + WrapString;
    Out_ := Out_ + GingerWrapParagraph(Lines[I], Width, BreakLongWords, WrapString);
  end;
  Result := GingerStr(Out_);
end;

// ADR-0047: a documented subset of do_urlize/jinja2.utils.urlize, not a
// port of its regex machinery. Ground-truthed against a real Jinja
// render for the three recognized forms (http(s)://, www., a plain or
// mailto: email address) and the default rel="noopener" policy (always
// merged in upstream even with no explicit "rel"/"nofollow" argument --
// Ginger has no environment-policies mechanism, so this is hardcoded
// rather than configurable). Accepted, documented gaps vs. upstream:
// no IP-address validation, no "balance parentheses by moving tail
// characters back into the URL" refinement (3.0's own addition), no
// extra_schemes support, and the email-address pattern is a simplified
// "localpart@domain.tld"-shaped check, not RFC 5322.
function GingerLooksLikeEmail(const S: string): Boolean;
var
  AtPos, DotPos, I: Integer;
begin
  Result := False;
  AtPos := Pos('@', S);
  if (AtPos <= 1) or (AtPos = Length(S)) then Exit;
  for I := 1 to AtPos - 1 do
    if S[I] in [' ', '<', '>', '(', ')', ':'] then Exit;
  DotPos := Pos('.', Copy(S, AtPos + 1, Length(S) - AtPos));
  if DotPos <= 0 then Exit;
  for I := AtPos + 1 to Length(S) do
    if S[I] in [' ', '<', '>', '(', ')', ':', '@'] then Exit;
  Result := True;
end;

function FilterUrlize(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray;
  Autoescape: Boolean; const Locale: string; TitlecaseWords: Boolean): TGingerValue;
var
  Bound: TGingerValueArray;
  TrimLimit: Integer;
  HasTrimLimit: Boolean;
  Nofollow: Boolean;
  Target: string;
  HasTarget: Boolean;
  Rel: string;
  RelAttr, TargetAttr: string;
  S: string;
  Words: array of string;
  WordCount, I, Start: Integer;
  Word, Head, Tail, Middle, Trimmed: string;

  function TrimUrlText(const U: string): string;
  begin
    if HasTrimLimit and (Length(U) > TrimLimit) then
      Result := Copy(U, 1, TrimLimit) + '...'
    else
      Result := U;
  end;

begin
  Bound := GingerBindFilterArgs('urlize', Args, KwNames, KwValues,
    ['trim_url_limit', 'nofollow', 'target', 'rel', 'extra_schemes'],
    [GingerUndefined, GingerBool(False), GingerUndefined, GingerUndefined, GingerUndefined]);
  HasTrimLimit := not GingerArgAbsent(Bound[0]);
  if HasTrimLimit then TrimLimit := GingerNumAsInt(Bound[0]) else TrimLimit := 0;
  Nofollow := GingerIsTruthy(Bound[1]);
  HasTarget := not GingerArgAbsent(Bound[2]);
  if HasTarget then Target := GingerToDisplayString(Bound[2]) else Target := '';

  Rel := 'noopener';
  if not GingerArgAbsent(Bound[3]) then
    Rel := Rel + ' ' + GingerToDisplayString(Bound[3]);
  if Nofollow then Rel := Rel + ' nofollow';
  RelAttr := ' rel="' + Rel + '"';
  if HasTarget then TargetAttr := ' target="' + Target + '"' else TargetAttr := '';

  S := GingerEscapeHtml(GingerToDisplayString(Value)).StrVal;

  WordCount := 0;
  SetLength(Words, 0);
  I := 1;
  while I <= Length(S) do
  begin
    Start := I;
    if S[I] = ' ' then
    begin
      while (I <= Length(S)) and (S[I] = ' ') do Inc(I);
    end
    else
      while (I <= Length(S)) and (S[I] <> ' ') do Inc(I);
    SetLength(Words, WordCount + 1);
    Words[WordCount] := Copy(S, Start, I - Start);
    Inc(WordCount);
  end;

  Result := GingerStr('');
  S := '';
  for I := 0 to WordCount - 1 do
  begin
    Word := Words[I];
    Head := '';
    Tail := '';
    Middle := Word;
    while (Middle <> '') and (Middle[1] in ['(', '<']) do
    begin
      Head := Head + Middle[1];
      Middle := Copy(Middle, 2, Length(Middle) - 1);
    end;
    while (Middle <> '') and (Middle[Length(Middle)] in [')', '>', '.', ',']) do
    begin
      Tail := Middle[Length(Middle)] + Tail;
      Middle := Copy(Middle, 1, Length(Middle) - 1);
    end;

    if (Pos('http://', Middle) = 1) or (Pos('https://', Middle) = 1) then
      Middle := '<a href="' + Middle + '"' + RelAttr + TargetAttr + '>' +
        TrimUrlText(Middle) + '</a>'
    else if Pos('www.', Middle) = 1 then
      Middle := '<a href="https://' + Middle + '"' + RelAttr + TargetAttr + '>' +
        TrimUrlText(Middle) + '</a>'
    else if (Pos('mailto:', Middle) = 1) and GingerLooksLikeEmail(Copy(Middle, 8, Length(Middle) - 7)) then
    begin
      Trimmed := Copy(Middle, 8, Length(Middle) - 7);
      Middle := '<a href="' + Middle + '">' + Trimmed + '</a>';
    end
    else if (Pos('@', Middle) > 0) and (Pos('www.', Middle) <> 1) and
            (Pos(':', Middle) = 0) and GingerLooksLikeEmail(Middle) then
      Middle := '<a href="mailto:' + Middle + '">' + Middle + '</a>';

    S := S + Head + Middle + Tail;
  end;

  if Autoescape then Result := GingerSafeStr(S) else Result := GingerStr(S);
end;

// ADR-0047: do_pprint is a one-line wrapper over Python's pformat(), whose
// two real behaviors vs. plain repr() are reproduced here -- dict keys
// come out alphabetically sorted (pformat's default sort_dicts=True),
// recursively at every nesting level, confirmed by an actual Jinja
// render. The other half of pformat's behavior -- wrapping output across
// multiple lines once it exceeds pformat's default 80-column width -- is
// a documented, accepted gap: GingerPprintRepr always emits a single
// line, however long, since Ginger has no existing multi-line/indented
// repr machinery to extend and no ground-truthed test here depends on
// the line-wrapping specifically (only the key-sort difference, which
// *is* pinned).
function GingerPprintRepr(const V: TGingerValue): string;
var
  I, J, Tmp: Integer;
  Parts: string;
  Order: array of Integer;
begin
  case V.Kind of
    gvString: Result := '''' + V.StrVal + '''';
    gvList:
      begin
        Parts := '';
        for I := 0 to High(V.ListVal) do
        begin
          if I > 0 then Parts := Parts + ', ';
          Parts := Parts + GingerPprintRepr(V.ListVal[I]);
        end;
        Result := '[' + Parts + ']';
      end;
    gvDict:
      begin
        SetLength(Order, Length(V.DictKeys));
        for I := 0 to High(Order) do Order[I] := I;
        for I := 0 to High(Order) - 1 do
          for J := 0 to High(Order) - 1 - I do
            if V.DictKeys[Order[J]] > V.DictKeys[Order[J + 1]] then
            begin
              Tmp := Order[J];
              Order[J] := Order[J + 1];
              Order[J + 1] := Tmp;
            end;
        Parts := '';
        for I := 0 to High(Order) do
        begin
          if I > 0 then Parts := Parts + ', ';
          Parts := Parts + '''' + V.DictKeys[Order[I]] + ''': ' +
            GingerPprintRepr(V.DictVals[Order[I]]);
        end;
        Result := '{' + Parts + '}';
      end;
  else
    Result := GingerToDisplayString(V);
  end;
end;

function FilterPprint(const Value: TGingerValue; const Args: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  GingerBindFilterArgs('pprint', Args, KwNames, KwValues, [], []);
  Result := GingerStr(GingerPprintRepr(Value));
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

// ADR-0040: ground-truthed against real Jinja -- even/odd/divisibleby use
// plain `%`, so they work on any number (int/float/bool), not just gvInt
// (e.g. "4.0 is even" is True upstream); a non-number raises, matching
// upstream's TypeError on "'x' is even".
function RequireNumberForModTest(const Value: TGingerValue; const TestName: string): TGingerValue;
begin
  if not (Value.Kind in [gvInt, gvFloat, gvBool]) then
    raise EGingerEvalError.Create('Ginger: "' + TestName + '" requires a number');
  Result := Value;
end;

// Exact Int64 arithmetic when both operands are int/bool (avoids losing
// precision above 2^53 by routing through Double, the way PyMod would) --
// only floats (where PyMod's rounding is unavoidable anyway) go through it.
// "Target" lets "odd" ask for "A % 2 == 1" directly (ground-truthed:
// upstream's test_odd is literally "value % 2 == 1", NOT "not even" --
// they agree for every int, but "3.5 is odd" is False upstream, same as
// "3.5 is even", because 3.5 % 2 == 1.5, neither 0 nor 1).
function ModEquals(const A, B: TGingerValue; Target: Integer): Boolean;
var
  AI, BI: Int64;
begin
  // Ground-truthed: "9 is divisibleby 0" (and the float-operand forms)
  // raise ZeroDivisionError upstream -- checked once, before dispatching
  // to either arithmetic path. Left to FPC's own zero-divide behavior
  // this would still raise (EZeroDivide/EDivByZero, confirmed by
  // mutation testing), but as the wrong exception class -- callers
  // expect EGingerEvalError, same contract every other "is"/filter
  // error in this unit already follows.
  if GingerNumAsFloat(B) = 0 then
    raise EGingerEvalError.Create('Ginger: integer division or modulo by zero');
  if (A.Kind in [gvInt, gvBool]) and (B.Kind in [gvInt, gvBool]) then
  begin
    if A.Kind = gvInt then AI := A.IntVal else AI := Ord(A.BoolVal);
    if B.Kind = gvInt then BI := B.IntVal else BI := Ord(B.BoolVal);
    Exit(PyModInt(AI, BI) = Target);
  end;
  Result := PyMod(GingerNumAsFloat(A), GingerNumAsFloat(B)) = Target;
end;

function TestEven(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := ModEquals(RequireNumberForModTest(Value, 'even'), GingerInt(2), 0);
end;

function TestOdd(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := ModEquals(RequireNumberForModTest(Value, 'odd'), GingerInt(2), 1);
end;

function TestDivisibleBy(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  if Length(Args) < 1 then
    raise EGingerEvalError.Create('Ginger: "divisibleby" requires one argument');
  Result := ModEquals(RequireNumberForModTest(Value, 'divisibleby'),
    RequireNumberForModTest(Args[0], 'divisibleby'), 0);
end;

function TestBoolean(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind = gvBool;
end;

function TestFalseValue(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := (Value.Kind = gvBool) and not Value.BoolVal;
end;

function TestTrueValue(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := (Value.Kind = gvBool) and Value.BoolVal;
end;

function TestInteger(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind = gvInt;
end;

function TestFloatValue(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind = gvFloat;
end;

function TestNumber(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind in [gvInt, gvFloat, gvBool];
end;

function TestStringValue(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind = gvString;
end;

// ADR-0040: a gvNamespace is deliberately NOT a mapping -- ground-truthed
// already in ADR-0039 (Namespace has no Mapping base at all).
function TestMapping(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind = gvDict;
end;

// ADR-0040: ground-truthed -- upstream's default Undefined defines
// __call__ (raising when actually called, same shape as __getitem__
// above), so "is callable" is True for it too.
function TestCallableValue(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind in [gvCallable, gvUndefined];
end;

function TestEscaped(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Safe;
end;

// ADR-0040: ground-truthed -- upstream's default Undefined defines
// __len__ (0) and a (raising-when-called, but present) __getitem__, so
// test_sequence's attribute-only probe passes for it too; gvNone/plain
// numbers are not sequences.
function TestSequence(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind in [gvString, gvList, gvDict, gvUndefined];
end;

// ADR-0040: ground-truthed -- default Undefined's __iter__ yields nothing
// rather than raising, so it IS iterable; gvNone is not.
function TestIterable(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  Result := Value.Kind in [gvString, gvList, gvDict, gvUndefined];
end;

// ADR-0040: "is lower"/"is upper" mean Python's str.islower()/.isupper() --
// true only when every CASED character already has that case AND at
// least one cased character exists ("123" is lower -> False, ground-
// truthed). Reusing Utf8UpperCase/Utf8LowerCase (no new per-character
// cased-letter check needed): a string already in the target case maps
// to itself, and "has at least one cased character" is equivalent to
// "mapping to the OTHER case would actually change it".
function TestLower(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
var
  S: string;
begin
  S := GingerToDisplayString(Value);
  Result := (Utf8LowerCase(S) = S) and (Utf8UpperCase(S) <> S);
end;

function TestUpper(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
var
  S: string;
begin
  S := GingerToDisplayString(Value);
  Result := (Utf8UpperCase(S) = S) and (Utf8LowerCase(S) <> S);
end;

// ADR-0040: real object identity for namespace (ADR-0039's one genuine
// reference kind). For every other kind Ginger has no stable identity to
// compare (ints/strings/lists are copied by value, and even CPython's
// own small-int/short-string caching that "sameas" normally exploits is
// an implementation detail, not a language guarantee), so this falls
// back to SAME-KIND value equality -- documented deviation. The kind
// check (not just GingerValuesEqual) is load-bearing: GingerValuesEqual
// cross-compares numerically (int/float/bool), which would make
// "0 is sameas false" True -- ground-truthed as False upstream, the
// canonical point of this test ("foo.attr is sameas false" exists
// precisely to tell False apart from 0).
function TestSameAs(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  if Length(Args) < 1 then
    raise EGingerEvalError.Create('Ginger: "sameas" requires one argument');
  if (Value.Kind = gvNamespace) and (Args[0].Kind = gvNamespace) then
    Exit(Value.NamespaceVal = Args[0].NamespaceVal);
  if Value.Kind <> Args[0].Kind then Exit(False);
  Result := GingerValuesEqual(Value, Args[0]);
end;

function TestFilterExists(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
var
  F: TGingerFilterFunc;
  EF: TGingerEvalCtxFilterFunc;
  EAF: TGingerEnvAwareFilterFunc;
begin
  Result := (Value.Kind = gvString) and
    (GingerLookupFilter(Value.StrVal, F) or GingerLookupEvalCtxFilter(Value.StrVal, EF) or
     GingerLookupEnvAwareFilter(Value.StrVal, EAF));
end;

function TestTestExists(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
var
  TF: TGingerTestFunc;
begin
  Result := (Value.Kind = gvString) and GingerLookupTest(Value.StrVal, TF);
end;

// eq/ne/gt/ge/lt/le -- share GingerValuesEqual/GingerCompareOrder with the
// "<"/">"/"=="/"!=" binary operators (ADR-0040), so "is eq"/"==" never
// diverges from "==" itself.
function TestEq(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  if Length(Args) < 1 then
    raise EGingerEvalError.Create('Ginger: "eq" requires one argument');
  Result := GingerValuesEqual(Value, Args[0]);
end;

function TestNe(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  if Length(Args) < 1 then
    raise EGingerEvalError.Create('Ginger: "ne" requires one argument');
  Result := not GingerValuesEqual(Value, Args[0]);
end;

function TestGt(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  if Length(Args) < 1 then
    raise EGingerEvalError.Create('Ginger: "gt" requires one argument');
  Result := GingerCompareOrder('gt', Value, Args[0]);
end;

function TestGe(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  if Length(Args) < 1 then
    raise EGingerEvalError.Create('Ginger: "ge" requires one argument');
  Result := GingerCompareOrder('gte', Value, Args[0]);
end;

function TestLt(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  if Length(Args) < 1 then
    raise EGingerEvalError.Create('Ginger: "lt" requires one argument');
  Result := GingerCompareOrder('lt', Value, Args[0]);
end;

function TestLe(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  if Length(Args) < 1 then
    raise EGingerEvalError.Create('Ginger: "le" requires one argument');
  Result := GingerCompareOrder('lte', Value, Args[0]);
end;

function TestIn(const Value: TGingerValue; const Args: TGingerValueArray): Boolean;
begin
  if Length(Args) < 1 then
    raise EGingerEvalError.Create('Ginger: "in" requires one argument');
  Result := GingerValueIn(Value, Args[0]);
end;

var
  BuiltinsRegistered: Boolean = False;

procedure GingerRegisterBuiltins;
begin
  if BuiltinsRegistered then Exit;
  BuiltinsRegistered := True;
  GingerRegisterEvalCtxFilter('upper', @FilterUpper);
  GingerRegisterEvalCtxFilter('lower', @FilterLower);
  GingerRegisterEvalCtxFilter('capitalize', @FilterCapitalize);
  GingerRegisterEvalCtxFilter('title', @FilterTitle);
  GingerRegisterFilter('default', @FilterDefault);
  GingerRegisterFilter('d', @FilterDefault);
  GingerRegisterFilter('length', @FilterLength);
  GingerRegisterFilter('count', @FilterLength);
  GingerRegisterFilter('first', @FilterFirst);
  GingerRegisterFilter('last', @FilterLast);
  GingerRegisterEvalCtxFilter('join', @FilterJoin);
  GingerRegisterFilter('safe', @FilterSafe);
  GingerRegisterFilter('escape', @FilterEscape);
  GingerRegisterFilter('e', @FilterEscape);
  GingerRegisterFilter('abs', @FilterAbs);
  GingerRegisterFilter('int', @FilterInt);
  GingerRegisterFilter('float', @FilterFloat);
  GingerRegisterFilter('string', @FilterString);
  GingerRegisterFilter('trim', @FilterTrim);
  GingerRegisterFilter('center', @FilterCenter);
  GingerRegisterFilter('indent', @FilterIndent);
  GingerRegisterFilter('reverse', @FilterReverse);
  GingerRegisterFilter('list', @FilterList);
  GingerRegisterFilter('forceescape', @FilterForceEscape);
  GingerRegisterFilter('truncate', @FilterTruncate);
  GingerRegisterFilter('filesizeformat', @FilterFileSizeFormat);
  GingerRegisterFilter('wordcount', @FilterWordCount);
  GingerRegisterEvalCtxFilter('replace', @FilterReplace);
  GingerRegisterFilter('sum', @FilterSum);
  GingerRegisterFilter('min', @FilterMin);
  GingerRegisterFilter('max', @FilterMax);
  GingerRegisterFilter('unique', @FilterUnique);
  GingerRegisterFilter('sort', @FilterSort);
  GingerRegisterFilter('dictsort', @FilterDictSort);
  GingerRegisterFilter('batch', @FilterBatch);
  GingerRegisterFilter('slice', @FilterSlice);
  GingerRegisterFilter('random', @FilterRandom);
  GingerRegisterFilter('attr', @FilterAttr);
  GingerRegisterEnvAwareFilter('map', @FilterMap);
  GingerRegisterEnvAwareFilter('select', @FilterSelect);
  GingerRegisterEnvAwareFilter('reject', @FilterReject);
  GingerRegisterEnvAwareFilter('selectattr', @FilterSelectAttr);
  GingerRegisterEnvAwareFilter('rejectattr', @FilterRejectAttr);
  GingerRegisterFilter('groupby', @FilterGroupBy);
  GingerRegisterFilter('round', @FilterRound);
  GingerRegisterFilter('format', @FilterFormat);
  GingerRegisterEvalCtxFilter('tojson', @FilterToJson);
  GingerRegisterFilter('urlencode', @FilterUrlEncode);
  GingerRegisterEvalCtxFilter('xmlattr', @FilterXmlAttr);
  GingerRegisterFilter('striptags', @FilterStripTags);
  GingerRegisterFilter('wordwrap', @FilterWordwrap);
  GingerRegisterEvalCtxFilter('urlize', @FilterUrlize);
  GingerRegisterFilter('pprint', @FilterPprint);

  GingerRegisterTest('defined', @TestDefined);
  GingerRegisterTest('undefined', @TestUndefined);
  GingerRegisterTest('none', @TestNone);
  GingerRegisterTest('even', @TestEven);
  GingerRegisterTest('odd', @TestOdd);
  GingerRegisterTest('divisibleby', @TestDivisibleBy);
  GingerRegisterTest('boolean', @TestBoolean);
  GingerRegisterTest('false', @TestFalseValue);
  GingerRegisterTest('true', @TestTrueValue);
  GingerRegisterTest('integer', @TestInteger);
  GingerRegisterTest('float', @TestFloatValue);
  GingerRegisterTest('number', @TestNumber);
  GingerRegisterTest('string', @TestStringValue);
  GingerRegisterTest('mapping', @TestMapping);
  GingerRegisterTest('callable', @TestCallableValue);
  GingerRegisterTest('escaped', @TestEscaped);
  GingerRegisterTest('sequence', @TestSequence);
  GingerRegisterTest('iterable', @TestIterable);
  GingerRegisterTest('lower', @TestLower);
  GingerRegisterTest('upper', @TestUpper);
  GingerRegisterTest('sameas', @TestSameAs);
  GingerRegisterTest('filter', @TestFilterExists);
  GingerRegisterTest('test', @TestTestExists);
  GingerRegisterTest('eq', @TestEq);
  GingerRegisterTest('equalto', @TestEq);
  GingerRegisterTest('ne', @TestNe);
  GingerRegisterTest('gt', @TestGt);
  GingerRegisterTest('greaterthan', @TestGt);
  GingerRegisterTest('ge', @TestGe);
  GingerRegisterTest('lt', @TestLt);
  GingerRegisterTest('lessthan', @TestLt);
  GingerRegisterTest('le', @TestLe);
  GingerRegisterTest('in', @TestIn);
  // ADR-0040: the symbol aliases from upstream's TESTS dict -- ground-
  // truthed that select()/selectattr() look tests up by these names too
  // ("[1,2,3,4]|select('>', 2)|list" -> [3, 4]), not just "compiler-
  // internal" comparison operators as first assumed.
  GingerRegisterTest('==', @TestEq);
  GingerRegisterTest('!=', @TestNe);
  GingerRegisterTest('>', @TestGt);
  GingerRegisterTest('>=', @TestGe);
  GingerRegisterTest('<', @TestLt);
  GingerRegisterTest('<=', @TestLe);
end;

end.
