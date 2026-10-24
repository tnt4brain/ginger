unit GingerLexer;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

type
  TGingerTokenKind = (
    tkText,       // literal template text, emitted as-is
    tkOutput,     // raw contents of {{ ... }}
    tkStatement,  // raw contents of {% ... %}
    tkEOF
  );

  TGingerToken = record
    Kind: TGingerTokenKind;
    Value: string;
    Line: Integer;
  end;

  TGingerTokenArray = array of TGingerToken;

// Splits template source into a flat token stream. Comment tags are
// consumed and produce no token, matching Jinja's behaviour. Does not
// parse expression/statement contents yet - tkOutput/tkStatement carry
// their raw inner text for a later parsing stage.
function GingerLex(const Source: string): TGingerTokenArray;

implementation

function GingerLex(const Source: string): TGingerTokenArray;
var
  Tokens: TGingerTokenArray;
  TokenCount: Integer;
  CurPos, Len, Line: Integer;
  TextStart: Integer;

  procedure Emit(Kind: TGingerTokenKind; const Value: string);
  begin
    if TokenCount = Length(Tokens) then
      SetLength(Tokens, (TokenCount + 1) * 2);
    Tokens[TokenCount].Kind := Kind;
    Tokens[TokenCount].Value := Value;
    Tokens[TokenCount].Line := Line;
    Inc(TokenCount);
  end;

  procedure CountLines(const S: string);
  var
    I: Integer;
  begin
    for I := 1 to Length(S) do
      if S[I] = #10 then
        Inc(Line);
  end;

  procedure FlushText(UpTo: Integer);
  var
    S: string;
  begin
    if UpTo > TextStart then
    begin
      S := Copy(Source, TextStart, UpTo - TextStart);
      Emit(tkText, S);
      CountLines(S);
    end;
  end;

  function MatchesAt(P: Integer; const Needle: string): Boolean;
  begin
    Result := (P + Length(Needle) - 1 <= Len) and
      (Copy(Source, P, Length(Needle)) = Needle);
  end;

  function FindCloser(FromPos: Integer; const Closer: string): Integer;
  begin
    Result := Pos(Closer, Source, FromPos);
  end;

var
  CloserPos: Integer;
  Inner: string;
begin
  TokenCount := 0;
  SetLength(Tokens, 16);
  Len := Length(Source);
  CurPos := 1;
  Line := 1;
  TextStart := 1;

  while CurPos <= Len do
  begin
    if MatchesAt(CurPos, '{{') then
    begin
      FlushText(CurPos);
      CloserPos := FindCloser(CurPos + 2, '}}');
      if CloserPos = 0 then
        raise Exception.CreateFmt('Ginger: unterminated "{{" at line %d', [Line]);
      Inner := Copy(Source, CurPos + 2, CloserPos - (CurPos + 2));
      Emit(tkOutput, Trim(Inner));
      CountLines(Inner);
      CurPos := CloserPos + 2;
      TextStart := CurPos;
    end
    else if MatchesAt(CurPos, '{%') then
    begin
      FlushText(CurPos);
      CloserPos := FindCloser(CurPos + 2, '%}');
      if CloserPos = 0 then
        raise Exception.CreateFmt('Ginger: unterminated "{%%" at line %d', [Line]);
      Inner := Copy(Source, CurPos + 2, CloserPos - (CurPos + 2));
      Emit(tkStatement, Trim(Inner));
      CountLines(Inner);
      CurPos := CloserPos + 2;
      TextStart := CurPos;
    end
    else if MatchesAt(CurPos, '{#') then
    begin
      FlushText(CurPos);
      CloserPos := FindCloser(CurPos + 2, '#}');
      if CloserPos = 0 then
        raise Exception.CreateFmt('Ginger: unterminated "{#" at line %d', [Line]);
      CountLines(Copy(Source, CurPos + 2, CloserPos - (CurPos + 2)));
      CurPos := CloserPos + 2;
      TextStart := CurPos;
    end
    else
      Inc(CurPos);
  end;

  FlushText(Len + 1);
  Emit(tkEOF, '');

  SetLength(Tokens, TokenCount);
  Result := Tokens;
end;

end.
