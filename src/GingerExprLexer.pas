{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerExprLexer;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerUtf8;

type
  TGingerExprTokenKind = (etkName, etkInt, etkFloat, etkString, etkOp, etkEOF);

  TGingerExprToken = record
    Kind: TGingerExprTokenKind;
    Text: string;      // identifier spelling, operator/punctuation spelling, or decoded string value
    IntVal: Int64;
    FloatVal: Double;
  end;

  TGingerExprTokenArray = array of TGingerExprToken;

  EGingerLexError = class(Exception);

// Tokenizes the raw inner text of a {{ ... }} or {% ... %} tag, as produced
// by GingerLexer. Keywords (true/false/none/and/or/not/in/is/if/else) are
// not special-cased here - they come back as plain etkName tokens and it is
// the parser's job to recognize them by spelling, same as Jinja's own lexer.
function GingerLexExpr(const Source: string): TGingerExprTokenArray;

implementation

const
  // longest operators first, so e.g. '**' is matched before '*'
  Operators: array[0..17] of string = (
    '**', '//', '==', '!=', '<=', '>=',
    '+', '-', '*', '/', '%', '~',
    '<', '>', '|', '.', ',', ':'
  );
  SingleCharOnly: array[0..5] of string = ('(', ')', '[', ']', '{', '}');

function IsNameStart(C: Char): Boolean;
begin
  Result := (C = '_') or (C in ['A'..'Z']) or (C in ['a'..'z']);
end;

function IsNameChar(C: Char): Boolean;
begin
  Result := IsNameStart(C) or (C in ['0'..'9']);
end;

function GingerLexExpr(const Source: string): TGingerExprTokenArray;
var
  Tokens: TGingerExprTokenArray;
  TokenCount: Integer;
  Pos, Len: Integer;

  procedure Emit(Kind: TGingerExprTokenKind; const Text: string;
    IntVal: Int64 = 0; FloatVal: Double = 0);
  begin
    if TokenCount = Length(Tokens) then
      SetLength(Tokens, (TokenCount + 1) * 2);
    Tokens[TokenCount].Kind := Kind;
    Tokens[TokenCount].Text := Text;
    Tokens[TokenCount].IntVal := IntVal;
    Tokens[TokenCount].FloatVal := FloatVal;
    Inc(TokenCount);
  end;

  function PeekChar(Offset: Integer): Char;
  begin
    if Pos + Offset <= Len then
      Result := Source[Pos + Offset]
    else
      Result := #0;
  end;

  // Strips '_' digit-group separators, as Jinja/Python numeric literals allow.
  function StripUnderscores(const S: string): string;
  var
    I: Integer;
  begin
    Result := '';
    for I := 1 to Length(S) do
      if S[I] <> '_' then
        Result := Result + S[I];
  end;

  function ParseRadixDigits(const Digits: string; Radix: Integer): Int64;
  var
    I: Integer;
    D: Integer;
  begin
    Result := 0;
    for I := 1 to Length(Digits) do
    begin
      case Digits[I] of
        '0'..'9': D := Ord(Digits[I]) - Ord('0');
        'a'..'f': D := Ord(Digits[I]) - Ord('a') + 10;
        'A'..'F': D := Ord(Digits[I]) - Ord('A') + 10;
      else
        raise EGingerLexError.CreateFmt('Ginger: invalid digit %s for base %d', [Digits[I], Radix]);
      end;
      if D >= Radix then
        raise EGingerLexError.CreateFmt('Ginger: invalid digit %s for base %d', [Digits[I], Radix]);
      Result := Result * Radix + D;
    end;
  end;

  procedure LexNumber;
  var
    Start: Integer;
    IsFloat: Boolean;
    Digits: string;
  begin
    Start := Pos;
    if (PeekChar(0) = '0') and (PeekChar(1) in ['x', 'X']) then
    begin
      Inc(Pos, 2);
      Start := Pos;
      while (PeekChar(0) in ['0'..'9', 'a'..'f', 'A'..'F', '_']) do Inc(Pos);
      Digits := StripUnderscores(Copy(Source, Start, Pos - Start));
      Emit(etkInt, Copy(Source, Start - 2, Pos - Start + 2), ParseRadixDigits(Digits, 16));
      Exit;
    end;
    if (PeekChar(0) = '0') and (PeekChar(1) in ['o', 'O']) then
    begin
      Inc(Pos, 2);
      Start := Pos;
      while (PeekChar(0) in ['0'..'7', '_']) do Inc(Pos);
      Digits := StripUnderscores(Copy(Source, Start, Pos - Start));
      Emit(etkInt, Copy(Source, Start - 2, Pos - Start + 2), ParseRadixDigits(Digits, 8));
      Exit;
    end;
    if (PeekChar(0) = '0') and (PeekChar(1) in ['b', 'B']) then
    begin
      Inc(Pos, 2);
      Start := Pos;
      while (PeekChar(0) in ['0'..'1', '_']) do Inc(Pos);
      Digits := StripUnderscores(Copy(Source, Start, Pos - Start));
      Emit(etkInt, Copy(Source, Start - 2, Pos - Start + 2), ParseRadixDigits(Digits, 2));
      Exit;
    end;

    IsFloat := False;
    while (PeekChar(0) in ['0'..'9', '_']) do Inc(Pos);
    if (PeekChar(0) = '.') and (PeekChar(1) in ['0'..'9']) then
    begin
      IsFloat := True;
      Inc(Pos);
      while (PeekChar(0) in ['0'..'9', '_']) do Inc(Pos);
    end;
    if (PeekChar(0) in ['e', 'E']) and
       ((PeekChar(1) in ['0'..'9']) or
        ((PeekChar(1) in ['+', '-']) and (PeekChar(2) in ['0'..'9']))) then
    begin
      IsFloat := True;
      Inc(Pos);
      if PeekChar(0) in ['+', '-'] then Inc(Pos);
      while (PeekChar(0) in ['0'..'9', '_']) do Inc(Pos);
    end;

    Digits := StripUnderscores(Copy(Source, Start, Pos - Start));
    if IsFloat then
      Emit(etkFloat, Copy(Source, Start, Pos - Start), 0, StrToFloat(Digits, DefaultFormatSettings))
    else
      Emit(etkInt, Copy(Source, Start, Pos - Start), StrToInt64(Digits));
  end;

  function DecodeEscape(C: Char): Char;
  begin
    case C of
      'n': Result := #10;
      't': Result := #9;
      'r': Result := #13;
      'a': Result := #7;
      'b': Result := #8;
      'f': Result := #12;
      'v': Result := #11;
      '0': Result := #0;
      else Result := C; // unrecognized escape: keep the character literally
    end;
  end;

  // ADR-0051: "\xHH" (2 hex digits), "\uXXXX" (4 hex digits) and
  // "\UXXXXXXXX" (8 hex digits), ground-truthed against real
  // Python/Jinja string literals -- all three produce a Unicode
  // CODEPOINT (not a raw byte for \x), appended via
  // GingerUtf8.AppendUtf8Codepoint, which (unlike a WideChar) can
  // represent any codepoint up to $10FFFF, not just the BMP. StartPos
  // is the index of the first hex digit (right after the "x"/"u"/"U");
  // Kind names the escape in the error message. Python's further
  // "\N{name}" (Unicode character name lookup) is NOT covered -- out of
  // scope here, see ADR-0051's Consequences.
  function ReadFixedHexEscape(StartPos, NDigits: Integer; const Kind: string): Cardinal;
  var
    I: Integer;
    Digits: string;
  begin
    if StartPos + NDigits - 1 > Len then
      raise EGingerLexError.CreateFmt('Ginger: truncated \%s escape in string literal', [Kind]);
    Digits := Copy(Source, StartPos, NDigits);
    for I := 1 to NDigits do
      if not (Digits[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then
        raise EGingerLexError.CreateFmt('Ginger: invalid \%s escape in string literal', [Kind]);
    Result := ParseRadixDigits(Digits, 16);
    if (Kind = 'U') and (Result > $10FFFF) then
      raise EGingerLexError.Create('Ginger: \U escape value out of Unicode range in string literal');
  end;

  procedure LexString;
  var
    Quote: Char;
    Value: string;
    Cp: Cardinal;
  begin
    Quote := PeekChar(0);
    Inc(Pos);
    Value := '';
    while (Pos <= Len) and (Source[Pos] <> Quote) do
    begin
      if (Source[Pos] = '\') and (Pos < Len) then
      begin
        if Source[Pos + 1] = 'x' then
        begin
          Cp := ReadFixedHexEscape(Pos + 2, 2, 'x');
          AppendUtf8Codepoint(Value, Cp);
          Inc(Pos, 4); // '\' + 'x' + 2 hex digits
        end
        else if Source[Pos + 1] = 'u' then
        begin
          Cp := ReadFixedHexEscape(Pos + 2, 4, 'u');
          AppendUtf8Codepoint(Value, Cp);
          Inc(Pos, 6); // '\' + 'u' + 4 hex digits
        end
        else if Source[Pos + 1] = 'U' then
        begin
          Cp := ReadFixedHexEscape(Pos + 2, 8, 'U');
          AppendUtf8Codepoint(Value, Cp);
          Inc(Pos, 10); // '\' + 'U' + 8 hex digits
        end
        else
        begin
          Value := Value + DecodeEscape(Source[Pos + 1]);
          Inc(Pos, 2);
        end;
      end
      else
      begin
        Value := Value + Source[Pos];
        Inc(Pos);
      end;
    end;
    if Pos > Len then
      raise EGingerLexError.Create('Ginger: unterminated string literal');
    Inc(Pos); // closing quote
    Emit(etkString, Value);
  end;

var
  MatchedOp: string;
  I: Integer;
  Found: Boolean;
begin
  TokenCount := 0;
  SetLength(Tokens, 16);
  Len := Length(Source);
  Pos := 1;

  while Pos <= Len do
  begin
    case Source[Pos] of
      ' ', #9, #10, #13:
        Inc(Pos);
      '0'..'9':
        LexNumber;
      '''', '"':
        LexString;
      else
        if IsNameStart(Source[Pos]) then
        begin
          I := Pos;
          while (I <= Len) and IsNameChar(Source[I]) do Inc(I);
          Emit(etkName, Copy(Source, Pos, I - Pos));
          Pos := I;
        end
        else
        begin
          Found := False;
          for I := Low(Operators) to High(Operators) do
            if (Pos + Length(Operators[I]) - 1 <= Len) and
               (Copy(Source, Pos, Length(Operators[I])) = Operators[I]) then
            begin
              MatchedOp := Operators[I];
              Found := True;
              Break;
            end;
          if not Found then
            for I := Low(SingleCharOnly) to High(SingleCharOnly) do
              if Source[Pos] = SingleCharOnly[I] then
              begin
                MatchedOp := SingleCharOnly[I];
                Found := True;
                Break;
              end;
          if not Found then
            if Source[Pos] = '=' then
            begin
              MatchedOp := '=';
              Found := True;
            end;
          if not Found then
            raise EGingerLexError.CreateFmt('Ginger: unexpected character %s', [Source[Pos]]);
          Emit(etkOp, MatchedOp);
          Inc(Pos, Length(MatchedOp));
        end;
    end;
  end;

  Emit(etkEOF, '');
  SetLength(Tokens, TokenCount);
  Result := Tokens;
end;

end.
