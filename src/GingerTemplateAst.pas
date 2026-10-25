unit GingerTemplateAst;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerAst;

type
  TGingerTplNode = class abstract
  public
    function ToSExpr: string; virtual; abstract;
  end;

  TGingerTplNodeArray = array of TGingerTplNode;

  procedure FreeTplNodes(var Nodes: TGingerTplNodeArray);
  function DumpTplNodes(const Nodes: TGingerTplNodeArray): string;

type
  TGingerTplText = class(TGingerTplNode)
  public
    Text: string;
    function ToSExpr: string; override;
  end;

  // {{ Expr }}
  TGingerTplOutput = class(TGingerTplNode)
  public
    Expr: TGingerNode;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  TGingerIfBranch = record
    Cond: TGingerNode;  // nil for the final "else" branch
    Body: TGingerTplNodeArray;
  end;
  TGingerIfBranchArray = array of TGingerIfBranch;

  // Frees branches built so far when an "if" fails to parse completely
  // (e.g. missing {% endif %}), before a TGingerTplIf exists to own them.
  procedure FreeIfBranches(var Branches: TGingerIfBranchArray);

type
  // {% if %} ... {% elif %} ... {% else %} ... {% endif %}
  TGingerTplIf = class(TGingerTplNode)
  public
    Branches: TGingerIfBranchArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // {% for Var in Iterable %} Body {% else %} ElseBody {% endfor %}
  // ElseBody runs when Iterable is empty, same as Jinja's for/else.
  TGingerTplFor = class(TGingerTplNode)
  public
    VarName: string;
    Iterable: TGingerNode;
    Body: TGingerTplNodeArray;
    ElseBody: TGingerTplNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // {% set VarName = Expr %}               (Body empty, Expr assigned)
  // {% set VarName %} Body {% endset %}    (Expr nil, Body the rendered source)
  TGingerTplSet = class(TGingerTplNode)
  public
    VarName: string;
    Expr: TGingerNode;
    Body: TGingerTplNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // {% with Names[0]=Exprs[0], Names[1]=Exprs[1], ... %} Body {% endwith %}
  TGingerTplWith = class(TGingerTplNode)
  public
    Names: array of string;
    Exprs: TGingerNodeArray;
    Body: TGingerTplNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // {% block BlockName %} Body {% endblock %}
  // Body is this template's own content for the block: the default, when
  // this template is the one actually rendered, or the fallback a child
  // extending it did not override.
  TGingerTplBlock = class(TGingerTplNode)
  public
    BlockName: string;
    Body: TGingerTplNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // {% include NameExpr %} -- NameExpr must evaluate to a string.
  TGingerTplInclude = class(TGingerTplNode)
  public
    NameExpr: TGingerNode;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // A template whose first tag is {% extends ParentExpr %}. Everything
  // after it was parsed, then sorted: a top-level TGingerTplBlock became
  // one (BlockNames[i], BlockBodies[i]) override; anything else at the top
  // level was discarded (see ADR-0007) and is not represented here at all.
  TGingerTplExtends = class(TGingerTplNode)
  public
    ParentExpr: TGingerNode;
    BlockNames: array of string;
    BlockBodies: array of TGingerTplNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // {% macro Name(ParamNames[0]=ParamDefaults[0], ...) %} Body {% endmacro %}
  // A nil entry in ParamDefaults means that parameter is required (no "=" in
  // the header). Defining a macro binds Name in the current scope to a
  // callable value, the same way {% set %} binds a name -- see ADR-0009.
  TGingerTplMacro = class(TGingerTplNode)
  public
    Name: string;
    ParamNames: array of string;
    ParamDefaults: TGingerNodeArray; // parallel to ParamNames; entries may be nil
    Body: TGingerTplNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // {% import NameExpr as Alias %} -- binds Alias to a dict-like namespace
  // of every top-level name (normally just macros) the named template
  // defines, rendered in total isolation from the importing template's own
  // context (Jinja's "without context" default for import, see ADR-0009).
  TGingerTplImport = class(TGingerTplNode)
  public
    NameExpr: TGingerNode;
    Alias: string;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // {% from NameExpr import ImportNames[0] as ImportAliases[0], ... %}
  // An empty ImportAliases[i] means no "as": the name is bound under its
  // own spelling.
  TGingerTplFromImport = class(TGingerTplNode)
  public
    NameExpr: TGingerNode;
    ImportNames: array of string;
    ImportAliases: array of string;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

implementation

procedure FreeTplNodes(var Nodes: TGingerTplNodeArray);
var
  I: Integer;
begin
  for I := 0 to High(Nodes) do
    Nodes[I].Free;
  Nodes := nil;
end;

function DumpTplNodes(const Nodes: TGingerTplNodeArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Nodes) do
  begin
    if I > 0 then Result := Result + ' ';
    Result := Result + Nodes[I].ToSExpr;
  end;
end;

procedure FreeIfBranches(var Branches: TGingerIfBranchArray);
var
  I: Integer;
begin
  // Indexed, not "for Branch in Branches" -- FreeTplNodes takes its array
  // by var, which a for-in loop variable can't be passed as.
  for I := 0 to High(Branches) do
  begin
    Branches[I].Cond.Free;
    FreeTplNodes(Branches[I].Body);
  end;
  Branches := nil;
end;

{ TGingerTplText }

