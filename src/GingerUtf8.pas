{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerUtf8;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TGingerCharArray = array of string;

// Splits a UTF-8 string into its codepoints, one array element per
// codepoint, each holding that codepoint's own UTF-8 bytes. A byte that
// isn't part of a valid UTF-8 sequence is passed through as its own
// one-byte element rather than raising or being dropped.
function Utf8SplitChars(const S: string): TGingerCharArray;

// Number of codepoints, counting each invalid byte as one.
function Utf8Length(const S: string): Integer;

// 1-based codepoint access; returns the codepoint's own UTF-8 bytes.
// Index is assumed already in range [1, Utf8Length(S)].
function Utf8CharAt(const S: string; Index: Integer): string;

function Utf8ToUnicodeString(const S: string): UnicodeString;
function UnicodeStringToUtf8(const W: UnicodeString): string;

// Encodes one Unicode codepoint as UTF-8 and appends it to S -- used by
// GingerExprLexer's "\xHH"/"\uXXXX"/"\UXXXXXXXX" string-literal escapes,
// since those need any codepoint up to $10FFFF, not just the BMP a
// single WideChar can hold.
procedure AppendUtf8Codepoint(var S: string; Cp: Cardinal);

// Unicode-aware case mapping (via FPC's own unicodedata unit, part of
// the RTL - not a Lazarus/LazUtils dependency). Simple 1:1 code-point
// mapping for most of Unicode, but ADR-0030 closes the three
// unconditional (locale-independent) SpecialCasing gaps ADR-0026/
// ADR-0029 had documented as deviations: German "ß" now expands to
// "SS" under |upper ('Ss' under |capitalize, its own distinct form);
// Greek final sigma (Σ -> ς vs σ) is now context-sensitive under
// |lower; and Turkish dotted "İ" now expands to "i" + a combining dot
// above under |lower outside Ctx.Locale = 'tr'/'az' (ADR-0027), where
// the plain 'i' answer it already had was correct and is left alone.
// Plain ASCII "I"/"i"/"ı" remain locale-gated behind Ctx.Locale
// exactly as before - that pair genuinely has no single
// locale-independent answer at all, unlike the three fixed here.
//
// Locale is a deliberate Ginger-only extension (ADR-0027) with no
// upstream Jinja equivalent. '' (the default) is the locale-independent
// mapping above; 'tr'/'TR' additionally applies the two Turkish
// SpecialCasing exceptions for plain ASCII I/i (Unicode's own default
// mapping is not locale-specific, so these need their own override):
// 'I' lowers to 'ı' (U+0131) instead of 'i', and 'i' uppers to 'İ'
// (U+0130) instead of 'I'. Any other Locale value behaves like ''.
function Utf8UpperCase(const S: string; const Locale: string = ''): string;
function Utf8LowerCase(const S: string; const Locale: string = ''): string;

// ADR-0029: |capitalize's first-character case mapping. Matches
// upstream's str.capitalize() exactly, including the one place it
// genuinely differs from plain uppercasing: the true Unicode titlecase
// mapping for the handful of codepoints where it's distinct from
// uppercase (ground-truthed against real Python -- see the ADR for
// why this needed checking rather than assuming .upper() and .title()
// agree). Rest of S is lowercased. Locale is a further Ginger-only
// extension beyond upstream (which has no locale parameter for this
// filter at all), threaded through for the same reason ADR-0027 added
// it to Utf8UpperCase/Utf8LowerCase. ADR-0031:
// NormalizeLocale(Locale) = 'nl' additionally applies Dutch "ij"
// digraph casing at S's own start ("ij"/"Ij"/"iJ"/"IJ" -> "IJ" +
// lowercased rest) -- a DELIBERATE DIVERGENCE from Jinja2 (which has
// no such rule at all), not a parity fix, independent of |title's
// TitlecaseWords flag below.
function Utf8Capitalize(const S: string; const Locale: string = ''): string;

// ADR-0029: |title's per-word case mapping. Matches upstream's
// do_title's _word_beginning_split_re as closely as a byte-level scan
// allows: runs of '-', the ASCII whitespace/control bytes
// IsTitleDelimByte checks, '(', '{', '[', '<'. Python's own \s also
// matches several non-ASCII space codepoints (NBSP U+00A0 among them)
// that this byte-level scan cannot see without decoding every
// codepoint -- a documented limitation, see ADR-0029's Consequences.
// For every token (including delimiter tokens, a no-op
// since they're never letters) uppercases its first codepoint and
// lowercases the rest -- plain uppercase, NOT the titlecase override
// Utf8Capitalize uses, since that's genuinely what upstream's
// item[0].upper() does (confirmed against real Jinja: |title on a
// precomposed digraph gives the full-caps form, not the titlecase
// form -- a real upstream quirk, reproduced here rather than "fixed").
//
// ADR-0031: TitlecaseWords (default False, so every template matches
// upstream byte-for-byte until opted in) is a DELIBERATE DIVERGENCE
// from Jinja2, not a parity fix -- when True, each word is capitalized
// the way Utf8Capitalize capitalizes a whole string (true Unicode
// titlecase for the Latin digraphs and "ss" expansion, Final_Sigma
// context reset at each word's own start). Independent of
// TitlecaseWords: when NormalizeLocale(Locale) = 'nl', the Dutch "ij"
// digraph at a word's start titlecases to "IJ" (both letters capital)
// regardless of this flag -- a *language*-level divergence gated by
// Locale the same way Turkish/Lithuanian casing already is, not by
// this word-level flag (see docs/adr/0031-opt-in-unicode-titlecase.md).
function Utf8Title(const S: string; const Locale: string = ''; TitlecaseWords: Boolean = False): string;

implementation

uses
  UnicodeData;

{ Decodes one codepoint starting at S[Pos] (1-based). Returns the
  codepoint's byte length (1-4), or 1 for an invalid lead/continuation
  byte, which is then treated as a standalone unit. }
function DecodeOne(const S: string; Pos: Integer; out CharLen: Integer): Boolean;
var
  Len, I: Integer;
  B, B1: Byte;
  NeedCont: Integer;
  B1Min, B1Max: Byte; // allowed range for the FIRST continuation byte only
begin
  Len := Length(S);
  B := Byte(S[Pos]);
  if B < $80 then
  begin
    CharLen := 1;
    Exit(True);
  end;

  // Per RFC 3629 Table 3-7: a lead byte alone doesn't determine
  // validity -- the first continuation byte's range depends on it too.
  // Getting this wrong doesn't just accept malformed input: it lets an
  // *overlong* encoding of '<'/'&'/'"' (e.g. $E0 $80 $BC for '<') slip
  // past a byte-level escaper like GingerEscapeHtml untouched, then
  // decode to the real character once something downstream (originally
  // Utf8MapCase, now any Utf8* function) actually parses it -- a
  // caught-before-shipping autoescape bypass, not just a correctness
  // nicety. $C0/$C1, and $F5-$F7, never start a valid sequence at all
  // (the former only produces overlong forms below $80, the latter
  // decodes above Unicode's $10FFFF ceiling), so they're rejected
  // outright rather than via a continuation-byte range.
  B1Min := $80; B1Max := $BF; // default: any continuation byte
  if (B and $E0) = $C0 then
  begin
    if B < $C2 then begin CharLen := 1; Exit(False); end;
    NeedCont := 1;
  end
  else if (B and $F0) = $E0 then
  begin
    NeedCont := 2;
    if B = $E0 then begin B1Min := $A0; B1Max := $BF; end       // reject overlong
    else if B = $ED then begin B1Min := $80; B1Max := $9F; end; // reject encoded surrogates
  end
  else if (B and $F8) = $F0 then
  begin
    if B > $F4 then begin CharLen := 1; Exit(False); end;
    NeedCont := 3;
    if B = $F0 then begin B1Min := $90; B1Max := $BF; end       // reject overlong
    else if B = $F4 then begin B1Min := $80; B1Max := $8F; end; // reject > U+10FFFF
  end
  else
  begin
    CharLen := 1; // lone continuation byte or invalid lead byte
    Exit(False);
  end;

  if Pos + NeedCont > Len then
  begin
    CharLen := 1;
    Exit(False);
  end;
  B1 := Byte(S[Pos + 1]);
  if (B1 < B1Min) or (B1 > B1Max) then
  begin
    CharLen := 1;
    Exit(False);
  end;
  for I := 2 to NeedCont do
    if (Byte(S[Pos + I]) and $C0) <> $80 then
    begin
      CharLen := 1;
      Exit(False);
    end;
  CharLen := NeedCont + 1;
  Result := True;
end;

function Utf8SplitChars(const S: string): TGingerCharArray;
var
  Len, Pos, CharLen, N: Integer;
begin
  Len := Length(S);
  SetLength(Result, Len); // upper bound; trimmed below
  Pos := 1;
  N := 0;
  while Pos <= Len do
  begin
    DecodeOne(S, Pos, CharLen);
    Result[N] := Copy(S, Pos, CharLen);
    Inc(N);
    Inc(Pos, CharLen);
  end;
  SetLength(Result, N);
end;

function Utf8Length(const S: string): Integer;
var
  Len, Pos, CharLen: Integer;
begin
  Len := Length(S);
  Pos := 1;
  Result := 0;
  while Pos <= Len do
  begin
    DecodeOne(S, Pos, CharLen);
    Inc(Pos, CharLen);
    Inc(Result);
  end;
end;

function Utf8CharAt(const S: string; Index: Integer): string;
var
  Len, Pos, CharLen, N: Integer;
begin
  Len := Length(S);
  Pos := 1;
  N := 0;
  while Pos <= Len do
  begin
    DecodeOne(S, Pos, CharLen);
    Inc(N);
    if N = Index then
      Exit(Copy(S, Pos, CharLen));
    Inc(Pos, CharLen);
  end;
  Result := '';
end;

{ Decodes a codepoint's numeric value (not just its byte length);
  used only by the UnicodeString conversions below. An invalid byte
  decodes to its own ordinal value, matching Latin-1. }
function DecodeCodepoint(const S: string; Pos: Integer; out CharLen: Integer): Cardinal;
var
  Ok: Boolean;
  B0: Byte;
begin
  Ok := DecodeOne(S, Pos, CharLen);
  B0 := Byte(S[Pos]);
  if not Ok then
    Exit(B0);
  case CharLen of
    1: Result := B0;
    2: Result := (Cardinal(B0 and $1F) shl 6) or Cardinal(Byte(S[Pos + 1]) and $3F);
    3: Result := (Cardinal(B0 and $0F) shl 12) or (Cardinal(Byte(S[Pos + 1]) and $3F) shl 6)
                 or Cardinal(Byte(S[Pos + 2]) and $3F);
    4: Result := (Cardinal(B0 and $07) shl 18) or (Cardinal(Byte(S[Pos + 1]) and $3F) shl 12)
                 or (Cardinal(Byte(S[Pos + 2]) and $3F) shl 6) or Cardinal(Byte(S[Pos + 3]) and $3F);
  else
    Result := B0;
  end;
end;

procedure AppendUtf8Codepoint(var S: string; Cp: Cardinal);
begin
  if Cp < $80 then
    S := S + Chr(Cp)
  else if Cp < $800 then
    S := S + Chr($C0 or (Cp shr 6)) + Chr($80 or (Cp and $3F))
  else if Cp < $10000 then
    S := S + Chr($E0 or (Cp shr 12)) + Chr($80 or ((Cp shr 6) and $3F)) + Chr($80 or (Cp and $3F))
  else
    S := S + Chr($F0 or (Cp shr 18)) + Chr($80 or ((Cp shr 12) and $3F))
      + Chr($80 or ((Cp shr 6) and $3F)) + Chr($80 or (Cp and $3F));
end;

function Utf8ToUnicodeString(const S: string): UnicodeString;
var
  Len, Pos, CharLen: Integer;
  Cp: Cardinal;
begin
  Result := '';
  Len := Length(S);
  Pos := 1;
  while Pos <= Len do
  begin
    Cp := DecodeCodepoint(S, Pos, CharLen);
    if Cp < $10000 then
      Result := Result + UnicodeChar(Cp)
    else
    begin
      Cp := Cp - $10000;
      Result := Result + UnicodeChar($D800 or (Cp shr 10)) + UnicodeChar($DC00 or (Cp and $3FF));
    end;
    Inc(Pos, CharLen);
  end;
end;

function UnicodeStringToUtf8(const W: UnicodeString): string;
var
  Len, Pos: Integer;
  Cp: Cardinal;
  U0, U1: Word;
begin
  Result := '';
  Len := Length(W);
  Pos := 1;
  while Pos <= Len do
  begin
    U0 := Word(W[Pos]);
    if (U0 >= $D800) and (U0 <= $DBFF) and (Pos < Len) then
    begin
      U1 := Word(W[Pos + 1]);
      if (U1 >= $DC00) and (U1 <= $DFFF) then
      begin
        Cp := $10000 + (Cardinal(U0 - $D800) shl 10) + Cardinal(U1 - $DC00);
        AppendUtf8Codepoint(Result, Cp);
        Inc(Pos, 2);
        Continue;
      end;
    end;
    AppendUtf8Codepoint(Result, U0);
    Inc(Pos);
  end;
end;

type
  TUnicodeCaseFunc = function(const AString: UnicodeString; const AIgnoreInvalidSequence: Boolean;
    out AResultString: UnicodeString): Integer;

{ Turkish/Azeri SpecialCasing exceptions (ADR-0027), read directly from
  Unicode's SpecialCasing.txt ("tr" and "az" conditions are identical):
  plain ASCII 'I'/'i' case to 'ı'/'İ' instead of Unicode's
  locale-independent default 'i'/'I'. unicodedata.UnicodeToUpper/
  UnicodeToLower have no locale parameter at all, so this is applied
  as a pre-substitution on the decoded run, before CaseFunc runs: 'İ'
  is already uppercase and 'ı' already lowercase, so CaseFunc leaves
  either alone afterwards.

  Uppercasing is a straight 1:1 substitution: every 'i' (U+0069) becomes
  'İ' (U+0130); unconditional, per SpecialCasing.txt's plain "tr" (no
  extra condition) on that line.

  Lowercasing is context-sensitive on 'I' (U+0049), so this returns a
  new string rather than substituting in place -- the two rules
  together can change the string's length:
  - "I" immediately followed by a combining dot above (U+0307) lowers
    to plain 'i' with that U+0307 *deleted*, not 'ı' -- SpecialCasing.txt's
    "Not_Before_Dot" condition on 0049->0131 means the ı-mapping
    specifically does NOT apply here, so 0049 falls through to its
    unconditional default ('i'), and 0307's own "After_I" condition
    deletes it separately. Two codepoints become one.
  - Any other "I" (not immediately before a combining dot above) lowers
    to 'ı' (U+0131), the Not_Before_Dot case.
  Every other codepoint, including plain 'i', 'İ' and 'ı' themselves,
  and a combining dot above that doesn't immediately follow an "I", is
  passed through unchanged by this function (CaseFunc still runs on
  the result afterward and handles ordinary casing for everything this
  function didn't touch). }
function ApplyTurkishCasingException(const W: UnicodeString; ToUpper: Boolean): UnicodeString;
var
  I: Integer;
begin
  Result := '';
  if ToUpper then
  begin
    for I := 1 to Length(W) do
      if W[I] = WideChar($0069) then
        Result := Result + WideChar($0130) // 'i' -> 'İ'
      else
        Result := Result + W[I];
    Exit;
  end;
  I := 1;
  while I <= Length(W) do
  begin
    if (W[I] = WideChar($0049)) and (I < Length(W)) and (W[I + 1] = WideChar($0307)) then
    begin
      Result := Result + WideChar($0069); // 'I' + combining dot above -> plain 'i', dot deleted
      Inc(I, 2);
    end
    else
    begin
      if W[I] = WideChar($0049) then
        Result := Result + WideChar($0131) // 'I' (not before a dot) -> 'ı'
      else
        Result := Result + W[I];
      Inc(I);
    end;
  end;
end;

{ True for a combining mark whose canonical combining class is 230
  (Above), read from unicodedata's own per-codepoint table (TUC_Prop.CCC)
  rather than a hardcoded accent list -- so this covers every accent
  with that class, not just the common ones a test happens to try. }
function IsAboveCombiningMark(C: WideChar): Boolean;
begin
  Result := GetProps(Cardinal(Ord(C)))^.CCC = 230;
end;

{ The practical core of Unicode's Soft_Dotted property (PropList.txt
  has ~30 entries, mostly mathematical/phonetic/subscript letters no
  Lithuanian text uses) -- just the three base letters ADR-0027's
  Lithuanian rules themselves are defined over: plain i/j and i-ogonek.
  See the ADR's Consequences for what this deliberately doesn't cover. }
function IsSoftDottedBase(C: WideChar): Boolean;
begin
  Result := (C = WideChar($0069)) or (C = WideChar($006A)) or (C = WideChar($012F));
end;

{ Lithuanian SpecialCasing exceptions (ADR-0027), read from
  SpecialCasing.txt's "lt" lines: lowercasing I/J/Į (capital i, j,
  i-ogonek) immediately followed by a combining mark of class Above
  inserts an explicit combining dot above before that mark, so the
  dot isn't visually lost under the accent ("More_Above" condition);
  Ì/Í/Ĩ (precomposed capital I with grave/acute/tilde) always lower
  this way, unconditionally, for the same reason. Uppercasing deletes
  a combining dot above that immediately follows one of the (limited,
  see IsSoftDottedBase) soft-dotted base letters this covers, since an
  uppercase base letter has no dot to distinguish
  ("After_Soft_Dotted" condition). }
