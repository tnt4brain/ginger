unit GingerParser;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerExprLexer, GingerAst;

type
  EGingerParseError = class(Exception);

// Parses the raw inner text of one {{ ... }} tag (as produced by GingerLexer)
// into an expression AST. A bare top-level comma list is accepted and
// produces a TGingerTuple, same as Jinja's own "{{ 1, 2 }}" => (1, 2).
function GingerParseExpr(const Source: string): TGingerNode;

// Same as GingerParseExpr, but over an already-tokenized slice. Used by
// GingerTemplateParser wherever a tag header is tokenized once and a
// sub-range of it (an already-isolated single expression, requiring the
// whole slice to be consumed -- e.g. "{% set %}"'s Expr, a "{% with %}"
// binding's value, a "{% call %}"'s callee) needs full, unrestricted
// parsing. Does NOT handle "{% for %}"'s iterable -- see
// GingerParseIterableTokens below, needed there specifically because the
// iterable must not be required to consume the whole slice (an inline
// "if"/"recursive" clause can follow it) and must disable ternary syntax
// at its own top level (ADR-0032).
function GingerParseExprTokens(const Tokens: TGingerExprTokenArray): TGingerNode;

// ADR-0032: parses a single expression (no bare top-level tuple) starting
// at Tokens[0], WITHOUT requiring the whole array to be consumed, and
// reports in EndPos the index of the first unconsumed token. WithCondExpr
// mirrors Jinja's parse_expression(with_condexpr=...): False means a bare
// "a if b [else c]" is not read as a ternary here, so the "if" is left for
// the caller (a for-loop's inline filter clause) to see untouched -- a
// nested ternary inside parens is unaffected, since that recurses into a
// fresh ParseExpression call with the default True. Used by
// GingerTemplateParser to split a "{% for %}" header's iterable/test/
// recursive parts by genuinely parsing them left to right (like Jinja's own
// recursive-descent parser does), instead of pre-scanning for the keywords
// "if"/"recursive", which cannot tell "recursive" used as the structural
// flag from "recursive" used as a plain test expression (e.g. a boolean
// variable literally named "recursive").
function GingerParseExprTokensPartial(const Tokens: TGingerExprTokenArray;
  WithCondExpr: Boolean; out EndPos: Integer): TGingerNode;

// Same idea as GingerParseExprTokensPartial, but for a for-loop's iterable,
// which (like Jinja's parse_tuple) may itself be a bare, unparenthesized
// top-level tuple ("{% for x in 1, 2, 3 %}") and is always parsed with
// WithCondExpr=False.
function GingerParseIterableTokens(const Tokens: TGingerExprTokenArray;
  out EndPos: Integer): TGingerNode;

implementation

type
  TParser = class
  private
    Tokens: TGingerExprTokenArray;
    Pos: Integer;

    function Cur: TGingerExprToken;
    function PeekTok(Offset: Integer): TGingerExprToken;
    procedure Advance;
    function CurIsOp(const S: string): Boolean;
    function CurIsName(const S: string): Boolean;
    procedure ExpectOp(const S: string);
    function ExpectName: string;
    procedure Fail(const Msg: string);

    function ParseTupleOrExpr(ExplicitParens, TopLevel: Boolean;
      WithCondExpr: Boolean = True; const ExtraEndName: string = ''): TGingerNode;
    function ParseExpression(WithCondExpr: Boolean = True): TGingerNode;
    function ParseOr: TGingerNode;
    function ParseAnd: TGingerNode;
    function ParseNot: TGingerNode;
    function ParseCompare: TGingerNode;
    function ParseMath1: TGingerNode;
    function ParseConcat: TGingerNode;
    function ParseMath2: TGingerNode;
    function ParsePow: TGingerNode;
    function ParseUnary(WithFilter: Boolean): TGingerNode;
    function ParsePrimary: TGingerNode;
    function ParsePostfix(Node: TGingerNode): TGingerNode;
    function ParseFilterExpr(Node: TGingerNode): TGingerNode;
    function ParseSubscript(Node: TGingerNode): TGingerNode;
    function ParseSubscribed: TGingerNode;
    function ParseCallArgs: TGingerArgs;
    function ParseListLiteral: TGingerNode;
    function ParseDictLiteral: TGingerNode;
  public
    constructor Create(const ATokens: TGingerExprTokenArray);
    function ParseTop: TGingerNode;
    function CurrentPos: Integer;
  end;

