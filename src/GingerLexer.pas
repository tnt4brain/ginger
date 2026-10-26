{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerLexer;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

type
  EGingerTagLexError = class(Exception);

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
// aggressively than TrimBlocks/LstripBlocks below, which only ever
// touch a single line's worth.
//
// ADR-0037: TrimBlocks/LstripBlocks are real Jinja's environment-level
// trim_blocks/lstrip_blocks, ground-truthed directly against a real
// jinja2.Environment(). Both apply ONLY to "{%"/"{#" tags, never to
// "{{" output tags.
// - TrimBlocks removes exactly one newline (a lone "\n", never more)
//   immediately after a "%}"/"#}" closer -- NOT after "}}". A "+"
//   immediately before that closer ("+%}"/"+#}") opts this specific
//   tag out, keeping its trailing newline. (A lone "\r", as opposed to
//   "\r\n", is a known gap -- see ADR-0037's Consequences.)
// - LstripBlocks removes the run of spaces/tabs (never newlines)
//   immediately before a "{%"/"{#" opener, but ONLY when that whole
//   run, scanned backward in the raw source, reaches a newline or the
//   very start of the source without hitting anything else -- so
//   "{{ 1 }}    {% if %}" is NOT stripped (the scan hits "}}" first),
//   while "    {% if %}" at true line-start is. A "+" immediately
//   after that opener ("{%+"/"{#+") opts this specific tag out,
//   keeping its leading whitespace.
// - "+" as a delimiter marker is recognized and consumed from tag
//   content UNCONDITIONALLY -- exactly like manual "-" control --
//   regardless of TrimBlocks/LstripBlocks, and regardless of tag kind
//   on the *open* side: "{{+"/"{%+"/"{#+" all swallow it (ground-
//   truthed: "{{+ \"a\" }}" renders 'a', not a TypeError from unary-
//   plus on a string, so it is never unary-plus/addition syntax, even
//   for an output tag). It has no further effect on "{{" beyond being
//   removed from the expression text, since lstrip never applies to
//   output tags. On the *close* side it is recognized only for
//   "+%}"/"+#}", never "+}}" (ground-truthed: "{{ 1 +}}" is a parse
//   error -- the parser expects an operand after "+", not a closing
//   delimiter).
// TrimBlocks/LstripBlocks themselves default to False, matching every
// existing call site exactly, but the "+" consumption above is NOT
// gated by either default -- a bare "{%+ if true %}X{% endif %}" with
// no flags set at all already renders "X", not "+if true" as the
// statement's own content (ground-truthed against a plain
// jinja2.Environment() too). Manual "-" control is unaffected either
// way.
function GingerLex(const Source: string; TrimBlocks: Boolean = False;
  LstripBlocks: Boolean = False): TGingerTokenArray;

implementation

const
  WhitespaceChars = [' ', #9, #10, #13];

function GingerLex(const Source: string; TrimBlocks: Boolean = False;
  LstripBlocks: Boolean = False): TGingerTokenArray;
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

  // BraceAware tracks ( [ { nesting (and skips over string-literal
  // contents, honoring backslash escapes) so that a Closer occurring
  // inside a nested dict/list/call/tuple literal -- e.g. the "}}" of
  // "{{ x is in {\"a\": 1}}}" being one character away from the dict
  // literal's own closing "}" -- is never mistaken for the tag's real
  // closing delimiter. Comment tags ({# #}) pass BraceAware=False and
  // keep the old plain-substring search, since their contents are raw
  // text, never parsed as an expression.
  function FindCloser(FromPos: Integer; const Closer: string;
    BraceAware: Boolean): Integer;
  var
    P, Depth: Integer;
    QuoteChar: Char;
  begin
    if not BraceAware then
      Exit(Pos(Closer, Source, FromPos));
    P := FromPos;
    Depth := 0;
    QuoteChar := #0;
    while P <= Len do
    begin
      if QuoteChar <> #0 then
      begin
        if Source[P] = '\' then
          Inc(P)
        else if Source[P] = QuoteChar then
          QuoteChar := #0;
      end
      else
      begin
        if (Depth = 0) and MatchesAt(P, Closer) then
          Exit(P);
        case Source[P] of
          '''', '"': QuoteChar := Source[P];
          '(', '[', '{': Inc(Depth);
          ')', ']', '}': if Depth > 0 then Dec(Depth);
        end;
      end;
      Inc(P);
    end;
    Result := 0;
  end;

  // ADR-0037 TrimBlocks: CurPos sits right after a "%}"/"#}" closer.
  // Consumes exactly one newline there -- a lone "\n" or a "\r\n"
  // pair, counted as a single unit either way -- and nothing more;
  // consecutive blank lines after the tag are deliberately left
  // alone (ground-truthed: real Jinja's trim_blocks removes only the
  // *first* newline, never a whole run of blank lines).
  procedure SkipOneTrimBlocksNewline;
  begin
    if MatchesAt(CurPos, #13#10) then
    begin
      Inc(CurPos, 2);
      Inc(Line);
    end
    else if MatchesAt(CurPos, #10) then
    begin
      Inc(CurPos);
      Inc(Line);
    end;
  end;

  // ADR-0037 LstripBlocks: CurPos sits at a "{%"/"{#" opener. Returns
  // True when the run of spaces/tabs immediately before it, scanned
  // backward in the raw source, reaches a newline or the start of the
  // source without hitting anything else -- i.e. the tag is the only
  // non-whitespace thing since the start of its line -- and WsFrom is
  // then the position that run starts at (1-based, so the caller's
  // FlushText should stop there instead of at CurPos). Scanning the
  // raw source directly, not whatever has or hasn't been flushed yet,
  // is what correctly makes "{{ 1 }}    {% if %}" NOT qualify (the
  // scan meets the output tag's own "}}" before any newline) while
  // "    {% if %}" at true line-start does -- ground-truthed both
  // ways against a real jinja2.Environment().
  function FindLstripBlocksSpan(out WsFrom: Integer): Boolean;
  var
    P: Integer;
  begin
    P := CurPos - 1;
    while (P >= 1) and (Source[P] in [' ', #9]) do Dec(P);
    Result := (P = 0) or (Source[P] = #10);
    WsFrom := P + 1;
  end;

  // ADR-0048: {% raw %}...{% endraw %} is lexer-level, not parser-level --
  // real Jinja scans for the literal "endraw" keyword directly (its lexer
  // never re-enters normal tag scanning inside a raw block), so a "{{"/
  // "{%" that merely LOOKS like a tag anywhere inside stays literal text.
  // Ground-truthed character-by-character against lexer.py's own
  // raw_begin/raw_end regex, not guessed: the earliest position where a
  // literal "{%" is immediately followed by (optional "-"/"+", whitespace,
  // "endraw", whitespace, then one of "-%}"/"+%}"/"%}") wins. A "{%" that
  // doesn't match this exact shape at that position is NOT skipped as a
  // whole unit -- the search resumes one character later, exactly
  // mirroring the regex engine's own non-greedy backtracking (matters for
  // a pathological "{%{%...endraw %}" input, not realistic templates).
  function TryMatchEndRaw(P: Integer; out EStripBefore, EPlusBefore,
    EStripAfter, EPlusAfter: Boolean; out EAfterCloser: Integer): Boolean;
  var
    Q: Integer;
  begin
    if not MatchesAt(P, '{%') then Exit(False);
    Q := P + 2;
    EStripBefore := MatchesAt(Q, '-');
    EPlusBefore := (not EStripBefore) and MatchesAt(Q, '+');
    if EStripBefore or EPlusBefore then Inc(Q);
    while (Q <= Len) and (Source[Q] in WhitespaceChars) do Inc(Q);
    if not MatchesAt(Q, 'endraw') then Exit(False);
    Inc(Q, 6);
    while (Q <= Len) and (Source[Q] in WhitespaceChars) do Inc(Q);
    EStripAfter := False;
    EPlusAfter := False;
    if MatchesAt(Q, '-%}') then
    begin
      EStripAfter := True;
      Inc(Q, 3);
    end
    else if MatchesAt(Q, '+%}') then
    begin
      EPlusAfter := True;
      Inc(Q, 3);
    end
    else if MatchesAt(Q, '%}') then
      Inc(Q, 2)
    else
      Exit(False);
    EAfterCloser := Q;
    Result := True;
  end;

  // CurPos is at the tag's opening delimiter. Computes whether "-"
  // whitespace control is present on either side and the resulting
  // content span, without consuming anything. False if the closing
  // delimiter is never found. RecognizePlusBefore/RecognizePlusAfter
  // are each True only where real Jinja's own lexer recognizes a "+"
  // as a delimiter marker (always consumed, unconditionally of
  // TrimBlocks/LstripBlocks, exactly like "-"): "{{+"/"{%+"/"{#+" on
  // the open side (ground-truthed: "{{+ \"a\" }}" renders 'a', not a
  // TypeError from unary-plus on a string, so "{{+" swallows the "+"
  // the same way "{%+"/"{#+" do -- it is never unary-plus/addition
  // syntax), but only "+%}"/"+#}" on the close side, never "+}}"
  // (ground-truthed: "{{ 1 +}}" is a parse error -- the parser expects
  // an operand after "+", not a closing delimiter, so the close side
  // never even looks for it there).
  function ParseTag(const OpenDelim, CloseDelim: string;
    RecognizePlusBefore, RecognizePlusAfter, BraceAware: Boolean;
    out StripBefore, StripAfter, PlusBefore, PlusAfter: Boolean;
    out ContentStart, ContentEnd, AfterCloser: Integer): Boolean;
  var
    FoundPos: Integer;
  begin
    ContentStart := CurPos + Length(OpenDelim);
    StripBefore := MatchesAt(ContentStart, '-');
    PlusBefore := RecognizePlusBefore and not StripBefore and MatchesAt(ContentStart, '+');
    if StripBefore or PlusBefore then Inc(ContentStart);
    FoundPos := FindCloser(ContentStart, CloseDelim, BraceAware);
    if FoundPos = 0 then Exit(False);
    StripAfter := (FoundPos > ContentStart) and (Source[FoundPos - 1] = '-');
    PlusAfter := RecognizePlusAfter and not StripAfter and
      (FoundPos > ContentStart) and (Source[FoundPos - 1] = '+');
    if StripAfter or PlusAfter then
      ContentEnd := FoundPos - 1
    else
      ContentEnd := FoundPos;
    AfterCloser := FoundPos + Length(CloseDelim);
    Result := True;
  end;

var
  Inner: string;
  StripBefore, StripAfter, PlusBefore, PlusAfter: Boolean;
  ContentStart, ContentEnd, AfterCloser, WsFrom: Integer;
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
      if not ParseTag('{{', '}}', True, False, True, StripBefore, StripAfter, PlusBefore, PlusAfter,
        ContentStart, ContentEnd, AfterCloser) then
        raise EGingerTagLexError.CreateFmt('Ginger: unterminated "{{" at line %d', [Line]);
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
      if not ParseTag('{%', '%}', True, True, True, StripBefore, StripAfter, PlusBefore, PlusAfter,
        ContentStart, ContentEnd, AfterCloser) then
        raise EGingerTagLexError.CreateFmt('Ginger: unterminated "{%%" at line %d', [Line]);
      if (not StripBefore) and LstripBlocks and not PlusBefore and
        FindLstripBlocksSpan(WsFrom) then
        FlushText(WsFrom, False)
      else
        FlushText(CurPos, StripBefore);
      Inner := Copy(Source, ContentStart, ContentEnd - ContentStart);
      CountLines(Inner);
      if Trim(Inner) = 'raw' then
      begin
        // ADR-0048: {% raw %}'s own closer deliberately does NOT get
        // TrimBlocks' one-newline-eat (ground-truthed against lexer.py's
        // root_raw_re, which has no block_suffix_re on its plain-"%}"
        // branch at all, unlike every ordinary tag) -- manual "-" still
        // strips greedily, same as any tag's StripAfter.
        CurPos := AfterCloser;
        if StripAfter then SkipLeadingWhitespace;
        TextStart := CurPos;
        while (CurPos <= Len) and
          not TryMatchEndRaw(CurPos, StripBefore, PlusBefore, StripAfter, PlusAfter, AfterCloser) do
          Inc(CurPos);
        if CurPos > Len then
          raise EGingerTagLexError.CreateFmt('Ginger: unterminated "{%%raw%%}" (missing endraw) at line %d', [Line]);
        // CurPos now sits at the matching "{%" of "{% endraw %}";
        // StripBefore/PlusBefore/StripAfter/PlusAfter/AfterCloser were
        // just overwritten by the successful TryMatchEndRaw call above --
        // the endraw tag's own whitespace control, applied exactly like
        // any ordinary tag's (lstrip_blocks on the leading side,
        // TrimBlocks normally on the trailing side, since only the OPEN
        // "{% raw %}" tag is special-cased above).
        if (not StripBefore) and LstripBlocks and not PlusBefore and
          FindLstripBlocksSpan(WsFrom) then
          FlushText(WsFrom, False)
        else
          FlushText(CurPos, StripBefore);
        CurPos := AfterCloser;
        if StripAfter then
          SkipLeadingWhitespace
        else if TrimBlocks and not PlusAfter then
          SkipOneTrimBlocksNewline;
        TextStart := CurPos;
      end
      else
      begin
        Emit(tkStatement, Trim(Inner));
        CurPos := AfterCloser;
        if StripAfter then
          SkipLeadingWhitespace
        else if TrimBlocks and not PlusAfter then
          SkipOneTrimBlocksNewline;
        TextStart := CurPos;
      end;
    end
    else if MatchesAt(CurPos, '{#') then
    begin
      if not ParseTag('{#', '#}', True, True, False, StripBefore, StripAfter, PlusBefore, PlusAfter,
        ContentStart, ContentEnd, AfterCloser) then
        raise EGingerTagLexError.CreateFmt('Ginger: unterminated "{#" at line %d', [Line]);
      if (not StripBefore) and LstripBlocks and not PlusBefore and
        FindLstripBlocksSpan(WsFrom) then
        FlushText(WsFrom, False)
      else
        FlushText(CurPos, StripBefore);
      CountLines(Copy(Source, ContentStart, ContentEnd - ContentStart));
      CurPos := AfterCloser;
      if StripAfter then
        SkipLeadingWhitespace
      else if TrimBlocks and not PlusAfter then
        SkipOneTrimBlocksNewline;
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