function ApplyLithuanianCasingException(const W: UnicodeString; ToUpper: Boolean): UnicodeString;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  if ToUpper then
  begin
    while I <= Length(W) do
    begin
      if IsSoftDottedBase(W[I]) and (I < Length(W)) and (W[I + 1] = WideChar($0307)) then
      begin
        Result := Result + W[I]; // base letter kept; CaseFunc uppercases it normally next
        Inc(I, 2); // the dot above that followed it is deleted
      end
      else
      begin
        Result := Result + W[I];
        Inc(I);
      end;
    end;
    Exit;
  end;
  while I <= Length(W) do
  begin
    case Word(W[I]) of
      $00CC: begin Result := Result + WideChar($0069) + WideChar($0307) + WideChar($0300); Inc(I); Continue; end; // Ì
      $00CD: begin Result := Result + WideChar($0069) + WideChar($0307) + WideChar($0301); Inc(I); Continue; end; // Í
      $0128: begin Result := Result + WideChar($0069) + WideChar($0307) + WideChar($0303); Inc(I); Continue; end; // Ĩ
    end;
    if ((W[I] = WideChar($0049)) or (W[I] = WideChar($004A)) or (W[I] = WideChar($012E)))
       and (I < Length(W)) and IsAboveCombiningMark(W[I + 1]) then
    begin
      case Word(W[I]) of
        $0049: Result := Result + WideChar($0069) + WideChar($0307); // I -> i + dot
        $004A: Result := Result + WideChar($006A) + WideChar($0307); // J -> j + dot
        $012E: Result := Result + WideChar($012F) + WideChar($0307); // Į -> į + dot
      end;
      Inc(I);
      Continue;
    end;
    Result := Result + W[I];
    Inc(I);
  end;