function MakeConst(Kind: TGingerConstKind): TGingerConst;
begin
  Result := TGingerConst.Create;
  Result.Kind := Kind;
end;

{ TParser }

constructor TParser.Create(const ATokens: TGingerExprTokenArray);
begin
  inherited Create;
  Tokens := ATokens;
  Pos := 0;
end;

function TParser.Cur: TGingerExprToken;
begin
  Result := Tokens[Pos];
end;

function TParser.CurrentPos: Integer;
begin
  Result := Pos;
end;

function TParser.PeekTok(Offset: Integer): TGingerExprToken;
begin
  if Pos + Offset < Length(Tokens) then
    Result := Tokens[Pos + Offset]
  else
    Result := Tokens[High(Tokens)]; // the trailing etkEOF sentinel
end;

procedure TParser.Advance;
begin
  if Pos < High(Tokens) then Inc(Pos);
end;

function TParser.CurIsOp(const S: string): Boolean;
begin
  Result := (Cur.Kind = etkOp) and (Cur.Text = S);
end;

function TParser.CurIsName(const S: string): Boolean;
begin
  Result := (Cur.Kind = etkName) and (Cur.Text = S);
end;

procedure TParser.ExpectOp(const S: string);
begin
  if not CurIsOp(S) then
    Fail('expected "' + S + '" but found "' + Cur.Text + '"');
  Advance;
end;

function TParser.ExpectName: string;
begin
  if Cur.Kind <> etkName then
    Fail('expected a name but found "' + Cur.Text + '"');
  Result := Cur.Text;
  Advance;
end;

procedure TParser.Fail(const Msg: string);
begin
  raise EGingerParseError.Create('Ginger: ' + Msg);
end;

function TParser.ParseTop: TGingerNode;
begin
  Result := ParseTupleOrExpr(False, True);
  if Cur.Kind <> etkEOF then
    Fail('unexpected trailing token "' + Cur.Text + '"');
end;

function TParser.ParseTupleOrExpr(ExplicitParens, TopLevel: Boolean;
  WithCondExpr: Boolean; const ExtraEndName: string): TGingerNode;
var
  Args: TGingerNodeArray;
  IsTuple: Boolean;
  Tup: TGingerTuple;

  function AtTupleEnd: Boolean;
  begin
    if TopLevel then
      Result := Cur.Kind = etkEOF
    else
      Result := CurIsOp(')');
    // ADR-0033: upstream's extra_end_rules (parse_tuple) is checked only
    // right after a comma is consumed -- Length(Args) > 0 here means at
    // least one comma already went by this loop. A bare "recursive" as
    // the very first token (no comma yet) is never iterable-filter
    // business; it would just be an ordinary (if odd) expression.
    if not Result and (Length(Args) > 0) and (ExtraEndName <> '') and
       CurIsName(ExtraEndName) then
      Result := True;
  end;

begin
  Args := [];
  IsTuple := False;
  while True do
  begin
    if Length(Args) > 0 then ExpectOp(',');
    if AtTupleEnd then Break;
    SetLength(Args, Length(Args) + 1);
    Args[High(Args)] := ParseExpression(WithCondExpr);
    if CurIsOp(',') then
      IsTuple := True
    else
      Break;
  end;

  if not IsTuple then
  begin
    if Length(Args) > 0 then Exit(Args[0]);
    if not ExplicitParens then Fail('expected an expression');
  end;

  Tup := TGingerTuple.Create;
  Tup.Items := Args;
  Result := Tup;
end;

// condexpr: ThenExpr if Test else ElseExpr
function TParser.ParseExpression(WithCondExpr: Boolean): TGingerNode;
var
  ThenExpr, TestExpr, ElseExpr: TGingerNode;
  Node: TGingerCondExpr;
begin
  Result := ParseOr;
  if not WithCondExpr then Exit;
  while CurIsName('if') do
  begin
    Advance;
    ThenExpr := Result;
    TestExpr := ParseOr;
    if CurIsName('else') then
    begin
      Advance;
      ElseExpr := ParseExpression(); // same note as ParseNot: parens required to recurse
    end
    else
      ElseExpr := nil;
    Node := TGingerCondExpr.Create;
    Node.Test := TestExpr;
    Node.ThenExpr := ThenExpr;
    Node.ElseExpr := ElseExpr;
    Result := Node;
  end;
end;

