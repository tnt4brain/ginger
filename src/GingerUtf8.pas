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

// Unicode-aware case mapping (via FPC's own unicodedata unit, part of
// the RTL - not a Lazarus/LazUtils dependency). Simple 1:1 code-point
// case mapping only: unlike upstream Python/Jinja, this does not apply
// Unicode's length-changing SpecialCasing rules (German "ß" -> "SS",
// Turkish dotted "İ" -> "i" + combining dot above), so those specific
// characters deliberately do not match upstream output. Documented in
// ADR-0026.
function Utf8UpperCase(const S: string): string;
function Utf8LowerCase(const S: string): string;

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

{ Applies CaseFunc to every maximal run of well-formed UTF-8 in S,
  copying any invalid byte through unchanged rather than letting it be
  reinterpreted as a Latin-1 codepoint and case-mapped into something
  else entirely (e.g. a lone $B5 would otherwise become U+00B5 MICRO
  SIGN, which uppercases to Greek U+039C). }
function Utf8MapCase(const S: string; CaseFunc: TUnicodeCaseFunc): string;
var
  Len, Pos, RunStart, CharLen: Integer;
  Ok: Boolean;
  W, WRes: UnicodeString;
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
        CaseFunc(W, True, WRes);
        Result := Result + UnicodeStringToUtf8(WRes);
      end;
      Result := Result + S[Pos]; // invalid byte, passed through verbatim
      Inc(Pos);
      RunStart := Pos;
    end;
  end;
  if Pos > RunStart then
  begin
    W := Utf8ToUnicodeString(Copy(S, RunStart, Pos - RunStart));
    CaseFunc(W, True, WRes);
    Result := Result + UnicodeStringToUtf8(WRes);
  end;
end;

function Utf8UpperCase(const S: string): string;
begin
  Result := Utf8MapCase(S, @UnicodeToUpper);
end;

function Utf8LowerCase(const S: string): string;
begin
  Result := Utf8MapCase(S, @UnicodeToLower);
end;

end.