end;

function NormalizeLocale(const Locale: string): string;
var
  P: Integer;
begin
  Result := LowerCase(Locale);
  P := Pos('-', Result);
  if P = 0 then P := Pos('_', Result);
  if P > 0 then SetLength(Result, P - 1);
end;

function ApplyCasingException(const W: UnicodeString; ToUpper: Boolean; const NormLocale: string): UnicodeString;
begin
  if (NormLocale = 'tr') or (NormLocale = 'az') then
    Result := ApplyTurkishCasingException(W, ToUpper)
  else if NormLocale = 'lt' then
    Result := ApplyLithuanianCasingException(W, ToUpper)
  else
    Result := W;
end;

{ ADR-0030: "cased" per Unicode's Final_Sigma condition, approximated
  from Category alone (Lu/Ll/Lt) -- unicodedata exposes no Cased
  property of its own, same kind of gap ADR-0027 found for
  Soft_Dotted -- plus the two ordinal indicators ª/º (U+00AA/U+00BA),
  which are letters by category (Lo) but which Unicode's real Cased
  property also lists explicitly. Confirmed against real Python with
  a probe that actually distinguishes "cased" from "case-ignorable"
  (unlike a first draft's probe, which couldn't tell them apart and
  mis-sorted these two): "ΑΣª".lower() == "ασª" (plain σ -- the scan
  stopped at ª and found it cased, so Σ IS followed by a cased
  letter) and "ªΣ".lower() == "ªς" (final ς -- ª itself satisfies
  "preceded by a cased letter"). Other Cased-but-not-Lu/Ll/Lt symbols
  (circled Latin letters, some Roman numerals) are not covered --
  flagged in Consequences, not silently dropped. }
