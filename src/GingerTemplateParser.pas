{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerTemplateParser;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerLexer, GingerExprLexer, GingerAst, GingerParser, GingerTemplateAst;

type
  EGingerTemplateParseError = class(Exception);

// Parses a full template source into a flat top-level node list (the
// implicit root "body"). {% if/elif/else/endif %}, {% for ... in ...
// [if test] [recursive] / else / endfor %} (ADR-0032/0033),
// {% set name = expr %} / {% set name %}...{% endset %},
// and {% with name=expr, ... %}...{% endwith %} are recognized; any other
// {% ... %} keyword is a parse error (not yet implemented).
// TrimBlocks/LstripBlocks (ADR-0037) thread straight through to
// GingerLex; both default False, matching every pre-existing call site.
function GingerParseTemplate(const Source: string; TrimBlocks: Boolean = False;
  LstripBlocks: Boolean = False): TGingerTplNodeArray;

implementation

// '(' also ends the keyword, not just whitespace -- {% call(user) f() %}
// has no space between "call" and its param list (ADR-0010), unlike every
// other keyword here, which is always followed by a space before anything
// else can start.
function FirstWord(const S: string): string;
var
  I: Integer;
begin
  I := 1;
  while (I <= Length(S)) and not (S[I] in [' ', #9, #10, #13, '(']) do Inc(I);
  Result := Copy(S, 1, I - 1);
end;

function RestAfterFirstWord(const S: string): string;
var
  I: Integer;
begin
  I := 1;
  while (I <= Length(S)) and not (S[I] in [' ', #9, #10, #13, '(']) do Inc(I);
  Result := Trim(Copy(S, I, Length(S) - I + 1));
end;

function TextIsOneOf(const S: string; const Options: array of string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := Low(Options) to High(Options) do
    if S = Options[I] then Exit(True);
end;

// Index (in Tokens) of the first Name "in" at bracket depth 0, scanning from
// StartIdx and stopping before the trailing etkEOF; -1 if none found. Depth
// tracking means "in" inside a nested [...]/(...)/{...} (unlikely in a loop
// header, but cheap to get right) does not get mistaken for the loop's own.
function FindTopLevelIn(const Tokens: TGingerExprTokenArray; StartIdx: Integer): Integer;
var
  I, Depth: Integer;
begin
  Depth := 0;
  for I := StartIdx to High(Tokens) - 1 do
  begin
    if Tokens[I].Kind = etkOp then
    begin
      if TextIsOneOf(Tokens[I].Text, ['(', '[', '{']) then Inc(Depth)
      else if TextIsOneOf(Tokens[I].Text, [')', ']', '}']) then Dec(Depth);
    end
    else if (Depth = 0) and (Tokens[I].Kind = etkName) and (Tokens[I].Text = 'in') then
      Exit(I);
  end;
  Result := -1;
end;

// Same idea as FindTopLevelIn, generalized to any reserved Name keyword --
// used for "as" (import) and "import" (from ... import).
function FindTopLevelName(const Tokens: TGingerExprTokenArray; StartIdx: Integer;
  const Name: string): Integer;
var
  I, Depth: Integer;
begin
  Depth := 0;
  for I := StartIdx to High(Tokens) - 1 do
  begin
    if Tokens[I].Kind = etkOp then
    begin
      if TextIsOneOf(Tokens[I].Text, ['(', '[', '{']) then Inc(Depth)
      else if TextIsOneOf(Tokens[I].Text, [')', ']', '}']) then Dec(Depth);
    end
    else if (Depth = 0) and (Tokens[I].Kind = etkName) and (Tokens[I].Text = Name) then
      Exit(I);
  end;
  Result := -1;
end;

// ADR-0050: locates the top-level "=" marking the end of a "set"
// statement's target list -- not "==" (a distinct op token, never
// matched here) and not an "=" nested inside a call/list/dict literal
// on either side.
function FindTopLevelEquals(const Tokens: TGingerExprTokenArray): Integer;
var
  I, Depth: Integer;
begin
  Depth := 0;
  for I := 0 to High(Tokens) - 1 do
  begin
    if Tokens[I].Kind = etkOp then
    begin
      if TextIsOneOf(Tokens[I].Text, ['(', '[', '{']) then Inc(Depth)
      else if TextIsOneOf(Tokens[I].Text, [')', ']', '}']) then Dec(Depth)
      else if (Depth = 0) and (Tokens[I].Text = '=') then Exit(I);
    end;
  end;
  Result := -1;
end;

type
  TTplParser = class
  private
    Tokens: TGingerTokenArray;
    Pos: Integer;

    function Cur: TGingerToken;
    procedure Advance;
    procedure Fail(const Msg: string);

    function ParseIf: TGingerTplNode;
    function ParseFor: TGingerTplNode;
    function ParseSet: TGingerTplNode;
    function ParseWith: TGingerTplNode;
    function ParseAutoescape: TGingerTplNode;
    function ParseBlock: TGingerTplNode;
    function ParseInclude: TGingerTplNode;
    function ParseExtends: TGingerTplNode;
    function ParseMacro: TGingerTplNode;
    function ParseImport: TGingerTplNode;
    function ParseFromImport: TGingerTplNode;
    function ParseCallBlock: TGingerTplNode;
    function ParseFilterBlock: TGingerTplNode;
  public
    constructor Create(const ATokens: TGingerTokenArray);
    // Consumes nodes up to (not including) a tkStatement whose first word is
    // in EndKeywords, or up to tkEOF when EndKeywords is empty (top level).
    // StopKeyword reports which one was found ('' at EOF).
    function ParseBody(const EndKeywords: array of string; out StopKeyword: string): TGingerTplNodeArray;
  end;

constructor TTplParser.Create(const ATokens: TGingerTokenArray);
begin
  inherited Create;
  Tokens := ATokens;
  Pos := 0;
end;

type
  TGingerExprTokenArrayArray = array of TGingerExprTokenArray;

// Splits Tokens (as returned by GingerLexExpr, so ending in etkEOF) on
// top-level commas (bracket depth 0) into segments, each still ending with
// its own synthetic EOF so GingerParseExprTokens can be called on a slice
// directly. An empty Tokens (just EOF) yields no segments.
function SplitTopLevelCommas(const Tokens: TGingerExprTokenArray): TGingerExprTokenArrayArray;
var
  Segments: TGingerExprTokenArrayArray;
  SegStart, Depth, I: Integer;
  Eof: TGingerExprToken;

  procedure Flush(EndIdx: Integer);
  var
    Seg: TGingerExprTokenArray;
  begin
    Seg := Copy(Tokens, SegStart, EndIdx - SegStart);
    SetLength(Seg, Length(Seg) + 1);
    Seg[High(Seg)] := Eof;
    SetLength(Segments, Length(Segments) + 1);
    Segments[High(Segments)] := Seg;
  end;

begin
  Eof := Tokens[High(Tokens)]; // etkEOF
  Segments := [];
  if High(Tokens) = 0 then Exit(Segments); // just EOF: no segments
  Depth := 0;
  SegStart := 0;
  for I := 0 to High(Tokens) - 1 do
  begin
    if Tokens[I].Kind = etkOp then
    begin
      if TextIsOneOf(Tokens[I].Text, ['(', '[', '{']) then Inc(Depth)
      else if TextIsOneOf(Tokens[I].Text, [')', ']', '}']) then Dec(Depth)
      else if (Depth = 0) and (Tokens[I].Text = ',') then
      begin
        Flush(I);
        SegStart := I + 1;
      end;
    end;
  end;
  Flush(High(Tokens));
  Result := Segments;
end;

function TTplParser.Cur: TGingerToken;
begin
  Result := Tokens[Pos];
end;

procedure TTplParser.Advance;
begin
  if Pos < High(Tokens) then Inc(Pos);
end;

procedure TTplParser.Fail(const Msg: string);
begin
  raise EGingerTemplateParseError.Create('Ginger: ' + Msg);
end;

function TTplParser.ParseBody(const EndKeywords: array of string; out StopKeyword: string): TGingerTplNodeArray;
var
  Nodes: TGingerTplNodeArray;
  Keyword: string;
  TextNode: TGingerTplText;
  OutputNode: TGingerTplOutput;
  PrintTokens: TGingerExprTokenArray;
  PrintSegments: TGingerExprTokenArrayArray;
  PrintI: Integer;

  procedure Append(Node: TGingerTplNode);
  begin
    SetLength(Nodes, Length(Nodes) + 1);
    Nodes[High(Nodes)] := Node;
  end;

begin
  Nodes := [];
  try
    while True do
    begin
      if Cur.Kind = tkEOF then
      begin
        StopKeyword := '';
        if Length(EndKeywords) > 0 then
          Fail('unexpected end of template, expected {% ' + EndKeywords[High(EndKeywords)] + ' %}');
        Break;
      end;

      case Cur.Kind of
        tkText:
          begin
            TextNode := TGingerTplText.Create;
            TextNode.Text := Cur.Value;
            Append(TextNode);
            Advance;
          end;
        tkOutput:
          begin
            OutputNode := TGingerTplOutput.Create;
            // Created before Append -- a malformed "{{ ... }}" expression
            // raises from GingerParseExpr before OutputNode is ever
            // appended to Nodes, so the outer except's FreeTplNodes(Nodes)
            // can't reach it; free it here directly or it orphans.
            try
              OutputNode.Expr := GingerParseExpr(Cur.Value);
            except
              OutputNode.Free;
              raise;
            end;
            Append(OutputNode);
            Advance;
          end;
        tkStatement:
          begin
            Keyword := FirstWord(Cur.Value);
            if TextIsOneOf(Keyword, EndKeywords) then
            begin
              StopKeyword := Keyword;
              Exit(Nodes);
            end
            else if Keyword = 'if' then
              Append(ParseIf)
            else if Keyword = 'for' then
              Append(ParseFor)
            else if Keyword = 'set' then
              Append(ParseSet)
            else if Keyword = 'with' then
              Append(ParseWith)
            else if Keyword = 'autoescape' then
              Append(ParseAutoescape)
            else if Keyword = 'block' then
              Append(ParseBlock)
            else if Keyword = 'include' then
              Append(ParseInclude)
            else if Keyword = 'macro' then
              Append(ParseMacro)
            else if Keyword = 'import' then
              Append(ParseImport)
            else if Keyword = 'from' then
              Append(ParseFromImport)
            else if Keyword = 'call' then
              Append(ParseCallBlock)
            else if Keyword = 'filter' then
              Append(ParseFilterBlock)
            else if Keyword = 'print' then
            begin
              // ADR-0051: ground-truthed against real Jinja's own
              // parse_print -- "{% print %}" is pure sugar for zero or
              // more plain output nodes (nodes.Output), comma-separated,
              // each with no separator in between ("{% print a, b %}"
              // renders exactly like "{{ a }}{{ b }}", concatenated, not
              // like a tuple or a joined list). Reusing TGingerTplOutput
              // directly means every existing walker that already
              // handles "{{ }}" (autoescape, TplNodesReferenceName, ...)
              // handles "{% print %}" too, with no new wiring. Ground-
              // truthed: bare "{% print %}" renders '' (parse_print's own
              // loop runs zero times) -- no "expected an expression"
              // error here, unlike a bare "{{ }}". A trailing comma
              // ("{% print 1, %}") still raises, but for free: the empty
              // trailing segment SplitTopLevelCommas produces fails to
              // parse as an expression on its own, same as upstream's
              // own "expect(comma)" then immediate end-of-block.
              PrintTokens := GingerLexExpr(RestAfterFirstWord(Cur.Value));
              PrintSegments := SplitTopLevelCommas(PrintTokens);
              for PrintI := 0 to High(PrintSegments) do
              begin
                OutputNode := TGingerTplOutput.Create;
                try
                  OutputNode.Expr := GingerParseExprTokens(PrintSegments[PrintI]);
                except
                  OutputNode.Free;
                  raise;
                end;
                Append(OutputNode);
              end;
              Advance;
            end
            else if Keyword = 'extends' then
              Fail('{% extends %} must be the first tag in the template')
            else if TextIsOneOf(Keyword, ['elif', 'else', 'endif', 'endfor', 'endset', 'endwith', 'endautoescape', 'endblock', 'endmacro', 'endcall', 'endfilter']) then
              Fail('unexpected {% ' + Keyword + ' %}, no matching opening tag')
            else
              Fail('unknown tag {% ' + Keyword + ' %}');
          end;
      end;
    end;
  except
    // A malformed template (unclosed if/for, stray endif/endfor, a bad
    // expression) raises partway through; whatever this level already
    // built into Nodes would otherwise leak since nothing else owns it.
    FreeTplNodes(Nodes);
    raise;
  end;
  Result := Nodes;
end;

function TTplParser.ParseIf: TGingerTplNode;
var
  Node: TGingerTplIf;
  Branches: TGingerIfBranchArray;
  Branch: TGingerIfBranch;
  StopKW: string;
begin
  Branches := [];
  Branch.Cond := nil;

  try
    Branch.Cond := GingerParseExpr(RestAfterFirstWord(Cur.Value));
    Advance;
    Branch.Body := ParseBody(['elif', 'else', 'endif'], StopKW);
    SetLength(Branches, Length(Branches) + 1);
    Branches[High(Branches)] := Branch;
    Branch.Cond := nil; // ownership moved into Branches; don't double-free below

    while StopKW = 'elif' do
    begin
      Branch.Cond := GingerParseExpr(RestAfterFirstWord(Cur.Value));
      Advance;
      Branch.Body := ParseBody(['elif', 'else', 'endif'], StopKW);
      SetLength(Branches, Length(Branches) + 1);
      Branches[High(Branches)] := Branch;
      Branch.Cond := nil;
    end;

    if StopKW = 'else' then
    begin
      Advance;
      Branch.Cond := nil;
      Branch.Body := ParseBody(['endif'], StopKW);
      SetLength(Branches, Length(Branches) + 1);
      Branches[High(Branches)] := Branch;
    end;

    // ParseBody only returns with StopKeyword in the end-keyword set it was
    // given, so StopKW = 'endif' is guaranteed here.
    Advance; // consume "endif"
  except
    // Branch.Cond is only non-nil here if it was parsed but not yet moved
    // into Branches (the exception hit before that line); Branches itself
    // may already hold earlier, fully-parsed branches that also need
    // freeing, since no TGingerTplIf exists yet to own them.
    Branch.Cond.Free;
    FreeIfBranches(Branches);
    raise;
  end;

  Node := TGingerTplIf.Create;
  Node.Branches := Branches;
  Result := Node;
end;

function TTplParser.ParseFor: TGingerTplNode;
var
  Node: TGingerTplFor;
  HeaderTokens: TGingerExprTokenArray;
  InIdx: Integer;
  IterableTokens: TGingerExprTokenArray;
  AfterIterable: TGingerExprTokenArray;
  TestTokens: TGingerExprTokenArray;
  AfterTest: TGingerExprTokenArray;
  EndPos: Integer;
  VarTokens: TGingerExprTokenArray;
  VarSegments: TGingerExprTokenArrayArray;
  VarNames: array of string;
  I: Integer;
  Body, ElseBody: TGingerTplNodeArray;
  StopKW: string;
begin
  HeaderTokens := GingerLexExpr(RestAfterFirstWord(Cur.Value));
  Advance;

  if (Length(HeaderTokens) < 2) or (HeaderTokens[0].Kind <> etkName) then
    Fail('expected a loop variable name after "for"');

  InIdx := FindTopLevelIn(HeaderTokens, 1);
  if InIdx < 0 then
    Fail('expected "in" in a "for" loop header');

  // One or more comma-separated names ("for a, b, c in ...", ADR-0019
  // tuple unpacking) -- each must be a single bare name.
  VarTokens := Copy(HeaderTokens, 0, InIdx);
  SetLength(VarTokens, Length(VarTokens) + 1);
  VarTokens[High(VarTokens)] := HeaderTokens[High(HeaderTokens)]; // etkEOF, for SplitTopLevelCommas
  VarSegments := SplitTopLevelCommas(VarTokens);
  SetLength(VarNames, Length(VarSegments));
  for I := 0 to High(VarSegments) do
  begin
    if (High(VarSegments[I]) <> 1) or (VarSegments[I][0].Kind <> etkName) then
      Fail('expected a loop variable name after "for"');
    if VarSegments[I][0].Text = 'loop' then
      Fail('"loop" is a reserved name and cannot be used as a loop variable');
    VarNames[I] := VarSegments[I][0].Text;
  end;

  IterableTokens := Copy(HeaderTokens, InIdx + 1, Length(HeaderTokens) - (InIdx + 1));
  Node := TGingerTplFor.Create;
  try
    Node.VarNames := VarNames;
    // ADR-0032: parsed left to right, exactly like Jinja's own
    // recursive-descent parser, rather than pre-scanning for the keywords
    // "if"/"recursive" -- a blind scan can't tell the structural
    // "recursive" flag from a test expression that's just the bare name
    // "recursive" (e.g. a boolean variable). GingerParseIterableTokens
    // parses with WithCondExpr=False, so a bare "if" here always
    // introduces the inline filter clause below, never a ternary -- same
    // as Jinja's parse_tuple(with_condexpr=False, ...) for the iterable.
    Node.Iterable := GingerParseIterableTokens(IterableTokens, EndPos);
    AfterIterable := Copy(IterableTokens, EndPos, Length(IterableTokens) - EndPos);

    if (AfterIterable[0].Kind = etkName) and (AfterIterable[0].Text = 'if') then
    begin
      TestTokens := Copy(AfterIterable, 1, Length(AfterIterable) - 1);
      Node.Test := GingerParseExprTokensPartial(TestTokens, True, EndPos);
      AfterTest := Copy(TestTokens, EndPos, Length(TestTokens) - EndPos);
    end
    else
      AfterTest := AfterIterable;

    if (AfterTest[0].Kind = etkName) and (AfterTest[0].Text = 'recursive') then
      Node.Recursive := True // ADR-0033
    else if AfterTest[0].Kind <> etkEOF then
      Fail('unexpected "' + AfterTest[0].Text + '" in a "for" loop header');

    Body := ParseBody(['else', 'endfor'], StopKW);
    // Re-root onto Node.Body immediately -- ElseBody's own parse below can
    // still raise (e.g. truncated right after "{% else %}", before
    // "endfor"), and at that point Body is otherwise just a local var: the
    // outer except's Node.Free would never reach it, orphaning it (and
    // everything it holds) if it weren't already Node's.
    Node.Body := Body;
    if StopKW = 'else' then
    begin
      Advance;
      ElseBody := ParseBody(['endfor'], StopKW);
    end
    else
      ElseBody := [];
    Advance; // consume "endfor"

    Node.ElseBody := ElseBody;
  except
    // Node already owns whatever of Iterable/Body/ElseBody got assigned
    // before the exception (the rest stays nil); its destructor frees
    // exactly that, so a single Free is enough -- no TGingerTplFor exists
    // in Nodes yet for anything else to clean this up.
    Node.Free;
    raise;
  end;
  Result := Node;
end;

function TTplParser.ParseSet: TGingerTplNode;
var
  Node: TGingerTplSet;
  HeaderTokens, ExprTokens, TargetTokens: TGingerExprTokenArray;
  TargetSegments: TGingerExprTokenArrayArray;
  VarNames: array of string;
  StopKW: string;
  EqIdx, I: Integer;
begin
  HeaderTokens := GingerLexExpr(RestAfterFirstWord(Cur.Value));
  if (High(HeaderTokens) < 1) or (HeaderTokens[0].Kind <> etkName) then
    Fail('expected a name after "set"');

  Node := TGingerTplSet.Create;
  try
    EqIdx := FindTopLevelEquals(HeaderTokens);
    if EqIdx < 0 then
      TargetTokens := HeaderTokens // already ends in etkEOF
    else
    begin
      TargetTokens := Copy(HeaderTokens, 0, EqIdx);
      SetLength(TargetTokens, Length(TargetTokens) + 1);
      TargetTokens[High(TargetTokens)] := HeaderTokens[High(HeaderTokens)]; // etkEOF, for SplitTopLevelCommas
    end;

    // ADR-0050: one or more comma-separated names ("set a, b = ...")
    // for tuple-target unpacking, ground-truthed against real Jinja --
    // each target must be a single bare name when there's more than
    // one of them; combining a namespace-attribute target with
    // tuple-unpacking (real Jinja accepts "{% set ns.x, b = 1, 2 %}")
    // is an accepted, documented gap here, not implemented.
    TargetSegments := SplitTopLevelCommas(TargetTokens);
    SetLength(VarNames, Length(TargetSegments));
    for I := 0 to High(TargetSegments) do
    begin
      if (High(TargetSegments[I]) < 1) or (TargetSegments[I][0].Kind <> etkName) then
        Fail('expected a name after "set"');
      VarNames[I] := TargetSegments[I][0].Text;

      // ADR-0039: {% set name.attr ... %} -- a namespace attribute
      // target. Only one dot level is accepted, same as real Jinja --
      // ground-truthed: "{% set ns.a.b = 2 %}" is a parse error there
      // too ("expected token 'end of statement block', got '.'"), so a
      // second "." here falls straight through to the same "expected
      // '='" Fail below as the NEXT token after the attribute name,
      // matching that shape closely enough (exact wording isn't pinned
      // by any test -- this is an error path, not an output value).
      if High(TargetSegments[I]) > 1 then
      begin
        if Length(TargetSegments) > 1 then
          Fail('a namespace attribute target cannot be combined with tuple-unpacking "set" -- not supported');
        if (TargetSegments[I][1].Kind <> etkOp) or (TargetSegments[I][1].Text <> '.') then
          Fail('expected "=" after the name in "set"');
        if TargetSegments[I][2].Kind <> etkName then
          Fail('expected an attribute name after "." in "set"');
        Node.AttrName := TargetSegments[I][2].Text;
        if High(TargetSegments[I]) > 3 then
          Fail('expected "=" after the name in "set"');
      end;
    end;
    Node.VarNames := VarNames;

    if EqIdx < 0 then
    begin
      // {% set name[.attr] %} Body {% endset %} -- block form
      if Length(VarNames) > 1 then
        Fail('tuple-unpacking is not supported for block-form "set ... %} ... {% endset %}"');
      Advance;
      Node.Body := ParseBody(['endset'], StopKW);
      Advance; // consume "endset"
    end
    else
    begin
      // {% set name[.attr], ... = expr %} -- inline form
      ExprTokens := Copy(HeaderTokens, EqIdx + 1, Length(HeaderTokens) - (EqIdx + 1));
      Node.Expr := GingerParseExprTokens(ExprTokens);
      Advance; // consume the "set" statement; no end tag in this form
    end;
  except
    // Node already owns whatever of Expr/Body got assigned before the
    // exception; its destructor frees exactly that.
    Node.Free;
    raise;
  end;
  Result := Node;
end;

function TTplParser.ParseWith: TGingerTplNode;
var
  Node: TGingerTplWith;
  HeaderTokens: TGingerExprTokenArray;
  Segments: TGingerExprTokenArrayArray;
  SegTokens: TGingerExprTokenArray;
  I: Integer;
  StopKW: string;
begin
  HeaderTokens := GingerLexExpr(RestAfterFirstWord(Cur.Value));
  Advance;

  Node := TGingerTplWith.Create;
  try
    Segments := SplitTopLevelCommas(HeaderTokens);
    for I := 0 to High(Segments) do
    begin
      SegTokens := Segments[I];
      if (High(SegTokens) < 1) or (SegTokens[0].Kind <> etkName) or
         (SegTokens[1].Kind <> etkOp) or (SegTokens[1].Text <> '=') then
        Fail('expected "name = expr" in "with"');
      SetLength(Node.Names, Length(Node.Names) + 1);
      Node.Names[High(Node.Names)] := SegTokens[0].Text;
      SetLength(Node.Exprs, Length(Node.Exprs) + 1);
      Node.Exprs[High(Node.Exprs)] :=
        GingerParseExprTokens(Copy(SegTokens, 2, Length(SegTokens) - 2));
    end;

    Node.Body := ParseBody(['endwith'], StopKW);
    Advance; // consume "endwith"
  except
    Node.Free;
    raise;
  end;
  Result := Node;
end;

function TTplParser.ParseAutoescape: TGingerTplNode;
var
  Node: TGingerTplAutoescape;
  StopKW: string;
begin
  Node := TGingerTplAutoescape.Create;
  try
    Node.Expr := GingerParseExpr(RestAfterFirstWord(Cur.Value));
    Advance;
    Node.Body := ParseBody(['endautoescape'], StopKW);
    Advance; // consume "endautoescape"
  except
    Node.Free;
    raise;
  end;
  Result := Node;
end;

// ADR-0048: "$filter" is the reserved operand name GingerRender.pas binds
// Body's own rendered text to -- never producible from real template
// source (the "$" isn't a valid identifier character anywhere in
// GingerExprLexer.pas), so it can never collide with a real variable.
function TTplParser.ParseFilterBlock: TGingerTplNode;
var
  Node: TGingerTplFilterBlock;
  Placeholder: TGingerNameNode;
  StopKW: string;
begin
  Node := TGingerTplFilterBlock.Create;
  try
    Placeholder := TGingerNameNode.Create;
    Placeholder.Name := '$filter';
    Node.FilterChain := GingerParseFilterChain(RestAfterFirstWord(Cur.Value), Placeholder);
    Advance;
    Node.Body := ParseBody(['endfilter'], StopKW);
    Advance; // consume "endfilter"
  except
    Node.Free;
    raise;
  end;
  Result := Node;
end;

function TTplParser.ParseBlock: TGingerTplNode;
var
  Node: TGingerTplBlock;
  HeaderTokens: TGingerExprTokenArray;
  StopKW: string;
begin
  HeaderTokens := GingerLexExpr(RestAfterFirstWord(Cur.Value));
  if HeaderTokens[0].Kind <> etkName then
    Fail('expected a name after "block"');
  // "scoped" is accepted and ignored: a Ginger block already sees
  // whatever's in scope at its render site unconditionally (ADR-0007),
  // so there is no restricted-scope case for "scoped" to lift (ADR-0012).
  if (HeaderTokens[1].Kind = etkName) and (HeaderTokens[1].Text = 'scoped') then
  begin
    if HeaderTokens[2].Kind <> etkEOF then
      Fail('unexpected tokens after "scoped" in "block"');
  end
  else if HeaderTokens[1].Kind <> etkEOF then
    Fail('expected a single name after "block" (optionally followed by "scoped")');

  Node := TGingerTplBlock.Create;
  try
    Node.BlockName := HeaderTokens[0].Text;
    Advance;
    Node.Body := ParseBody(['endblock'], StopKW);
    Advance; // consume "endblock" (a trailing name after it, if any, is ignored)
  except
    Node.Free;
    raise;
  end;
  Result := Node;
end;

function TTplParser.ParseInclude: TGingerTplNode;
var
  Node: TGingerTplInclude;
begin
  Node := TGingerTplInclude.Create;
  try
    Node.NameExpr := GingerParseExpr(RestAfterFirstWord(Cur.Value));
    Advance;
  except
    Node.Free;
    raise;
  end;
  Result := Node;
end;

function TTplParser.ParseMacro: TGingerTplNode;
var
  Node: TGingerTplMacro;
  HeaderTokens, ParamToks, SegTokens: TGingerExprTokenArray;
  Segments: TGingerExprTokenArrayArray;
  Depth, I, CloseIdx: Integer;
  StopKW: string;
begin
  HeaderTokens := GingerLexExpr(RestAfterFirstWord(Cur.Value));
  if (HeaderTokens[0].Kind <> etkName) or (HeaderTokens[1].Kind <> etkOp) or
     (HeaderTokens[1].Text <> '(') then
    Fail('expected "name(...)" after "macro"');

  Node := TGingerTplMacro.Create;
  try
    Node.Name := HeaderTokens[0].Text;

    Depth := 1;
    CloseIdx := -1;
    for I := 2 to High(HeaderTokens) - 1 do
    begin
      if HeaderTokens[I].Kind = etkOp then
      begin
        if TextIsOneOf(HeaderTokens[I].Text, ['(', '[', '{']) then
          Inc(Depth)
        else if TextIsOneOf(HeaderTokens[I].Text, [')', ']', '}']) then
        begin
          Dec(Depth);
          if Depth = 0 then
          begin
            CloseIdx := I;
            Break;
          end;
        end;
      end;
    end;
    if CloseIdx < 0 then Fail('unterminated parameter list in "macro"');
    if HeaderTokens[CloseIdx + 1].Kind <> etkEOF then
      Fail('unexpected tokens after the parameter list in "macro"');

    ParamToks := Copy(HeaderTokens, 2, CloseIdx - 2);
    SetLength(ParamToks, Length(ParamToks) + 1);
    ParamToks[High(ParamToks)] := HeaderTokens[High(HeaderTokens)]; // eof

    Segments := SplitTopLevelCommas(ParamToks);
    for I := 0 to High(Segments) do
    begin
      SegTokens := Segments[I];
      if (High(SegTokens) < 0) or (SegTokens[0].Kind <> etkName) then
        Fail('expected a parameter name in "macro"');
      SetLength(Node.ParamNames, Length(Node.ParamNames) + 1);
      SetLength(Node.ParamDefaults, Length(Node.ParamDefaults) + 1);
      Node.ParamNames[High(Node.ParamNames)] := SegTokens[0].Text;
      if SegTokens[1].Kind = etkEOF then
        Node.ParamDefaults[High(Node.ParamDefaults)] := nil
      else if (SegTokens[1].Kind = etkOp) and (SegTokens[1].Text = '=') then
        Node.ParamDefaults[High(Node.ParamDefaults)] :=
          GingerParseExprTokens(Copy(SegTokens, 2, Length(SegTokens) - 2))
      else
        Fail('expected "=" after a parameter name in "macro"');
    end;

    Advance;
    Node.Body := ParseBody(['endmacro'], StopKW);
    Advance; // consume "endmacro"
  except
    Node.Free;
    raise;
  end;
  Result := Node;
end;

function TTplParser.ParseImport: TGingerTplNode;
var
  Node: TGingerTplImport;
  HeaderTokens, NameToks: TGingerExprTokenArray;
  AsIdx: Integer;
begin
  HeaderTokens := GingerLexExpr(RestAfterFirstWord(Cur.Value));
  Node := TGingerTplImport.Create;
  try
    AsIdx := FindTopLevelName(HeaderTokens, 0, 'as');
    if AsIdx < 0 then Fail('expected "as name" in "import"');

    NameToks := Copy(HeaderTokens, 0, AsIdx);
    SetLength(NameToks, Length(NameToks) + 1);
    NameToks[High(NameToks)] := HeaderTokens[High(HeaderTokens)]; // eof
    Node.NameExpr := GingerParseExprTokens(NameToks);

    if HeaderTokens[AsIdx + 1].Kind <> etkName then
      Fail('expected a name after "as" in "import"');
    Node.Alias := HeaderTokens[AsIdx + 1].Text;
    if HeaderTokens[AsIdx + 2].Kind <> etkEOF then
      Fail('unexpected tokens after the alias in "import"');

    Advance;
  except
    Node.Free;
    raise;
  end;
  Result := Node;
end;

function TTplParser.ParseFromImport: TGingerTplNode;
var
  Node: TGingerTplFromImport;
  HeaderTokens, NameToks, ListToks, SegTokens: TGingerExprTokenArray;
  Segments: TGingerExprTokenArrayArray;
  ImportIdx, I: Integer;
begin
  HeaderTokens := GingerLexExpr(RestAfterFirstWord(Cur.Value));
  Node := TGingerTplFromImport.Create;
  try
    ImportIdx := FindTopLevelName(HeaderTokens, 0, 'import');
    if ImportIdx < 0 then Fail('expected "import name, ..." in "from"');

    NameToks := Copy(HeaderTokens, 0, ImportIdx);
    SetLength(NameToks, Length(NameToks) + 1);
    NameToks[High(NameToks)] := HeaderTokens[High(HeaderTokens)]; // eof
    Node.NameExpr := GingerParseExprTokens(NameToks);

    ListToks := Copy(HeaderTokens, ImportIdx + 1, Length(HeaderTokens) - (ImportIdx + 1));
    Segments := SplitTopLevelCommas(ListToks);
    if Length(Segments) = 0 then
      Fail('expected at least one name after "import" in "from"');
    for I := 0 to High(Segments) do
    begin
      SegTokens := Segments[I];
      if (High(SegTokens) < 0) or (SegTokens[0].Kind <> etkName) then
        Fail('expected a name in "from ... import"');
      // ADR-0035: ground-truthed as a pure parse-time check, independent
      // of whether the named template even exists -- upstream's own
      // TemplateAssertionError fires on the *source* name being
      // imported, never the local alias (`import pub as _p` is fine;
      // `import _m as y` still raises), so this must run against
      // SegTokens[0].Text, not whatever alias follows.
      if (Length(SegTokens[0].Text) > 0) and (SegTokens[0].Text[1] = '_') then
        Fail('names starting with an underscore cannot be imported');
      SetLength(Node.ImportNames, Length(Node.ImportNames) + 1);
      SetLength(Node.ImportAliases, Length(Node.ImportAliases) + 1);
      Node.ImportNames[High(Node.ImportNames)] := SegTokens[0].Text;
      if SegTokens[1].Kind = etkEOF then
        Node.ImportAliases[High(Node.ImportAliases)] := ''
      else if (SegTokens[1].Kind = etkName) and (SegTokens[1].Text = 'as') then
      begin
        if SegTokens[2].Kind <> etkName then
          Fail('expected a name after "as" in "from ... import"');
        Node.ImportAliases[High(Node.ImportAliases)] := SegTokens[2].Text;
        if SegTokens[3].Kind <> etkEOF then
          Fail('unexpected tokens after an alias in "from ... import"');
      end
      else
        Fail('expected "as name" or a comma in "from ... import"');
    end;

    Advance;
  except
    Node.Free;
    raise;
  end;
  Result := Node;
end;

function TTplParser.ParseCallBlock: TGingerTplNode;
var
  Node: TGingerTplCallBlock;
  HeaderTokens, ParamToks, SegTokens, CallExprToks: TGingerExprTokenArray;
  Segments: TGingerExprTokenArrayArray;
  Depth, I, CloseIdx: Integer;
  CallNode: TGingerNode;
  StopKW: string;
begin
  HeaderTokens := GingerLexExpr(RestAfterFirstWord(Cur.Value));

  Node := TGingerTplCallBlock.Create;
  try
    if (HeaderTokens[0].Kind = etkOp) and (HeaderTokens[0].Text = '(') then
    begin
      Depth := 1;
      CloseIdx := -1;
      for I := 1 to High(HeaderTokens) - 1 do
      begin
        if HeaderTokens[I].Kind = etkOp then
        begin
          if TextIsOneOf(HeaderTokens[I].Text, ['(', '[', '{']) then
            Inc(Depth)
          else if TextIsOneOf(HeaderTokens[I].Text, [')', ']', '}']) then
          begin
            Dec(Depth);
            if Depth = 0 then
            begin
              CloseIdx := I;
              Break;
            end;
          end;
        end;
      end;
      if CloseIdx < 0 then Fail('unterminated parameter list in "call"');

      ParamToks := Copy(HeaderTokens, 1, CloseIdx - 1);
      SetLength(ParamToks, Length(ParamToks) + 1);
      ParamToks[High(ParamToks)] := HeaderTokens[High(HeaderTokens)]; // eof

      Segments := SplitTopLevelCommas(ParamToks);
      for I := 0 to High(Segments) do
      begin
        SegTokens := Segments[I];
        if (High(SegTokens) < 0) or (SegTokens[0].Kind <> etkName) then
          Fail('expected a parameter name in "call(...)"');
        SetLength(Node.ParamNames, Length(Node.ParamNames) + 1);
        SetLength(Node.ParamDefaults, Length(Node.ParamDefaults) + 1);
        Node.ParamNames[High(Node.ParamNames)] := SegTokens[0].Text;
        if SegTokens[1].Kind = etkEOF then
          Node.ParamDefaults[High(Node.ParamDefaults)] := nil
        else if (SegTokens[1].Kind = etkOp) and (SegTokens[1].Text = '=') then
          Node.ParamDefaults[High(Node.ParamDefaults)] :=
            GingerParseExprTokens(Copy(SegTokens, 2, Length(SegTokens) - 2))
        else
          Fail('expected "=" after a parameter name in "call(...)"');
      end;

      CallExprToks := Copy(HeaderTokens, CloseIdx + 1, Length(HeaderTokens) - (CloseIdx + 1));
    end
    else
      CallExprToks := HeaderTokens;

    CallNode := GingerParseExprTokens(CallExprToks);
    if not (CallNode is TGingerCall) then
    begin
      CallNode.Free;
      Fail('{% call %} must call a macro, e.g. "{% call foo(x) %}"');
    end;
    Node.CallExpr := CallNode;

    Advance;
    Node.Body := ParseBody(['endcall'], StopKW);
    Advance; // consume "endcall"
  except
    Node.Free;
    raise;
  end;
  Result := Node;
end;

// Real Jinja raises "block 'name' defined twice" at compile time
// whenever the same block name appears more than once anywhere in one
// template's own tree -- including nested inside if/for/with/set's
// block form and inside another block's own body -- without ever
// evaluating which branch would actually run at render time (verified
// against jinja2/compiler.py's visit_Template, which walks
// node.find_all(nodes.Block) unconditionally). ADR-0008 assumed
// "first occurrence wins" instead, without checking upstream, and
// that assumption masked a real bug once ADR-0014 added
// RegisterOwnBlocks: a *standalone*, non-extending template with a
// duplicate name split across an if/else used to silently always
// render whichever branch's body text came first, regardless of
// which branch the condition actually picked (ADR-0017).
procedure CheckNoDuplicateBlockNames(const Nodes: TGingerTplNodeArray);
var
  Seen: array of string;

  procedure Walk(const Ns: TGingerTplNodeArray);
  var
    I, J: Integer;
  begin
    for I := 0 to High(Ns) do
    begin
      if Ns[I] is TGingerTplBlock then
      begin
        for J := 0 to High(Seen) do
          if Seen[J] = TGingerTplBlock(Ns[I]).BlockName then
            raise EGingerTemplateParseError.Create(
              'Ginger: block ''' + TGingerTplBlock(Ns[I]).BlockName + ''' defined twice');
        SetLength(Seen, Length(Seen) + 1);
        Seen[High(Seen)] := TGingerTplBlock(Ns[I]).BlockName;
        Walk(TGingerTplBlock(Ns[I]).Body);
      end
      else if Ns[I] is TGingerTplIf then
      begin
        for J := 0 to High(TGingerTplIf(Ns[I]).Branches) do
          Walk(TGingerTplIf(Ns[I]).Branches[J].Body);
      end
      else if Ns[I] is TGingerTplFor then
      begin
        Walk(TGingerTplFor(Ns[I]).Body);
        Walk(TGingerTplFor(Ns[I]).ElseBody);
      end
      else if Ns[I] is TGingerTplWith then
        Walk(TGingerTplWith(Ns[I]).Body)
      else if Ns[I] is TGingerTplAutoescape then
        Walk(TGingerTplAutoescape(Ns[I]).Body)
      else if Ns[I] is TGingerTplSet then
        Walk(TGingerTplSet(Ns[I]).Body)
      else if Ns[I] is TGingerTplFilterBlock then
        Walk(TGingerTplFilterBlock(Ns[I]).Body);
    end;
  end;

begin
  Walk(Nodes);
end;

// Moves this template's own *top-level* {% macro %}/{% import %}/
// {% from import %}/{% set %} (either form) nodes out of Nodes and
// into Ext.Preamble, nilling the moved slots so a later
// FreeTplNodes(Nodes) does not double-free them. Deliberately not
// recursive -- a macro/import/set nested inside an if/for/with here
// is still ordinary non-block content once the template extends
// something, discarded exactly as before (ADR-0018 only restores the
// top-level case real Jinja templates actually rely on: "extend
// layout, then {% from "forms" import field %}, then call it inside
// a block" and "{% extends "layout" %}{% set active_page = ... %}").
// Must run *after* CollectBlocks has already moved any {% block %}
// nested inside a block-form {% set %}'s Body out to Ext -- otherwise
// moving that set node here first would take the nested block with
// it, dropping it from the override chain entirely (the bug the
// ADR-0018 fix corrected; see ParseExtends's call order).
procedure ExtractPreamble(Nodes: TGingerTplNodeArray; Ext: TGingerTplExtends);
var
  I: Integer;
begin
  for I := 0 to High(Nodes) do
    if (Nodes[I] is TGingerTplMacro) or (Nodes[I] is TGingerTplImport) or
       (Nodes[I] is TGingerTplFromImport) or (Nodes[I] is TGingerTplSet) then
    begin
      SetLength(Ext.Preamble, Length(Ext.Preamble) + 1);
      Ext.Preamble[High(Ext.Preamble)] := Nodes[I];
      Nodes[I] := nil;
    end;
end;

// Recursively finds every {% block %} in Nodes -- including ones nested
// inside {% if %}/{% for %}/{% with %}/{% set %}'s block form, and
// inside another {% block %}'s own body (ADR-0012) -- and moves each
// one's Body into Ext's (BlockNames, BlockBodies), consuming it (Body
// set to nil) so Nodes can still be freed safely afterwards.
//
// The AlreadyHave branch below is dead code as of ADR-0017: a name
// repeating anywhere in one template, if/else branches included, is
// now a parse-time error (CheckNoDuplicateBlockNames, called before
// this), matching real Jinja's own "block 'name' defined twice" --
// not the "first occurrence wins" this comment originally described
// and ADR-0008 originally decided, which was never checked against
// upstream and turned out to be wrong. Left in as a defensive
// fallback; kept, not removed, since CheckNoDuplicateBlockNames and
// this function's own traversal are two separate walks and any future
// change to either should fail safe rather than silently reintroduce
// the bug ADR-0017 fixed.
procedure CollectBlocks(const Nodes: TGingerTplNodeArray; Ext: TGingerTplExtends);
var
  I, J: Integer;
  Blk: TGingerTplBlock;
  AlreadyHave: Boolean;
begin
  for I := 0 to High(Nodes) do
  begin
    if Nodes[I] is TGingerTplBlock then
    begin
      Blk := TGingerTplBlock(Nodes[I]);
      AlreadyHave := False;
      for J := 0 to High(Ext.BlockNames) do
        if Ext.BlockNames[J] = Blk.BlockName then
        begin
          AlreadyHave := True;
          Break;
        end;
      if not AlreadyHave then
      begin
        SetLength(Ext.BlockNames, Length(Ext.BlockNames) + 1);
        SetLength(Ext.BlockBodies, Length(Ext.BlockBodies) + 1);
        Ext.BlockNames[High(Ext.BlockNames)] := Blk.BlockName;
        Ext.BlockBodies[High(Ext.BlockBodies)] := Blk.Body;
        // A block nested inside this one (block-inside-block, ADR-0012)
        // still needs its own chance to be collected under *its* name --
        // Ext.BlockBodies[...] is the same array Blk.Body already is
        // (dynamic array assignment shares the reference), so this
        // walks the body Ext now owns, before Blk's own reference to it
        // is cleared below.
        CollectBlocks(Ext.BlockBodies[High(Ext.BlockBodies)], Ext);
        Blk.Body := nil; // ownership moved into Ext; avoid a double free
      end
      else
        CollectBlocks(Blk.Body, Ext);
    end
    else if Nodes[I] is TGingerTplIf then
    begin
      for J := 0 to High(TGingerTplIf(Nodes[I]).Branches) do
        CollectBlocks(TGingerTplIf(Nodes[I]).Branches[J].Body, Ext);
    end
    else if Nodes[I] is TGingerTplFor then
    begin
      CollectBlocks(TGingerTplFor(Nodes[I]).Body, Ext);
      CollectBlocks(TGingerTplFor(Nodes[I]).ElseBody, Ext);
    end
    else if Nodes[I] is TGingerTplWith then
      CollectBlocks(TGingerTplWith(Nodes[I]).Body, Ext)
    else if Nodes[I] is TGingerTplAutoescape then
      CollectBlocks(TGingerTplAutoescape(Nodes[I]).Body, Ext)
    else if Nodes[I] is TGingerTplSet then
      // Only the block form ({% set x %}...{% endset %}) has a Body;
      // the inline form's Body is always empty (ADR-0013).
      CollectBlocks(TGingerTplSet(Nodes[I]).Body, Ext)
    else if Nodes[I] is TGingerTplFilterBlock then
      CollectBlocks(TGingerTplFilterBlock(Nodes[I]).Body, Ext);
  end;
end;

function TTplParser.ParseExtends: TGingerTplNode;
var
  Node: TGingerTplExtends;
  Rest: TGingerTplNodeArray;
  StopKW: string;
begin
  Node := TGingerTplExtends.Create;
  try
    Node.ParentExpr := GingerParseExpr(RestAfterFirstWord(Cur.Value));
    Advance;
    Rest := ParseBody([], StopKW);
    CheckNoDuplicateBlockNames(Rest);
    // Anything other than a {% block %} -- found anywhere, including
    // nested inside if/for -- produces no output once a template extends
    // something (ADR-0007/0008), so the whole tree is freed once every
    // block body has been moved out of it.
    CollectBlocks(Rest, Node);
    // Must run *after* CollectBlocks: a block-form {% set %} (e.g.
    // "{% set wrapper %}[...{% block inner %}...{% endblock %}...]
    // {% endset %}") can have a {% block %} nested in its own Body.
    // CollectBlocks already finds and moves that out (nilling just
    // that slot, leaving the set node and its surrounding literal
    // content otherwise intact) before ExtractPreamble ever sees the
    // set node, so moving the now-block-free set node into the
    // preamble here cannot drop that nested block from the override
    // chain (ADR-0018 fix -- running this first was a real bug).
    ExtractPreamble(Rest, Node);
    FreeTplNodes(Rest);
  except
    FreeTplNodes(Rest);
    Node.Free;
    raise;
  end;
  Result := Node;
end;

// Real Jinja's keep_trailing_newline=False (the only mode Ginger supports)
// strips exactly one trailing newline from the *source*, before lexing --
// not one from the rendered output afterwards. The distinction matters as
// soon as TrimBlocks is in play: TrimBlocks consumes a source newline
// during lexing, so a newline that's merely the last character of some
// mid-template line (e.g. right before a closing "{% endfor %}") can end
// up last in the rendered text even though it was never the template's
// own trailing line. Stripping here, before GingerLex ever sees Source,
// is what keeps that newline distinct from "{% endfor %}"'s own trailing
// line and matches Jinja exactly (ground-truthed: trim_blocks=True on
// "{% for x in items %}\n{{ x }}\n{% endfor %}\n" with items=['a','b']
// renders 'a\nb\n', not 'a\nb' -- the middle newlines are content, only
// the source's own final one is ever eligible to be stripped).
function StripOneTrailingNewline(const Source: string): string;
var
  L: Integer;
begin
  L := Length(Source);
  if (L >= 2) and (Source[L] = #10) and (Source[L - 1] = #13) then
    Result := Copy(Source, 1, L - 2)
  else if (L >= 1) and (Source[L] = #10) then
    Result := Copy(Source, 1, L - 1)
  else
    Result := Source;
end;

function GingerParseTemplate(const Source: string; TrimBlocks: Boolean = False;
  LstripBlocks: Boolean = False): TGingerTplNodeArray;
var
  P: TTplParser;
  StopKW: string;
begin
  P := TTplParser.Create(GingerLex(StripOneTrailingNewline(Source), TrimBlocks, LstripBlocks));
  try
    // Real Jinja allows whitespace-only text before {% extends %} (common
    // when the tag sits on its own line); only non-whitespace content
    // before it is rejected (TestExtendsMustBeFirstTagIsAnError). Peeking
    // at the next token without consuming it first means a template that
    // is genuinely just whitespace, or whitespace followed by anything
    // other than {% extends %}, is never silently altered.
    if (P.Cur.Kind = tkText) and (Trim(P.Cur.Value) = '') and
       (P.Pos < High(P.Tokens)) and (P.Tokens[P.Pos + 1].Kind = tkStatement) and
       (FirstWord(P.Tokens[P.Pos + 1].Value) = 'extends') then
      P.Advance;
    if (P.Cur.Kind = tkStatement) and (FirstWord(P.Cur.Value) = 'extends') then
      Result := [P.ParseExtends]
    else
    begin
      Result := P.ParseBody([], StopKW);
      try
        CheckNoDuplicateBlockNames(Result);
      except
        FreeTplNodes(Result);
        raise;
      end;
    end;
  finally
    P.Free;
  end;
end;

end.
