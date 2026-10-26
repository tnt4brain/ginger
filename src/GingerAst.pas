{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerAst;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TGingerNode = class abstract
  public
    function ToSExpr: string; virtual; abstract;
  end;

  TGingerNodeArray = array of TGingerNode;

  procedure FreeNodes(var Nodes: TGingerNodeArray);
  function DumpNode(Node: TGingerNode): string; // 'none' for a nil child
  function DumpNodeList(const Nodes: TGingerNodeArray): string;

type
  TGingerConstKind = (ckInt, ckFloat, ckString, ckBool, ckNone);

  TGingerConst = class(TGingerNode)
  public
    Kind: TGingerConstKind;
    IntVal: Int64;
    FloatVal: Double;
    StrVal: string;
    BoolVal: Boolean;
    function ToSExpr: string; override;
  end;

  TGingerNameNode = class(TGingerNode)
  public
    Name: string;
    function ToSExpr: string; override;
  end;

  // (), [], {} literals
  TGingerTuple = class(TGingerNode)
  public
    Items: TGingerNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  TGingerList = class(TGingerNode)
  public
    Items: TGingerNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  TGingerDict = class(TGingerNode)
  public
    Keys, Values: TGingerNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // 'neg' | 'pos' | 'not'
  TGingerUnary = class(TGingerNode)
  public
    Op: string;
    Operand: TGingerNode;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // 'add' | 'sub' | 'mul' | 'div' | 'floordiv' | 'mod' | 'pow' | 'concat' | 'and' | 'or'
  TGingerBinary = class(TGingerNode)
  public
    Op: string;
    Left, Right: TGingerNode;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // chained comparison: Left (Ops[0] Comparators[0]) (Ops[1] Comparators[1]) ...
  // Ops entries: 'eq' | 'ne' | 'lt' | 'lte' | 'gt' | 'gte' | 'in' | 'notin'
  TGingerCompare = class(TGingerNode)
  public
    Left: TGingerNode;
    Ops: array of string;
    Comparators: TGingerNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // ThenExpr if Test else ElseExpr -- ElseExpr may be nil (Jinja's "short" form)
  TGingerCondExpr = class(TGingerNode)
  public
    Test, ThenExpr, ElseExpr: TGingerNode;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  TGingerGetAttr = class(TGingerNode)
  public
    Obj: TGingerNode;
    AttrName: string;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  TGingerGetItem = class(TGingerNode)
  public
    Obj, Index: TGingerNode;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // a[Start:Stop:Step] -- each part may be nil
  TGingerSlice = class(TGingerNode)
  public
    Start, Stop, Step: TGingerNode;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // shared by calls, filters and tests: positional args plus name=value
  // kwargs, plus an optional trailing *DynArgs and/or **DynKwargs unpack
  // (ADR-0049) -- either or both may be nil.
  TGingerArgs = record
    Positional: TGingerNodeArray;
    KwNames: array of string;
    KwValues: TGingerNodeArray;
    DynArgs: TGingerNode;
    DynKwargs: TGingerNode;
  end;

  procedure FreeArgs(var Args: TGingerArgs);
  function DumpArgs(const Args: TGingerArgs): string;

type
  TGingerCall = class(TGingerNode)
  public
    Callee: TGingerNode;
    Args: TGingerArgs;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // dotted FilterName, e.g. 'a.b' for {{ x|a.b }}
  TGingerFilter = class(TGingerNode)
  public
    Node: TGingerNode;
    FilterName: string;
    Args: TGingerArgs;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  TGingerTest = class(TGingerNode)
  public
    Node: TGingerNode;
    TestName: string;
    Negated: Boolean;
    Args: TGingerArgs;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

// True if Node's subtree contains a TGingerNameNode spelled Name --
// used (ADR-0010) to decide, once at macro-definition time, whether a
// macro body asks for "varargs", "kwargs" or "caller". Deliberately
// over-inclusive rather than scope-exact (see GingerTemplateAst.pas's
// TplNodesReferenceName): a false positive just binds an extra name
// nothing ends up reading, which is harmless.
function ExprReferencesName(Node: TGingerNode; const Name: string): Boolean;
function ArgsReferenceName(const Args: TGingerArgs; const Name: string): Boolean;

implementation

procedure FreeNodes(var Nodes: TGingerNodeArray);
var
  I: Integer;
begin
  for I := 0 to High(Nodes) do
    Nodes[I].Free;
  Nodes := nil;
end;

function DumpNode(Node: TGingerNode): string;
begin
  if Node = nil then
    Result := 'none'
  else
    Result := Node.ToSExpr;
end;

function DumpNodeList(const Nodes: TGingerNodeArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Nodes) do
  begin
    if I > 0 then Result := Result + ' ';
    Result := Result + DumpNode(Nodes[I]);
  end;
end;

procedure FreeArgs(var Args: TGingerArgs);
begin
  FreeNodes(Args.Positional);
  FreeNodes(Args.KwValues);
  Args.KwNames := nil;
  Args.DynArgs.Free;
  Args.DynKwargs.Free;
end;

function DumpArgs(const Args: TGingerArgs): string;
var
  I: Integer;
  Kw: string;
begin
  Kw := '';
  for I := 0 to High(Args.KwNames) do
  begin
    if I > 0 then Kw := Kw + ' ';
    Kw := Kw + '(' + Args.KwNames[I] + '=' + DumpNode(Args.KwValues[I]) + ')';
  end;
  Result := '(args ' + DumpNodeList(Args.Positional) + ') (kwargs ' + Kw + ')' +
    ' (dynargs ' + DumpNode(Args.DynArgs) + ') (dynkwargs ' + DumpNode(Args.DynKwargs) + ')';
end;

function ArgsReferenceName(const Args: TGingerArgs; const Name: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Args.Positional) do
    if ExprReferencesName(Args.Positional[I], Name) then Exit(True);
  for I := 0 to High(Args.KwValues) do
    if ExprReferencesName(Args.KwValues[I], Name) then Exit(True);
  if ExprReferencesName(Args.DynArgs, Name) then Exit(True);
  if ExprReferencesName(Args.DynKwargs, Name) then Exit(True);
  Result := False;
end;

function ExprReferencesName(Node: TGingerNode; const Name: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if Node = nil then Exit;

  if Node is TGingerNameNode then
    Exit(TGingerNameNode(Node).Name = Name);

  if Node is TGingerTuple then
  begin
    for I := 0 to High(TGingerTuple(Node).Items) do
      if ExprReferencesName(TGingerTuple(Node).Items[I], Name) then Exit(True);
    Exit(False);
  end;
  if Node is TGingerList then
  begin
    for I := 0 to High(TGingerList(Node).Items) do
      if ExprReferencesName(TGingerList(Node).Items[I], Name) then Exit(True);
    Exit(False);
  end;
  if Node is TGingerDict then
  begin
    for I := 0 to High(TGingerDict(Node).Keys) do
      if ExprReferencesName(TGingerDict(Node).Keys[I], Name) or
         ExprReferencesName(TGingerDict(Node).Values[I], Name) then Exit(True);
    Exit(False);
  end;
  if Node is TGingerUnary then
    Exit(ExprReferencesName(TGingerUnary(Node).Operand, Name));
  if Node is TGingerBinary then
    Exit(ExprReferencesName(TGingerBinary(Node).Left, Name) or
         ExprReferencesName(TGingerBinary(Node).Right, Name));
  if Node is TGingerCompare then
  begin
    if ExprReferencesName(TGingerCompare(Node).Left, Name) then Exit(True);
    for I := 0 to High(TGingerCompare(Node).Comparators) do
      if ExprReferencesName(TGingerCompare(Node).Comparators[I], Name) then Exit(True);
    Exit(False);
  end;
  if Node is TGingerCondExpr then
    Exit(ExprReferencesName(TGingerCondExpr(Node).Test, Name) or
         ExprReferencesName(TGingerCondExpr(Node).ThenExpr, Name) or
         ExprReferencesName(TGingerCondExpr(Node).ElseExpr, Name));
  if Node is TGingerGetAttr then
    Exit(ExprReferencesName(TGingerGetAttr(Node).Obj, Name));
  if Node is TGingerGetItem then
    Exit(ExprReferencesName(TGingerGetItem(Node).Obj, Name) or
         ExprReferencesName(TGingerGetItem(Node).Index, Name));
  if Node is TGingerSlice then
    Exit(ExprReferencesName(TGingerSlice(Node).Start, Name) or
         ExprReferencesName(TGingerSlice(Node).Stop, Name) or
         ExprReferencesName(TGingerSlice(Node).Step, Name));
  if Node is TGingerCall then
    Exit(ExprReferencesName(TGingerCall(Node).Callee, Name) or
         ArgsReferenceName(TGingerCall(Node).Args, Name));
  if Node is TGingerFilter then
    Exit(ExprReferencesName(TGingerFilter(Node).Node, Name) or
         ArgsReferenceName(TGingerFilter(Node).Args, Name));
  if Node is TGingerTest then
    Exit(ExprReferencesName(TGingerTest(Node).Node, Name) or
         ArgsReferenceName(TGingerTest(Node).Args, Name));
  // TGingerConst: no name to find.
end;

{ TGingerConst }

function TGingerConst.ToSExpr: string;
begin
  case Kind of
    ckInt: Result := Format('(int %d)', [IntVal]);
    ckFloat: Result := Format('(float %s)', [FloatToStr(FloatVal, DefaultFormatSettings)]);
    ckString: Result := '(str ' + StrVal + ')';
    ckBool: if BoolVal then Result := '(bool true)' else Result := '(bool false)';
    ckNone: Result := '(none)';
  end;
end;

{ TGingerNameNode }

function TGingerNameNode.ToSExpr: string;
begin
  Result := '(name ' + Name + ')';
end;

{ TGingerTuple }

destructor TGingerTuple.Destroy;
begin
  FreeNodes(Items);
  inherited Destroy;
end;

function TGingerTuple.ToSExpr: string;
begin
  Result := '(tuple ' + DumpNodeList(Items) + ')';
end;

{ TGingerList }

destructor TGingerList.Destroy;
begin
  FreeNodes(Items);
  inherited Destroy;
end;

function TGingerList.ToSExpr: string;
begin
  Result := '(list ' + DumpNodeList(Items) + ')';
end;

{ TGingerDict }

destructor TGingerDict.Destroy;
begin
  FreeNodes(Keys);
  FreeNodes(Values);
  inherited Destroy;
end;

function TGingerDict.ToSExpr: string;
var
  I: Integer;
  S: string;
begin
  S := '';
  for I := 0 to High(Keys) do
  begin
    if I > 0 then S := S + ' ';
    S := S + '(' + DumpNode(Keys[I]) + ' ' + DumpNode(Values[I]) + ')';
  end;
  Result := '(dict ' + S + ')';
end;

{ TGingerUnary }

destructor TGingerUnary.Destroy;
begin
  Operand.Free;
  inherited Destroy;
end;

function TGingerUnary.ToSExpr: string;
begin
  Result := '(' + Op + ' ' + DumpNode(Operand) + ')';
end;

{ TGingerBinary }

destructor TGingerBinary.Destroy;
begin
  Left.Free;
  Right.Free;
  inherited Destroy;
end;

function TGingerBinary.ToSExpr: string;
begin
  Result := '(' + Op + ' ' + DumpNode(Left) + ' ' + DumpNode(Right) + ')';
end;

{ TGingerCompare }

destructor TGingerCompare.Destroy;
begin
  Left.Free;
  FreeNodes(Comparators);
  inherited Destroy;
end;

function TGingerCompare.ToSExpr: string;
var
  I: Integer;
  S: string;
begin
  S := '';
  for I := 0 to High(Ops) do
    S := S + ' (' + Ops[I] + ' ' + DumpNode(Comparators[I]) + ')';
  Result := '(compare ' + DumpNode(Left) + S + ')';
end;

{ TGingerCondExpr }

destructor TGingerCondExpr.Destroy;
begin
  Test.Free;
  ThenExpr.Free;
  ElseExpr.Free;
  inherited Destroy;
end;

function TGingerCondExpr.ToSExpr: string;
begin
  Result := '(if ' + DumpNode(Test) + ' ' + DumpNode(ThenExpr) + ' ' + DumpNode(ElseExpr) + ')';
end;

{ TGingerGetAttr }

destructor TGingerGetAttr.Destroy;
begin
  Obj.Free;
  inherited Destroy;
end;

function TGingerGetAttr.ToSExpr: string;
begin
  Result := '(getattr ' + DumpNode(Obj) + ' ' + AttrName + ')';
end;

{ TGingerGetItem }

destructor TGingerGetItem.Destroy;
begin
  Obj.Free;
  Index.Free;
  inherited Destroy;
end;

function TGingerGetItem.ToSExpr: string;
begin
  Result := '(getitem ' + DumpNode(Obj) + ' ' + DumpNode(Index) + ')';
end;

{ TGingerSlice }

destructor TGingerSlice.Destroy;
begin
  Start.Free;
  Stop.Free;
  Step.Free;
  inherited Destroy;
end;

function TGingerSlice.ToSExpr: string;
begin
  Result := '(slice ' + DumpNode(Start) + ' ' + DumpNode(Stop) + ' ' + DumpNode(Step) + ')';
end;

{ TGingerCall }

destructor TGingerCall.Destroy;
begin
  Callee.Free;
  FreeArgs(Args);
  inherited Destroy;
end;

function TGingerCall.ToSExpr: string;
begin
  Result := '(call ' + DumpNode(Callee) + ' ' + DumpArgs(Args) + ')';
end;

{ TGingerFilter }

destructor TGingerFilter.Destroy;
begin
  Node.Free;
  FreeArgs(Args);
  inherited Destroy;
end;

function TGingerFilter.ToSExpr: string;
begin
  Result := '(filter ' + DumpNode(Node) + ' ' + FilterName + ' ' + DumpArgs(Args) + ')';
end;

{ TGingerTest }

destructor TGingerTest.Destroy;
begin
  Node.Free;
  FreeArgs(Args);
  inherited Destroy;
end;

function TGingerTest.ToSExpr: string;
var
  Neg: string;
begin
  if Negated then Neg := 'true' else Neg := 'false';
  Result := '(test ' + DumpNode(Node) + ' ' + TestName + ' ' + Neg + ' ' + DumpArgs(Args) + ')';
end;

end.