function IsCasedLetter(Cp: Cardinal): Boolean;
var
  Cat: Byte;
begin
  if (Cp = $00AA) or (Cp = $00BA) then
  begin
    Result := True;
    Exit;
  end;
  Cat := GetProps(Cp)^.Category;
  Result := (Cat = UGC_UppercaseLetter) or (Cat = UGC_LowercaseLetter) or (Cat = UGC_TitlecaseLetter);
end;

{ ADR-0030: Unicode's Case_Ignorable property, per its own derivation
  rule (DerivedCoreProperties.txt): General_Category in
  {Mn, Me, Cf, Lm, Sk}, or one of a short list of explicit exceptions
  -- the word-break MidLetter/MidNumLet/Single_Quote characters most
  likely to actually appear next to Greek text (apostrophe, period,
  colon, the ordinary and Greek "ano teleia" middle dots, curly
  quotes, one-dot leader). Confirmed against real Python by probing
  which characters let a forward Final_Sigma scan "see past" them to
  a cased letter beyond (e.g. "ΑΣ'Β".lower() == "ασ'β", plain σ,
  because the scan skips the apostrophe and still finds Β), not
  assumed from the property's name. Does not enumerate every member
  of the real property (a handful of rare-script punctuation marks
  are left out) -- the practical core, same discipline as every prior
  ADR in this area. }