function TParser.ParseOr: TGingerNode;
var
  B: TGingerBinary;
begin
  Result := ParseAnd;
  while CurIsName('or') do
  begin
    Advance;
    B := TGingerBinary.Create;
    B.Op := 'or';
    B.Left := Result;
    B.Right := ParseAnd;
    Result := B;
  end;
end;

function TParser.ParseAnd: TGingerNode;
var
  B: TGingerBinary;
begin
  Result := ParseNot;
  while CurIsName('and') do
  begin
    Advance;
    B := TGingerBinary.Create;
    B.Op := 'and';
    B.Left := Result;
    B.Right := ParseNot;
    Result := B;
  end;
end;

function TParser.ParseNot: TGingerNode;
var
  U: TGingerUnary;
begin
  if CurIsName('not') then
  begin
    Advance;
    U := TGingerUnary.Create;
    U.Op := 'not';
    // Bare "ParseNot" here (no parens) would read this function's own
    // Result variable instead of recursing - needs the parens to call it.
    U.Operand := ParseNot();
    Result := U;
  end
  else
    Result := ParseCompare;
end;

function TParser.ParseCompare: TGingerNode;
var
  Left: TGingerNode;
  Ops: array of string;
  Comparators: TGingerNodeArray;
  OpName: string;
  Cmp: TGingerCompare;
begin
  Left := ParseMath1;
  Ops := [];
  Comparators := [];
  while True do
  begin
    OpName := '';
    if CurIsOp('==') then OpName := 'eq'
    else if CurIsOp('!=') then OpName := 'ne'
    else if CurIsOp('<=') then OpName := 'lte'
    else if CurIsOp('>=') then OpName := 'gte'
    else if CurIsOp('<') then OpName := 'lt'
    else if CurIsOp('>') then OpName := 'gt';

    if OpName <> '' then
    begin
      Advance;
      SetLength(Ops, Length(Ops) + 1);
      Ops[High(Ops)] := OpName;
      SetLength(Comparators, Length(Comparators) + 1);
      Comparators[High(Comparators)] := ParseMath1;
    end
    else if CurIsName('in') then
    begin
      Advance;
      SetLength(Ops, Length(Ops) + 1);
      Ops[High(Ops)] := 'in';
      SetLength(Comparators, Length(Comparators) + 1);
      Comparators[High(Comparators)] := ParseMath1;
    end
    else if CurIsName('not') and (PeekTok(1).Kind = etkName) and (PeekTok(1).Text = 'in') then
    begin
      Advance;
      Advance;
      SetLength(Ops, Length(Ops) + 1);
      Ops[High(Ops)] := 'notin';
      SetLength(Comparators, Length(Comparators) + 1);
      Comparators[High(Comparators)] := ParseMath1;
    end
    else
      Break;
  end;

  if Length(Ops) = 0 then
    Result := Left
  else
  begin
    Cmp := TGingerCompare.Create;
    Cmp.Left := Left;
    Cmp.Ops := Ops;
    Cmp.Comparators := Comparators;
    Result := Cmp;
  end;
end;

function TParser.ParseMath1: TGingerNode;
var
  OpName: string;
  B: TGingerBinary;
begin
  Result := ParseConcat;
  while CurIsOp('+') or CurIsOp('-') do
  begin
    if CurIsOp('+') then OpName := 'add' else OpName := 'sub';
    Advance;
    B := TGingerBinary.Create;
    B.Op := OpName;
    B.Left := Result;
    B.Right := ParseConcat;
    Result := B;
  end;
end;

function TParser.ParseConcat: TGingerNode;
var
  B: TGingerBinary;
begin
  Result := ParseMath2;
  while CurIsOp('~') do
  begin
    Advance;
    B := TGingerBinary.Create;
    B.Op := 'concat';
    B.Left := Result;
    B.Right := ParseMath2;
    Result := B;
  end;
end;

function TParser.ParseMath2: TGingerNode;
var
  OpName: string;
  B: TGingerBinary;
begin
  Result := ParsePow;
  while CurIsOp('*') or CurIsOp('/') or CurIsOp('//') or CurIsOp('%') do
  begin
    if CurIsOp('*') then OpName := 'mul'
    else if CurIsOp('//') then OpName := 'floordiv'
    else if CurIsOp('/') then OpName := 'div'
    else OpName := 'mod';
    Advance;
    B := TGingerBinary.Create;
    B.Op := OpName;
    B.Left := Result;
    B.Right := ParsePow;
    Result := B;
  end;
