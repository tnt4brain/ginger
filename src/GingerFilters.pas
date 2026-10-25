unit GingerFilters;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerValue, GingerUtf8;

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

procedure GingerRegisterFilter(const Name: string; Func: TGingerFilterFunc);
function GingerLookupFilter(const Name: string; out Func: TGingerFilterFunc): Boolean;

procedure GingerRegisterEvalCtxFilter(const Name: string; Func: TGingerEvalCtxFilterFunc);
function GingerLookupEvalCtxFilter(const Name: string; out Func: TGingerEvalCtxFilterFunc): Boolean;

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

var
  Filters: array of TFilterEntry;
  EvalCtxFilters: array of TEvalCtxFilterEntry;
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

  GingerRegisterTest('defined', @TestDefined);
  GingerRegisterTest('undefined', @TestUndefined);
  GingerRegisterTest('none', @TestNone);
  GingerRegisterTest('even', @TestEven);
  GingerRegisterTest('odd', @TestOdd);
end;

end.