function IsCaseIgnorableForFinalSigma(Cp: Cardinal): Boolean;
var
  Cat: Byte;
begin
  Cat := GetProps(Cp)^.Category;
  if (Cat = UGC_NonSpacingMark) or (Cat = UGC_EnclosingMark) or (Cat = UGC_Format)
     or (Cat = UGC_ModifierLetter) or (Cat = UGC_ModifierSymbol) then
  begin
    Result := True;
    Exit;
  end;
  case Cp of
    $0027, $002E, $003A, $00B7, $0387, $05F4, $2018, $2019, $2024, $2027:
      Result := True;
  else
    Result := False;
  end;
end;

{ ADR-0030: Unicode's Final_Sigma condition -- Sigma (W[I], already
  known to be $03A3) lowers to final form $03C2 rather than $03C3 when
  preceded by a cased letter (skipping case-ignorable codepoints) and
  NOT followed by one (same skip). Operates on W, the pre-case-mapping
  decoded run, not the lowered result -- the condition is defined on
  the string being cased (confirmed against "ΑΣ".lower() -> "ας",
  where the preceding Α is still uppercase when the condition is
  evaluated).

  PrecedingCp (0 = none) seeds the backward scan when it runs off the
  very start of W -- used only by Utf8Capitalize, to let a Σ right
  after the string's own first codepoint still see that codepoint as
  context, without re-running that codepoint through CaseFunc or any
  locale exception a second time (see Utf8Capitalize; an earlier
  version of this fix tried exactly that second run and corrupted
  Turkish/Lithuanian output whose own lowering depends on what
  follows the first codepoint, not just the codepoint's own value).
  0 is a safe "no context" sentinel: it is never a real first
  codepoint of any template text. }
function NeedsFinalSigma(const W: UnicodeString; I: Integer; PrecedingCp: Cardinal): Boolean;
var
  J: Integer;
  PrecededByCased, FollowedByCased, HitStart: Boolean;
