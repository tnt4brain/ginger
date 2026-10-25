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
//
// Whitespace control: a "-" immediately after an opening delimiter
// ("{{-"/"{%-"/"{#-", no space) strips all trailing whitespace --
// including newlines -- from the text immediately before the tag; a
// "-" immediately before a closing delimiter ("-}}"/"-%}"/"-#}")
// strips all leading whitespace from the text immediately after it.
// Manual "-" control always strips *all* adjacent whitespace, more
// aggressively than Jinja's separate (and still unimplemented)
// trim_blocks/lstrip_blocks environment options, which only ever
// remove a single newline automatically.
function GingerLex(const Source: string): TGingerTokenArray;

implementation

const
  WhitespaceChars = [' ', #9, #10, #13];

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

  // Always counts lines over the untouched source range, even when the
  // emitted text itself is trimmed -- line numbers stay accurate
  // regardless of whitespace control stripping whitespace that
  // happened to contain newlines.
  procedure FlushText(UpTo: Integer; StripTrailing: Boolean);
  var
    S: string;
    TrimLen: Integer;
  begin
    if UpTo <= TextStart then Exit;
    S := Copy(Source, TextStart, UpTo - TextStart);
    CountLines(S);
    if StripTrailing then
    begin
      TrimLen := Length(S);
      while (TrimLen > 0) and (S[TrimLen] in WhitespaceChars) do Dec(TrimLen);
      S := Copy(S, 1, TrimLen);
    end;
    if S <> '' then
      Emit(tkText, S);
  end;

  procedure SkipLeadingWhitespace;
  var
    WsStart: Integer;
  begin
    WsStart := CurPos;
    while (CurPos <= Len) and (Source[CurPos] in WhitespaceChars) do Inc(CurPos);
    CountLines(Copy(Source, WsStart, CurPos - WsStart));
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

  // CurPos is at the tag's opening delimiter. Computes whether "-"
  // whitespace control is present on either side and the resulting
  // content span, without consuming anything. False if the closing
  // delimiter is never found.
  function ParseTag(const OpenDelim, CloseDelim: string;
    out StripBefore, StripAfter: Boolean;
    out ContentStart, ContentEnd, AfterCloser: Integer): Boolean;
  var
    FoundPos: Integer;
  begin
    StripBefore := MatchesAt(CurPos + Length(OpenDelim), '-');
    ContentStart := CurPos + Length(OpenDelim);
    if StripBefore then Inc(ContentStart);
    FoundPos := FindCloser(ContentStart, CloseDelim);
    if FoundPos = 0 then Exit(False);
    StripAfter := (FoundPos > ContentStart) and (Source[FoundPos - 1] = '-');
    if StripAfter then
      ContentEnd := FoundPos - 1
    else
      ContentEnd := FoundPos;
    AfterCloser := FoundPos + Length(CloseDelim);
    Result := True;
  end;

var
  Inner: string;
  StripBefore, StripAfter: Boolean;
  ContentStart, ContentEnd, AfterCloser: Integer;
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
      if not ParseTag('{{', '}}', StripBefore, StripAfter, ContentStart, ContentEnd, AfterCloser) then
        raise Exception.CreateFmt('Ginger: unterminated "{{" at line %d', [Line]);
      FlushText(CurPos, StripBefore);
      Inner := Copy(Source, ContentStart, ContentEnd - ContentStart);
      Emit(tkOutput, Trim(Inner));
      CountLines(Inner);
      CurPos := AfterCloser;
      if StripAfter then SkipLeadingWhitespace;
      TextStart := CurPos;
    end
    else if MatchesAt(CurPos, '{%') then
    begin
      if not ParseTag('{%', '%}', StripBefore, StripAfter, ContentStart, ContentEnd, AfterCloser) then
        raise Exception.CreateFmt('Ginger: unterminated "{%%" at line %d', [Line]);
      FlushText(CurPos, StripBefore);
      Inner := Copy(Source, ContentStart, ContentEnd - ContentStart);
      Emit(tkStatement, Trim(Inner));
      CountLines(Inner);
      CurPos := AfterCloser;
      if StripAfter then SkipLeadingWhitespace;
      TextStart := CurPos;
    end
    else if MatchesAt(CurPos, '{#') then
    begin
      if not ParseTag('{#', '#}', StripBefore, StripAfter, ContentStart, ContentEnd, AfterCloser) then
        raise Exception.CreateFmt('Ginger: unterminated "{#" at line %d', [Line]);
      FlushText(CurPos, StripBefore);
      CountLines(Copy(Source, ContentStart, ContentEnd - ContentStart));
      CurPos := AfterCloser;
      if StripAfter then SkipLeadingWhitespace;
      TextStart := CurPos;
    end
    else
      Inc(CurPos);
  end;

  FlushText(Len + 1, False);
  Emit(tkEOF, '');

  SetLength(Tokens, TokenCount);
  Result := Tokens;
end;

end.