end;

function TParser.ParsePow: TGingerNode;
var
  B: TGingerBinary;
begin
  Result := ParseUnary(True);
  while CurIsOp('**') do
  begin
    Advance;
    B := TGingerBinary.Create;
    B.Op := 'pow';
    B.Left := Result;
    B.Right := ParseUnary(True);
    Result := B;
  end;
end;

// Jinja binds a filter/test to the whole unary expression, not to the bare
// operand: "-1|foo" parses as Filter(Neg(1)), not Neg(Filter(1)). So the
// recursive call for a unary operand suppresses filters (WithFilter=False)
// and only the outermost call (from ParsePow) applies them.
function TParser.ParseUnary(WithFilter: Boolean): TGingerNode;
var
  Node: TGingerNode;
  U: TGingerUnary;
begin
  if CurIsOp('-') then
  begin
    Advance;
    U := TGingerUnary.Create;
    U.Op := 'neg';
    U.Operand := ParseUnary(False);
    Node := U;
  end
  else if CurIsOp('+') then
  begin
    Advance;
    U := TGingerUnary.Create;
    U.Op := 'pos';
    U.Operand := ParseUnary(False);
    Node := U;
  end
  else
    Node := ParsePrimary;

  Node := ParsePostfix(Node);
  if WithFilter then
    Node := ParseFilterExpr(Node);
  Result := Node;
end;

function TParser.ParsePrimary: TGingerNode;
var
  C: TGingerConst;
  NameTok: string;
  N: TGingerNameNode;
begin
  case Cur.Kind of
    etkName:
      begin
        NameTok := Cur.Text;
        Advance;
        if (NameTok = 'true') or (NameTok = 'True') then
        begin
          C := MakeConst(ckBool);
          C.BoolVal := True;
          Result := C;
        end
        else if (NameTok = 'false') or (NameTok = 'False') then
        begin
          C := MakeConst(ckBool);
          C.BoolVal := False;
          Result := C;
        end
        else if (NameTok = 'none') or (NameTok = 'None') then
          Result := MakeConst(ckNone)
        else
        begin
          N := TGingerNameNode.Create;
          N.Name := NameTok;
          Result := N;
        end;
      end;
    etkString:
      begin
        C := MakeConst(ckString);
        C.StrVal := Cur.Text;
        Advance;
        while Cur.Kind = etkString do
        begin
          C.StrVal := C.StrVal + Cur.Text;
          Advance;
        end;
        Result := C;
      end;
    etkInt:
      begin
        C := MakeConst(ckInt);
        C.IntVal := Cur.IntVal;
        Advance;
        Result := C;
      end;
    etkFloat:
      begin
        C := MakeConst(ckFloat);
        C.FloatVal := Cur.FloatVal;
        Advance;
        Result := C;
      end;
    etkOp:
      begin
        if CurIsOp('(') then
        begin
          Advance;
          Result := ParseTupleOrExpr(True, False);
          ExpectOp(')');
        end
        else if CurIsOp('[') then
          Result := ParseListLiteral
        else if CurIsOp('{') then
          Result := ParseDictLiteral
        else
        begin
          Fail('unexpected token "' + Cur.Text + '"');
          Result := nil;
        end;
      end;
    else
      begin
        Fail('unexpected end of expression');
        Result := nil;
      end;
  end;
end;

function TParser.ParsePostfix(Node: TGingerNode): TGingerNode;
var
  Call: TGingerCall;
begin
  Result := Node;
  while True do
  begin
    if CurIsOp('.') or CurIsOp('[') then
      Result := ParseSubscript(Result)
    else if CurIsOp('(') then
    begin
      Call := TGingerCall.Create;
      Call.Callee := Result;
      Call.Args := ParseCallArgs;
      Result := Call;
    end
    else
      Break;
  end;
end;

function TParser.ParseFilterExpr(Node: TGingerNode): TGingerNode;
var
  FName: string;
  Negated: Boolean;
  Filter: TGingerFilter;
  Test: TGingerTest;
  Call: TGingerCall;
  ArgNode: TGingerNode;
  HasArg: Boolean;