begin
  PrecededByCased := False;
  HitStart := True;
  J := I - 1;
  while J >= 1 do
  begin
    if IsCaseIgnorableForFinalSigma(Cardinal(Ord(W[J]))) then
    begin
      Dec(J);
      Continue;
    end;
    HitStart := False;
    PrecededByCased := IsCasedLetter(Cardinal(Ord(W[J])));
    Break;
  end;
  FollowedByCased := False;
  J := I + 1;
  while J <= Length(W) do
  begin
    if IsCaseIgnorableForFinalSigma(Cardinal(Ord(W[J]))) then
    begin
      Inc(J);
      Continue;
    end;
    FollowedByCased := IsCasedLetter(Cardinal(Ord(W[J])));
    Break;
  end;
  if HitStart and (PrecedingCp <> 0) then
    PrecededByCased := IsCasedLetter(PrecedingCp);
  Result := PrecededByCased and not FollowedByCased;
end;

{ ADR-0030: case-maps one already-decoded run, folding in the two
  unconditional SpecialCasing fixes on top of CaseFunc's plain 1:1
  mapping -- Greek final sigma on the way down (stays 1:1, so it's a
  same-length in-place fixup) and German sharp-s expansion on the way
  up (changes length, so it's a rebuild). Shared by both of
  Utf8MapCase's call sites so the two can't drift apart. PrecedingCp
  (0 = none) is forwarded to NeedsFinalSigma only -- it never reaches
  ApplyCasingException or CaseFunc, so it can never re-trigger a
  locale exception or re-map the codepoint it describes. }
function MapCaseRun(const W: UnicodeString; CaseFunc: TUnicodeCaseFunc; ToUpper: Boolean; const NormLocale: string; PrecedingCp: Cardinal): UnicodeString;
var
  RunW, WRes, Expanded: UnicodeString;
  I: Integer;
begin
  RunW := W;
  if NormLocale <> '' then RunW := ApplyCasingException(RunW, ToUpper, NormLocale);
  CaseFunc(RunW, True, WRes);
  if not ToUpper then
  begin
    if Pos(WideChar($03A3), RunW) > 0 then // Σ -- skip the scan entirely when absent
      for I := 1 to Length(RunW) do
        if RunW[I] = WideChar($03A3) then
          if NeedsFinalSigma(RunW, I, PrecedingCp) then
            WRes[I] := WideChar($03C2) // ς
          else
            WRes[I] := WideChar($03C3); // σ
    // ADR-0030: Turkish/Azeri dotted İ -> plain 'i' (one char, no
    // extra dot) is already correct via the default simple mapping
    // UnicodeToLower gives it -- ApplyCasingException's tr/az branch
    // never touches $0130 at all, so this unconditional expansion
    // must be skipped under those two locales or it would wrongly
    // add a dot SpecialCasing.txt's own tr/az lines don't call for.
    if (Pos(WideChar($0130), RunW) > 0) and (NormLocale <> 'tr') and (NormLocale <> 'az') then
    begin
      Expanded := '';
      for I := 1 to Length(RunW) do
        if RunW[I] = WideChar($0130) then // İ
          Expanded := Expanded + WideChar($0069) + WideChar($0307)
        else
          Expanded := Expanded + WRes[I];
      WRes := Expanded;
    end;
  end
  else if Pos(WideChar($00DF), RunW) > 0 then // ß -- skip the rebuild entirely when absent
  begin
    Expanded := '';
    for I := 1 to Length(RunW) do
      if RunW[I] = WideChar($00DF) then
        Expanded := Expanded + 'SS'
      else
        Expanded := Expanded + WRes[I];
    WRes := Expanded;
  end;
  Result := WRes;
end;

{ Applies CaseFunc to every maximal run of well-formed UTF-8 in S,
  copying any invalid byte through unchanged rather than letting it be
  reinterpreted as a Latin-1 codepoint and case-mapped into something
  else entirely (e.g. a lone $B5 would otherwise become U+00B5 MICRO
  SIGN, which uppercases to Greek U+039C). NormLocale is already
  normalized (NormalizeLocale); ApplyCasingException itself is a no-op
  for any value it doesn't recognize, so this never needs its own
  "is this a known locale" check. PrecedingCp (0 = none, ADR-0030) is
  passed to MapCaseRun only for the run that starts at S's own
  position 1 -- it seeds Final_Sigma context for a caller's own
  preceding codepoint (see Utf8Capitalize), which is only meaningful
  at the very start of S. }
function Utf8MapCase(const S: string; CaseFunc: TUnicodeCaseFunc; ToUpper: Boolean; const NormLocale: string; PrecedingCp: Cardinal): string;
var
  Len, Pos, RunStart, CharLen: Integer;
  Ok: Boolean;
  W: UnicodeString;
begin
  Result := '';
  Len := Length(S);
  Pos := 1;
  RunStart := 1;
  while Pos <= Len do
  begin
    Ok := DecodeOne(S, Pos, CharLen);
    if Ok then
      Inc(Pos, CharLen)
    else
    begin
      if Pos > RunStart then
      begin
        W := Utf8ToUnicodeString(Copy(S, RunStart, Pos - RunStart));
        if RunStart = 1 then
          Result := Result + UnicodeStringToUtf8(MapCaseRun(W, CaseFunc, ToUpper, NormLocale, PrecedingCp))
        else
          Result := Result + UnicodeStringToUtf8(MapCaseRun(W, CaseFunc, ToUpper, NormLocale, 0));
      end;
      Result := Result + S[Pos]; // invalid byte, passed through verbatim
      Inc(Pos);
      RunStart := Pos;
    end;
  end;
  if Pos > RunStart then
  begin
    W := Utf8ToUnicodeString(Copy(S, RunStart, Pos - RunStart));
    if RunStart = 1 then
      Result := Result + UnicodeStringToUtf8(MapCaseRun(W, CaseFunc, ToUpper, NormLocale, PrecedingCp))
    else
      Result := Result + UnicodeStringToUtf8(MapCaseRun(W, CaseFunc, ToUpper, NormLocale, 0));
  end;
end;

function Utf8UpperCase(const S: string; const Locale: string): string;
begin
  Result := Utf8MapCase(S, @UnicodeToUpper, True, NormalizeLocale(Locale), 0);
end;

function Utf8LowerCase(const S: string; const Locale: string): string;
begin
  Result := Utf8MapCase(S, @UnicodeToLower, False, NormalizeLocale(Locale), 0);
end;

{ ADR-0030: internal helper used only by Utf8Capitalize, to lower a
  string's remainder while seeding Final_Sigma context from a
  codepoint that precedes it but isn't itself part of the string being
  lowered (the first codepoint Utf8Capitalize has already handled
  separately). Not part of the public interface -- no upstream filter
  needs this, and Utf8Title deliberately does NOT use it, since
  upstream's own do_title resets context at each word's first
  character (see Utf8Title's doc comment). }
function Utf8LowerCaseWithPrecedingContext(const S: string; const Locale: string; PrecedingCp: Cardinal): string;
begin
  Result := Utf8MapCase(S, @UnicodeToLower, False, NormalizeLocale(Locale), PrecedingCp);
end;

{ ADR-0029: true Unicode titlecase for the handful of codepoints where
  it genuinely differs from plain uppercase -- the Latin digraphs used
  in Serbian/Croatian (and Czech/Slovak dz) orthography, each a triple
  of (all-caps, titlecase, lowercase) codepoints sharing one titlecase
  form (confirmed against UnicodeData.txt's own title-mapping field,
  not assumed). Returns 0 ("no override, use plain uppercase") for
  everything else, which is every other codepoint Unicode defines,
  including the ~30 Greek "prosgegrammeni" letters where titlecase
  also differs from uppercase -- deliberately not covered, same
  "practical core, not the full property" choice ADR-0027 already made
  for Lithuanian's Soft_Dotted, since no European language in practice
  needs those. }
function GetTitlecaseOverride(Cp: Cardinal): Cardinal;
begin
  case Cp of
    $01C4, $01C5, $01C6: Result := $01C5; // DŽ / Dž / dž
    $01C7, $01C8, $01C9: Result := $01C8; // LJ / Lj / lj
    $01CA, $01CB, $01CC: Result := $01CB; // NJ / Nj / nj
    $01F1, $01F2, $01F3: Result := $01F2; // DZ / Dz / dz
  else
    Result := 0;
  end;
end;

{ ADR-0031: Dutch "ij" digraph title-casing -- a *language*-level
  divergence (Locale = 'nl'), independent of the TitlecaseWords flag.
  Checked at the ASCII byte level deliberately, not via codepoint
  decoding: real Dutch text spells this with plain ASCII i/I followed
  by j/J, never with the precomposed ĳ/Ĳ (U+0133/U+0132), which already
  round-trips correctly through unicodedata's ordinary 1:1 mapping and
  must NOT be handled here too (that would double-apply the rule to a
  single codepoint that doesn't need it). Matches only a genuinely
  adjacent "ij"/"Ij"/"iJ"/"IJ" pair -- "i-j" (split by a delimiter into
  two separate Utf8Title tokens before this is ever called) never
  reaches here as one unit, so it can't be mistaken for the digraph. }
function StartsWithDutchIJ(const S: string): Boolean;
begin
  Result := (Length(S) >= 2) and
    ((S[1] = 'i') or (S[1] = 'I')) and
    ((S[2] = 'j') or (S[2] = 'J'));
end;

function Utf8Capitalize(const S: string; const Locale: string): string;
var
  CharLen: Integer;
  FirstCp, TitleCp: Cardinal;
  FirstPart, RestPart: string;
begin
  if S = '' then
  begin
    Result := '';
    Exit;
  end;
  if (NormalizeLocale(Locale) = 'nl') and StartsWithDutchIJ(S) then
  begin
    // ADR-0031: both letters of the digraph capitalize; the second
    // ('j'/'J', $006A) is what Utf8LowerCaseWithPrecedingContext below
    // sees as PrecedingCp, same role FirstCp plays in the ordinary path.
    Result := 'IJ' + Utf8LowerCaseWithPrecedingContext(
      Copy(S, 3, Length(S) - 2), Locale, $006A);
    Exit;
  end;
  FirstCp := DecodeCodepoint(S, 1, CharLen);
  TitleCp := GetTitlecaseOverride(FirstCp);
  RestPart := Copy(S, CharLen + 1, Length(S) - CharLen);
  if FirstCp = $00DF then // ADR-0030: ß -> 'Ss' (capitalize's own titlecase
    FirstPart := 'Ss'     // form, distinct from |upper's 'SS')
  else if TitleCp <> 0 then
  begin
    FirstPart := '';
    AppendUtf8Codepoint(FirstPart, TitleCp);
  end
  else
    FirstPart := Utf8UpperCase(Copy(S, 1, CharLen), Locale);
  // ADR-0030: real str.capitalize() lowers the remainder as one slice
  // of the ORIGINAL string, so a Final_Sigma Σ right after the first
  // letter still sees that letter as preceding context (ground-truthed:
  // "ΑΣ".capitalize() == "Ας", not "Ασ" -- unlike |title below, which
  // genuinely resets context at each word's own first character, a
  // real upstream quirk, not a Ginger one). Seed that context from the
  // ORIGINAL first codepoint without re-running it through CaseFunc or
  // any locale exception a second time -- an earlier version of this
  // fix did re-lower the first codepoint (to measure and strip it) and
  // corrupted Turkish/Lithuanian output whose own lowering depends on
  // what follows the first codepoint, not just the codepoint's own
  // value (e.g. Turkish 'I' + a combining dot above lowers to a single
  // plain 'i', not to 'ı' the way lowering 'I' alone would).
  Result := FirstPart + Utf8LowerCaseWithPrecedingContext(RestPart, Locale, FirstCp);
end;

{ Python's \s (what upstream's _word_beginning_split_re actually
  matches, confirmed by enumerating it directly rather than assumed
  equal to Unicode's White_Space property) includes the ASCII
  information-separator controls $1C-$1F, not just the common
  whitespace bytes -- included here since they're free to check at the
  byte level. Non-ASCII members of that same \s set (NBSP U+00A0, the
  U+2000-U+200A/U+2028/U+2029/U+202F/U+205F space separators) are NOT
  covered: see Utf8Title's own doc comment and ADR-0029's Consequences
  for why this is a documented limitation rather than fixed here. }
function IsTitleDelimByte(B: Byte): Boolean;
begin
  Result := (B = Ord('-')) or (B = Ord(' ')) or (B = 9) or (B = 10) or
    (B = 11) or (B = 12) or (B = 13) or (B in [$1C, $1D, $1E, $1F]) or
    (B = Ord('(')) or (B = Ord('{')) or (B = Ord('[')) or (B = Ord('<'));
end;

function Utf8Title(const S: string; const Locale: string; TitlecaseWords: Boolean): string;
var
  Len, I, Start, CharLen: Integer;
  InDelim, IsDutchIJ: Boolean;
  NormLocale, Token, FirstPart, RestPart: string;
begin
  Result := '';
  Len := Length(S);
  NormLocale := NormalizeLocale(Locale);
  I := 1;
  while I <= Len do
  begin
    Start := I;
    InDelim := IsTitleDelimByte(Byte(S[I]));
    while (I <= Len) and (IsTitleDelimByte(Byte(S[I])) = InDelim) do
      Inc(I);
    Token := Copy(S, Start, I - Start);
    // ADR-0031: Dutch "ij" titlecases to "IJ" (both letters capital)
    // regardless of TitlecaseWords -- a language-level divergence, not
    // the word-level one that flag controls (see this function's own
    // doc comment and Utf8Capitalize, which has the same check).
    IsDutchIJ := (NormLocale = 'nl') and StartsWithDutchIJ(Token);
    if IsDutchIJ then
      Result := Result + 'IJ' + Utf8LowerCaseWithPrecedingContext(
        Copy(Token, 3, Length(Token) - 2), Locale, $006A)
    else if TitlecaseWords then
      // ADR-0031: the opt-in divergence itself -- capitalize this word
      // the way |capitalize capitalizes a whole string, instead of
      // upstream's plain item[0].upper(). Harmless on a delimiter
      // token ('-'/' '/etc. have no case either way).
      Result := Result + Utf8Capitalize(Token, Locale)
    else
    begin
      // Every token's first codepoint uppercases, the rest lowercases
      // -- including delimiter tokens, a no-op there since '-'/' '/
      // '('/etc. have no case. Plain uppercase, not Utf8Capitalize's
      // titlecase override: upstream's do_title genuinely uses
      // item[0].upper(), not str.title(), per word (see this
      // function's own doc comment).
      DecodeOne(Token, 1, CharLen);
      RestPart := Copy(Token, CharLen + 1, Length(Token) - CharLen);
      FirstPart := Utf8UpperCase(Copy(Token, 1, CharLen), Locale);
      Result := Result + FirstPart + Utf8LowerCase(RestPart, Locale);
    end;
  end;
end;

end.
