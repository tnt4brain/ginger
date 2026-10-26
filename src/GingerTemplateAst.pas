{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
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

  // {% for Var in Iterable [if Test] %} Body {% else %} ElseBody {% endfor %}
  // ElseBody runs when Iterable is empty, same as Jinja's for/else -- and,
  // with Test present (ADR-0032), also when Test filters out every item.
  TGingerTplFor = class(TGingerTplNode)
  public
    // One entry for "for item in ...", several for tuple unpacking
    // ("for k, v in ..."), ADR-0019.
    VarNames: array of string;
    Iterable: TGingerNode;
    // ADR-0032: "{% for x in y if Test %}" -- nil when absent. Filters the
    // iterable eagerly, before loop.* is built, so index/first/last/etc.
    // reflect the filtered sequence, not the original one. Evaluated with
    // only the loop target(s) bound -- "loop" itself is not available here,
    // matching upstream's separate test_frame -- except Ginger's Undefined
    // is lenient everywhere (no raising "Undefined" variant exists in this
    // project at all), so referencing "loop" in Test evaluates to Undefined
    // rather than upstream's UndefinedError; documented deviation, not a bug.
    Test: TGingerNode;
    // ADR-0033: "{% for ... recursive %}" -- when True, "loop" is itself
    // callable (loop(iterable) re-enters this same for-tag one level
    // deeper) and Body/ElseBody are rendered through the same Safe-wrap/
    // output-escaping path as any other {{ }} expression, not appended
    // to the surrounding text directly (matches upstream: even the
    // outermost invocation of a recursive for compiles to a loop(...)
    // call fed through the normal write/escape machinery).
    Recursive: Boolean;
    Body: TGingerTplNodeArray;
    ElseBody: TGingerTplNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // {% set VarName = Expr %}               (Body empty, Expr assigned)
  // {% set VarName %} Body {% endset %}    (Expr nil, Body the rendered source)
  // ADR-0039: {% set VarName.AttrName = Expr %} / {% set VarName.AttrName %}
  // Body {% endset %} -- AttrName empty means a plain set (the two forms
  // above); non-empty means VarName must hold a gvNamespace at render
  // time (GingerRender.pas raises otherwise), and the result mutates
  // that namespace object's own attribute rather than binding a new
  // name in the current frame -- the entire point of namespace().
  // ADR-0050: {% set A, B, ... = Expr %} -- VarNames has more than one
  // entry for tuple-target unpacking (inline form only; AttrName must
  // be empty and Body nil whenever Length(VarNames) > 1 -- the parser
  // never builds a node violating that, see ParseSet).
  TGingerTplSet = class(TGingerTplNode)
  public
    VarNames: array of string;
    AttrName: string;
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

  // {% autoescape Expr %} Body {% endautoescape %} (ADR-0023). Expr need
  // not be a literal -- it's evaluated fresh at render time, same as any
  // other expression ({% autoescape foo %} is upstream's "volatile" case,
  // free in a tree-walking interpreter that never bakes escaping into a
  // compiled form). Scoped like {% with %}: a {% set %} inside doesn't
  // leak out, matching upstream's parse_autoescape wrapping its body in
  // nodes.Scope.
  TGingerTplAutoescape = class(TGingerTplNode)
  public
    Expr: TGingerNode;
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
    // This template's own top-level {% macro %}/{% import %}/
    // {% from import %}/{% set %} nodes -- the only non-block content
    // that survives {% extends %} discarding everything else, run
    // against the live Ctx (child-first) before the resolved base
    // template renders (ADR-0018). Anything *nested* inside if/for/
    // with here is still discarded, matching BlockBodies' own scope.
    Preamble: TGingerTplNodeArray;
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

  // {% filter Chain %} Body {% endfilter %} -- ADR-0048. Chain is a postfix
  // filter-chain AST (e.g. "upper", "upper|trim", "replace('a','b')")
  // parsed the same way a "|filter" expression continuation is, with one
  // difference: it has no real left-hand operand in the source at all.
  // The implicit operand is a reserved-name TGingerNameNode ("$filter",
  // never producible from real template source) nested inside Chain by
  // the parser; GingerRender.pas binds that name to Body's own rendered
  // text, as a fresh TGingerValue, in a throwaway frame right before
  // evaluating Chain, then pops the frame. Ground-truthed against
  // compiler.py's visit_FilterBlock: the filtered result is always
  // written raw, never re-escaped, regardless of autoescape -- only
  // expressions inside Body go through the ordinary {{ }} escaping path,
  // same as any other nested body.
  TGingerTplFilterBlock = class(TGingerTplNode)
  public
    FilterChain: TGingerNode;
    Body: TGingerTplNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

  // {% call ParamNames %} CallExpr {% endcall %} Body {% endcall %} --
  // ParamNames may be empty ({% call f() %}). CallExpr must be a
  // TGingerCall (enforced by the parser); it is evaluated and invoked
  // with Body made available to it as the special "caller" argument
  // (ADR-0010).
  TGingerTplCallBlock = class(TGingerTplNode)
  public
    ParamNames: array of string;
    ParamDefaults: TGingerNodeArray; // parallel to ParamNames; nil entry = required (ADR-0013)
    CallExpr: TGingerNode;
    Body: TGingerTplNodeArray;
    destructor Destroy; override;
    function ToSExpr: string; override;
  end;

// True if any node in Nodes (descending into every body a node carries)
// contains a TGingerNameNode spelled Name -- see GingerAst.pas's
// ExprReferencesName for the rationale (ADR-0010).
function TplNodesReferenceName(const Nodes: TGingerTplNodeArray; const Name: string): Boolean;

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
  Test.Free;
  FreeTplNodes(Body);
  FreeTplNodes(ElseBody);
  inherited Destroy;
end;

function TGingerTplFor.ToSExpr: string;
var
  I: Integer;
  Names, TestStr: string;
begin
  Names := '';
  for I := 0 to High(VarNames) do
  begin
    if I > 0 then Names := Names + ',';
    Names := Names + VarNames[I];
  end;
  if Assigned(Test) then
    TestStr := ' (if ' + DumpNode(Test) + ')'
  else
    TestStr := '';
  if Recursive then
    TestStr := TestStr + ' recursive';
  Result := '(for ' + Names + ' ' + DumpNode(Iterable) + TestStr + ' (' +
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
var
  Target: string;
  I: Integer;
begin
  Target := VarNames[0];
  for I := 1 to High(VarNames) do
    Target := Target + ', ' + VarNames[I];
  if AttrName <> '' then
    Target := Target + '.' + AttrName;
  if Assigned(Expr) then
    Result := '(set ' + Target + ' ' + DumpNode(Expr) + ')'
  else
    Result := '(set ' + Target + ' (' + DumpTplNodes(Body) + '))';
end;

{ TGingerTplFilterBlock }

destructor TGingerTplFilterBlock.Destroy;
begin
  FilterChain.Free;
  FreeTplNodes(Body);
  inherited Destroy;
end;

function TGingerTplFilterBlock.ToSExpr: string;
begin
  Result := '(filterblock ' + DumpNode(FilterChain) + ' (' + DumpTplNodes(Body) + '))';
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

{ TGingerTplAutoescape }

destructor TGingerTplAutoescape.Destroy;
begin
  Expr.Free;
  FreeTplNodes(Body);
  inherited Destroy;
end;

function TGingerTplAutoescape.ToSExpr: string;
begin
  Result := '(autoescape ' + DumpNode(Expr) + ' (' + DumpTplNodes(Body) + '))';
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
  FreeTplNodes(Preamble);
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
  Result := '(extends ' + DumpNode(ParentExpr) + ' (' + S + ')';
  if Length(Preamble) > 0 then
    Result := Result + ' (preamble (' + DumpTplNodes(Preamble) + '))';
  Result := Result + ')';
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

{ TGingerTplCallBlock }

destructor TGingerTplCallBlock.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(ParamDefaults) do
    ParamDefaults[I].Free;
  CallExpr.Free;
  FreeTplNodes(Body);
  inherited Destroy;
end;

function TGingerTplCallBlock.ToSExpr: string;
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
  Result := '(call (' + S + ') ' + DumpNode(CallExpr) + ' (' + DumpTplNodes(Body) + '))';
end;

function TplNodesReferenceName(const Nodes: TGingerTplNodeArray; const Name: string): Boolean;
var
  I, J: Integer;
  Node: TGingerTplNode;
begin
  Result := False;
  for I := 0 to High(Nodes) do
  begin
    Node := Nodes[I];
    if Node is TGingerTplOutput then
    begin
      if ExprReferencesName(TGingerTplOutput(Node).Expr, Name) then Exit(True);
    end
    else if Node is TGingerTplIf then
    begin
      for J := 0 to High(TGingerTplIf(Node).Branches) do
        if ExprReferencesName(TGingerTplIf(Node).Branches[J].Cond, Name) or
           TplNodesReferenceName(TGingerTplIf(Node).Branches[J].Body, Name) then Exit(True);
    end
    else if Node is TGingerTplFor then
    begin
      if ExprReferencesName(TGingerTplFor(Node).Iterable, Name) or
         TplNodesReferenceName(TGingerTplFor(Node).Body, Name) or
         TplNodesReferenceName(TGingerTplFor(Node).ElseBody, Name) then Exit(True);
    end
    else if Node is TGingerTplSet then
    begin
      if ExprReferencesName(TGingerTplSet(Node).Expr, Name) or
         TplNodesReferenceName(TGingerTplSet(Node).Body, Name) then Exit(True);
    end
    else if Node is TGingerTplWith then
    begin
      for J := 0 to High(TGingerTplWith(Node).Exprs) do
        if ExprReferencesName(TGingerTplWith(Node).Exprs[J], Name) then Exit(True);
      if TplNodesReferenceName(TGingerTplWith(Node).Body, Name) then Exit(True);
    end
    else if Node is TGingerTplFilterBlock then
    begin
      // FilterChain's own implicit "$filter" operand can never collide
      // with a real template Name (not a producible identifier), so no
      // special-casing is needed here beyond the ordinary ExprReferencesName
      // walk -- it just never matches.
      if ExprReferencesName(TGingerTplFilterBlock(Node).FilterChain, Name) or
         TplNodesReferenceName(TGingerTplFilterBlock(Node).Body, Name) then Exit(True);
    end
    else if Node is TGingerTplAutoescape then
    begin
      if ExprReferencesName(TGingerTplAutoescape(Node).Expr, Name) or
         TplNodesReferenceName(TGingerTplAutoescape(Node).Body, Name) then Exit(True);
    end
    else if Node is TGingerTplBlock then
    begin
      if TplNodesReferenceName(TGingerTplBlock(Node).Body, Name) then Exit(True);
    end
    else if Node is TGingerTplInclude then
    begin
      if ExprReferencesName(TGingerTplInclude(Node).NameExpr, Name) then Exit(True);
    end
    else if Node is TGingerTplExtends then
    begin
      if ExprReferencesName(TGingerTplExtends(Node).ParentExpr, Name) then Exit(True);
      for J := 0 to High(TGingerTplExtends(Node).BlockBodies) do
        if TplNodesReferenceName(TGingerTplExtends(Node).BlockBodies[J], Name) then Exit(True);
      if TplNodesReferenceName(TGingerTplExtends(Node).Preamble, Name) then Exit(True);
    end
    else if Node is TGingerTplMacro then
    begin
      for J := 0 to High(TGingerTplMacro(Node).ParamDefaults) do
        if ExprReferencesName(TGingerTplMacro(Node).ParamDefaults[J], Name) then Exit(True);
      if TplNodesReferenceName(TGingerTplMacro(Node).Body, Name) then Exit(True);
    end
    else if Node is TGingerTplImport then
    begin
      if ExprReferencesName(TGingerTplImport(Node).NameExpr, Name) then Exit(True);
    end
    else if Node is TGingerTplFromImport then
    begin
      if ExprReferencesName(TGingerTplFromImport(Node).NameExpr, Name) then Exit(True);
    end
    else if Node is TGingerTplCallBlock then
    begin
      for J := 0 to High(TGingerTplCallBlock(Node).ParamDefaults) do
        if ExprReferencesName(TGingerTplCallBlock(Node).ParamDefaults[J], Name) then Exit(True);
      if ExprReferencesName(TGingerTplCallBlock(Node).CallExpr, Name) or
         TplNodesReferenceName(TGingerTplCallBlock(Node).Body, Name) then Exit(True);
    end;
  end;
end;

end.