begin
  Result := Node;
  while True do
  begin
    if CurIsOp('|') then
    begin
      Advance;
      FName := ExpectName;
      while CurIsOp('.') do
      begin
        Advance;
        FName := FName + '.' + ExpectName;
      end;
      Filter := TGingerFilter.Create;
      Filter.Node := Result;
      Filter.FilterName := FName;
      if CurIsOp('(') then
        Filter.Args := ParseCallArgs;
      Result := Filter;
    end
    else if CurIsName('is') then
    begin
      Advance;
      Negated := False;
      if CurIsName('not') then
      begin
        Advance;
        Negated := True;
      end;
      FName := ExpectName;
      while CurIsOp('.') do
      begin
        Advance;
        FName := FName + '.' + ExpectName;
      end;
      Test := TGingerTest.Create;
      Test.Node := Result;
      Test.TestName := FName;
      Test.Negated := Negated;
      if CurIsOp('(') then
        Test.Args := ParseCallArgs
      else
      begin
        HasArg := ((Cur.Kind = etkName) or (Cur.Kind = etkString) or
                    (Cur.Kind = etkInt) or (Cur.Kind = etkFloat) or
                    CurIsOp('[') or CurIsOp('{')) and
                   not (CurIsName('else') or CurIsName('or') or CurIsName('and'));
        if HasArg then
        begin
          if CurIsName('is') then
          begin
            // Test already owns the node it wraps (Test.Node = the old
            // Result); freeing Test cascades to free that before raising,
            // since nothing else holds a reference to either.
            Test.Free;
            Fail('you cannot chain multiple tests with "is"');
          end;
          ArgNode := ParsePrimary;
          ArgNode := ParsePostfix(ArgNode);
          Test.Args.Positional := [ArgNode];
        end;
      end;
      Result := Test;
    end
    else if CurIsOp('(') then
    begin
      Call := TGingerCall.Create;
      Call.Callee := Result;
      Call.Args := ParseCallArgs;
      Result := Call;
    end
    else
      Break;
  end;
end;

function TParser.ParseSubscript(Node: TGingerNode): TGingerNode;
var
  Attr: TGingerGetAttr;
  Item: TGingerGetItem;
  Items: TGingerNodeArray;
  IdxConst: TGingerConst;
  Idx: TGingerNode;
  Tup: TGingerTuple;
begin
  if CurIsOp('.') then
  begin
    Advance;
    if Cur.Kind = etkName then
    begin
      Attr := TGingerGetAttr.Create;
      Attr.Obj := Node;
      Attr.AttrName := Cur.Text;
      Advance;
      Result := Attr;
    end
    else if Cur.Kind = etkInt then
    begin
      // Django-style "foo.0" attribute access: equivalent to foo[0]
      IdxConst := MakeConst(ckInt);
      IdxConst.IntVal := Cur.IntVal;
      Advance;
      Item := TGingerGetItem.Create;
      Item.Obj := Node;
      Item.Index := IdxConst;
      Result := Item;
    end
    else
    begin
      Fail('expected a name or number after "."');
      Result := nil;
    end;
  end
  else // '['
  begin
    Advance;
    Items := [];
    while not CurIsOp(']') do
    begin
      if Length(Items) > 0 then ExpectOp(',');
      if CurIsOp(']') then Break;
      SetLength(Items, Length(Items) + 1);
      Items[High(Items)] := ParseSubscribed;
    end;
    ExpectOp(']');
    if Length(Items) = 1 then
      Idx := Items[0]
    else
    begin
      Tup := TGingerTuple.Create;
      Tup.Items := Items;
      Idx := Tup;
    end;
    Item := TGingerGetItem.Create;
    Item.Obj := Node;
    Item.Index := Idx;
    Result := Item;
  end;
end;

// One comma-separated item inside [...]: a plain expression, or a
// start:stop:step slice (any part may be omitted).
function TParser.ParseSubscribed: TGingerNode;
var
  Start, Stop, Step: TGingerNode;
  Slice: TGingerSlice;
begin
  Start := nil;
  Stop := nil;
  Step := nil;

  if CurIsOp(':') then
    Advance
  else
  begin
    Start := ParseExpression;
    if not CurIsOp(':') then
    begin
      Result := Start;
      Exit;
    end;
    Advance;
  end;

  if not (CurIsOp(':') or CurIsOp(']') or CurIsOp(',')) then
    Stop := ParseExpression;

  if CurIsOp(':') then
  begin
    Advance;
    if not (CurIsOp(']') or CurIsOp(',')) then
      Step := ParseExpression;
  end;

  Slice := TGingerSlice.Create;
  Slice.Start := Start;
  Slice.Stop := Stop;
  Slice.Step := Step;
  Result := Slice;