function TGingerTplText.ToSExpr: string;
begin
  Result := '(text ' + Text + ')';
end;

{ TGingerTplOutput }

destructor TGingerTplOutput.Destroy;
begin
  Expr.Free;
  inherited Destroy;
end;

function TGingerTplOutput.ToSExpr: string;
begin
  Result := '(output ' + DumpNode(Expr) + ')';
end;

{ TGingerTplIf }

destructor TGingerTplIf.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(Branches) do
  begin
    Branches[I].Cond.Free;
    FreeTplNodes(Branches[I].Body);
  end;
  inherited Destroy;
end;

function TGingerTplIf.ToSExpr: string;
var
  I: Integer;
  S: string;
begin
  S := '';
  for I := 0 to High(Branches) do
  begin
    if I > 0 then S := S + ' ';
    S := S + '(branch ' + DumpNode(Branches[I].Cond) + ' (' +
      DumpTplNodes(Branches[I].Body) + '))';
  end;
  Result := '(if ' + S + ')';
end;

{ TGingerTplFor }

destructor TGingerTplFor.Destroy;
begin
  Iterable.Free;
  FreeTplNodes(Body);
  FreeTplNodes(ElseBody);
  inherited Destroy;
end;

function TGingerTplFor.ToSExpr: string;
begin
  Result := '(for ' + VarName + ' ' + DumpNode(Iterable) + ' (' +
    DumpTplNodes(Body) + ') (' + DumpTplNodes(ElseBody) + '))';
end;

{ TGingerTplSet }

destructor TGingerTplSet.Destroy;
begin
  Expr.Free;
  FreeTplNodes(Body);
  inherited Destroy;
end;

function TGingerTplSet.ToSExpr: string;
begin
  if Assigned(Expr) then
    Result := '(set ' + VarName + ' ' + DumpNode(Expr) + ')'
  else
    Result := '(set ' + VarName + ' (' + DumpTplNodes(Body) + '))';
end;

{ TGingerTplWith }

destructor TGingerTplWith.Destroy;
begin
  FreeNodes(Exprs);
  FreeTplNodes(Body);
  inherited Destroy;
end;

function TGingerTplWith.ToSExpr: string;
var
  I: Integer;
  S: string;
begin
  S := '';
  for I := 0 to High(Names) do
  begin
    if I > 0 then S := S + ' ';
    S := S + '(' + Names[I] + ' ' + DumpNode(Exprs[I]) + ')';
  end;
  Result := '(with (' + S + ') (' + DumpTplNodes(Body) + '))';
end;

{ TGingerTplBlock }

destructor TGingerTplBlock.Destroy;
begin
  FreeTplNodes(Body);
  inherited Destroy;
end;

function TGingerTplBlock.ToSExpr: string;
begin
  Result := '(block ' + BlockName + ' (' + DumpTplNodes(Body) + '))';
end;

{ TGingerTplInclude }

destructor TGingerTplInclude.Destroy;
begin
  NameExpr.Free;
  inherited Destroy;
end;

function TGingerTplInclude.ToSExpr: string;
begin
  Result := '(include ' + DumpNode(NameExpr) + ')';
end;

{ TGingerTplExtends }

destructor TGingerTplExtends.Destroy;
var
  I: Integer;
begin
  ParentExpr.Free;
  for I := 0 to High(BlockBodies) do
    FreeTplNodes(BlockBodies[I]);
  inherited Destroy;
end;

function TGingerTplExtends.ToSExpr: string;
var
  I: Integer;
  S: string;
begin
  S := '';
  for I := 0 to High(BlockNames) do
  begin
    if I > 0 then S := S + ' ';
    S := S + '(' + BlockNames[I] + ' (' + DumpTplNodes(BlockBodies[I]) + '))';
  end;
  Result := '(extends ' + DumpNode(ParentExpr) + ' (' + S + '))';
end;

{ TGingerTplMacro }

destructor TGingerTplMacro.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(ParamDefaults) do
    ParamDefaults[I].Free;
  FreeTplNodes(Body);
  inherited Destroy;
end;

function TGingerTplMacro.ToSExpr: string;
var
  I: Integer;
  S: string;
begin
  S := '';
  for I := 0 to High(ParamNames) do
  begin
    if I > 0 then S := S + ' ';
    S := S + '(' + ParamNames[I] + ' ' + DumpNode(ParamDefaults[I]) + ')';
  end;
  Result := '(macro ' + Name + ' (' + S + ') (' + DumpTplNodes(Body) + '))';
end;

{ TGingerTplImport }

destructor TGingerTplImport.Destroy;
begin
  NameExpr.Free;
  inherited Destroy;
end;

function TGingerTplImport.ToSExpr: string;
begin
  Result := '(import ' + DumpNode(NameExpr) + ' ' + Alias + ')';
end;

{ TGingerTplFromImport }

destructor TGingerTplFromImport.Destroy;
begin
  NameExpr.Free;
  inherited Destroy;
end;

function TGingerTplFromImport.ToSExpr: string;
var
  I: Integer;
  S: string;
begin
  S := '';
  for I := 0 to High(ImportNames) do
  begin
    if I > 0 then S := S + ' ';
    S := S + '(' + ImportNames[I] + ' ' + ImportAliases[I] + ')';
  end;
  Result := '(from-import ' + DumpNode(NameExpr) + ' (' + S + '))';
end;

end.