end;

function TParser.ParseCallArgs: TGingerArgs;
var
  KeyName: string;
  Value: TGingerNode;
begin
  Result.Positional := [];
  Result.KwNames := [];
  Result.KwValues := [];
  ExpectOp('(');
  while not CurIsOp(')') do
  begin
    if (Length(Result.Positional) > 0) or (Length(Result.KwNames) > 0) then
      ExpectOp(',');
    if CurIsOp(')') then Break;

    if CurIsOp('*') or CurIsOp('**') then
      Fail('*args/**kwargs in a call are not supported yet');

    if (Cur.Kind = etkName) and (PeekTok(1).Kind = etkOp) and (PeekTok(1).Text = '=') then
    begin
      KeyName := Cur.Text;
      Advance; // name
      Advance; // '='
      Value := ParseExpression;
      SetLength(Result.KwNames, Length(Result.KwNames) + 1);
      Result.KwNames[High(Result.KwNames)] := KeyName;
      SetLength(Result.KwValues, Length(Result.KwValues) + 1);
      Result.KwValues[High(Result.KwValues)] := Value;
    end
    else
    begin
      if Length(Result.KwNames) > 0 then
        Fail('a positional argument cannot follow a keyword argument');
      Value := ParseExpression;
      SetLength(Result.Positional, Length(Result.Positional) + 1);
      Result.Positional[High(Result.Positional)] := Value;
    end;
  end;
  ExpectOp(')');
end;

function TParser.ParseListLiteral: TGingerNode;
var
  Items: TGingerNodeArray;
  List: TGingerList;
begin
  ExpectOp('[');
  Items := [];
  while not CurIsOp(']') do
  begin
    if Length(Items) > 0 then ExpectOp(',');
    if CurIsOp(']') then Break;
    SetLength(Items, Length(Items) + 1);
    Items[High(Items)] := ParseExpression;
  end;
  ExpectOp(']');
  List := TGingerList.Create;
  List.Items := Items;
  Result := List;
end;

function TParser.ParseDictLiteral: TGingerNode;
var
  Keys, Values: TGingerNodeArray;
  Dict: TGingerDict;
begin
  ExpectOp('{');
  Keys := [];
  Values := [];
  while not CurIsOp('}') do
  begin
    if Length(Keys) > 0 then ExpectOp(',');
    if CurIsOp('}') then Break;
    SetLength(Keys, Length(Keys) + 1);
    Keys[High(Keys)] := ParseExpression;
    ExpectOp(':');
    SetLength(Values, Length(Values) + 1);
    Values[High(Values)] := ParseExpression;
  end;
  ExpectOp('}');
  Dict := TGingerDict.Create;
  Dict.Keys := Keys;
  Dict.Values := Values;
  Result := Dict;
end;

function GingerParseExprTokens(const Tokens: TGingerExprTokenArray): TGingerNode;
var
  P: TParser;
begin
  P := TParser.Create(Tokens);
  try
    Result := P.ParseTop;
  finally
    P.Free;
  end;
end;

function GingerParseExpr(const Source: string): TGingerNode;
begin
  Result := GingerParseExprTokens(GingerLexExpr(Source));
end;

function GingerParseExprTokensPartial(const Tokens: TGingerExprTokenArray;
  WithCondExpr: Boolean; out EndPos: Integer): TGingerNode;
var
  P: TParser;
begin
  P := TParser.Create(Tokens);
  try
    Result := P.ParseExpression(WithCondExpr);
    EndPos := P.CurrentPos;
  finally
    P.Free;
  end;
end;

function GingerParseIterableTokens(const Tokens: TGingerExprTokenArray;
  out EndPos: Integer): TGingerNode;
var
  P: TParser;
begin
  P := TParser.Create(Tokens);
  try
    // ADR-0033: "recursive" stops the tuple right after a comma, same as
    // upstream's extra_end_rules=("name:recursive",) -- "if" is
    // deliberately NOT in this list (ground-truthed: a trailing comma
    // right before "if" is a real TemplateSyntaxError upstream, not a
    // second valid stop point).
    Result := P.ParseTupleOrExpr(False, True, False, 'recursive');
    EndPos := P.CurrentPos;
  finally
    P.Free;
  end;
end;

end.
