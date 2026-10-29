{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerLoader;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, GingerValue, GingerTemplateAst, GingerTemplateParser, GingerContext,
  GingerRender;

type
  // Returns True and the template's source in Source, or False for "no such
  // template" (the environment decides the exception, not the loader).
  TGingerLoaderFunc = function(const Name: string; out Source: string): Boolean of object;

  EGingerTemplateNotFound = class(Exception);

  // An in-memory name -> source map. For embedded templates and for tests
  // that should not depend on real files on disk.
  TGingerDictLoader = class
  private
    Names: array of string;
    Sources: array of string;
  public
    procedure SetTemplate(const Name, Source: string);
    function Load(const Name: string; out Source: string): Boolean;
  end;

  // Name is a relative path resolved under BaseDir. A Name that resolves
  // outside BaseDir (e.g. "../secret") is rejected (Load returns False) --
  // a template name is caller-controlled input, not necessarily trusted.
  TGingerFileSystemLoader = class
  private
    FBaseDir: string; // always ExpandFileName'd, with a trailing path delimiter
  public
    constructor Create(const ABaseDir: string);
    function Load(const Name: string; out Source: string): Boolean;
  end;

  // Owns a loader and caches every template it has parsed, by name, for its
  // own lifetime (no mtime-based reloading -- recreate the environment to
  // pick up edits).
  TGingerEnvironment = class
  private
    FLoader: TGingerLoaderFunc;
    CacheNames: array of string;
    CacheNodes: array of TGingerTplNodeArray;
    FGlobals: TGingerEnvGlobalArray;
    function FindCached(const Name: string; out Nodes: TGingerTplNodeArray): Boolean;
  public
    // Applied to Ctx.Autoescape for the duration of every RenderTemplate
    // call through this environment (ADR-0023), restored to whatever it
    // was before the call afterwards -- the environment's setting always
    // wins for a render it drives directly, matching the Flask-style
    // "set it once on the environment" story real Jinja's own
    // Environment(autoescape=...) supports. A caller wanting a *nested*
    // render to differ uses {% autoescape %} inside the template, or
    // calls GingerRenderTemplate directly instead of going through here.
    DefaultAutoescape: Boolean;
    // ADR-0037: real Jinja's trim_blocks/lstrip_blocks, applied at
    // *parse* time (GetTemplate's own GingerParseTemplate call) rather
    // than per-render like DefaultAutoescape above -- matching
    // upstream, where these are also construction-time-only Environment
    // options. Since a template's parsed Nodes are cached by name on
    // first GetTemplate, set these before the first render of any given
    // template name; changing them afterwards has no effect on an
    // already-cached template (same caveat real Jinja has for changing
    // Environment options after templates have already been compiled).
    TrimBlocks: Boolean;
    LstripBlocks: Boolean;
    destructor Destroy; override;
    property Loader: TGingerLoaderFunc read FLoader write FLoader;
    // The real Jinja equivalent is assigning into env.globals. Ginger
    // has no dict-like property to assign into (TGingerEnvGlobalArray
    // is an internal type, not something a caller builds directly), so
    // this is a method instead: registering the same Name twice
    // overwrites the earlier Value, matching a dict's own semantics.
    // Every RenderTemplate call below shares one copy of this array
    // (and a fresh {% import %} ModuleCtx inherits it too, in
    // GingerRender.pas's ImportModuleNamespace) -- it is not a plain
    // Ctx.SetVar, so unlike a render's own context data it survives
    // across separate renders through this same Environment, and a
    // plain context variable of the same name still wins over it (see
    // GingerGlobals.GingerLookupGlobal).
    procedure RegisterGlobal(const Name: string; const Value: TGingerValue);
    // Raises EGingerTemplateNotFound if Loader is unassigned or returns False.
    function GetTemplate(const Name: string): TGingerTplNodeArray;
    function RenderTemplate(const Name: string; Ctx: TGingerContext): string;
  end;

implementation

{ TGingerDictLoader }

procedure TGingerDictLoader.SetTemplate(const Name, Source: string);
var
  I: Integer;
begin
  for I := 0 to High(Names) do
    if Names[I] = Name then
    begin
      Sources[I] := Source;
      Exit;
    end;
  SetLength(Names, Length(Names) + 1);
  SetLength(Sources, Length(Sources) + 1);
  Names[High(Names)] := Name;
  Sources[High(Sources)] := Source;
end;

function TGingerDictLoader.Load(const Name: string; out Source: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Names) do
    if Names[I] = Name then
    begin
      Source := Sources[I];
      Exit(True);
    end;
  Result := False;
end;

{ TGingerFileSystemLoader }

constructor TGingerFileSystemLoader.Create(const ABaseDir: string);
begin
  inherited Create;
  FBaseDir := IncludeTrailingPathDelimiter(ExpandFileName(ABaseDir));
end;

function TGingerFileSystemLoader.Load(const Name: string; out Source: string): Boolean;
var
  FullPath: string;
  SL: TStringList;
begin
  Result := False;
  FullPath := ExpandFileName(FBaseDir + Name);
  // Must still live under FBaseDir after resolving "..": a plain prefix
  // check on the *resolved* path, not the raw Name, is what actually
  // stops traversal.
  if Copy(FullPath, 1, Length(FBaseDir)) <> FBaseDir then Exit;
  if not FileExists(FullPath) then Exit;

  SL := TStringList.Create;
  try
    SL.LoadFromFile(FullPath);
    Source := SL.Text;
    Result := True;
  finally
    SL.Free;
  end;
end;

{ TGingerEnvironment }

destructor TGingerEnvironment.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(CacheNodes) do
    FreeTplNodes(CacheNodes[I]);
  inherited Destroy;
end;

function TGingerEnvironment.FindCached(const Name: string; out Nodes: TGingerTplNodeArray): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(CacheNames) do
    if CacheNames[I] = Name then
    begin
      Nodes := CacheNodes[I];
      Exit(True);
    end;
  Result := False;
end;

function TGingerEnvironment.GetTemplate(const Name: string): TGingerTplNodeArray;
var
  Source: string;
  Nodes: TGingerTplNodeArray;
begin
  if FindCached(Name, Nodes) then Exit(Nodes);

  if not Assigned(FLoader) or not FLoader(Name, Source) then
    raise EGingerTemplateNotFound.CreateFmt('Ginger: template not found: %s', [Name]);

  Nodes := GingerParseTemplate(Source, TrimBlocks, LstripBlocks);
  SetLength(CacheNames, Length(CacheNames) + 1);
  SetLength(CacheNodes, Length(CacheNodes) + 1);
  CacheNames[High(CacheNames)] := Name;
  CacheNodes[High(CacheNodes)] := Nodes;
  Result := Nodes;
end;

procedure TGingerEnvironment.RegisterGlobal(const Name: string; const Value: TGingerValue);
var
  I: Integer;
begin
  for I := 0 to High(FGlobals) do
    if FGlobals[I].Name = Name then
    begin
      FGlobals[I].Value := Value;
      Exit;
    end;
  SetLength(FGlobals, Length(FGlobals) + 1);
  FGlobals[High(FGlobals)].Name := Name;
  FGlobals[High(FGlobals)].Value := Value;
end;

function TGingerEnvironment.RenderTemplate(const Name: string; Ctx: TGingerContext): string;
var
  SavedAutoescape: Boolean;
begin
  Ctx.EnvGlobals := FGlobals;
  // A render-scoped frame, popped (and anything it owns, e.g. a
  // top-level macro, freed) when this call returns -- without it,
  // every top-level {% set %}/{% macro %}/preamble binding from this
  // render lands in Ctx's permanent frame 0 and outlives the call,
  // which is a real problem for a Ctx reused across many renders (a
  // long-lived "globals" Ctx shared across requests, ADR-0016's
  // stated case): unbounded growth, and a use-after-free the moment a
  // later render invokes a macro callable whose body was already
  // freed with the template Nodes that defined it (ADR-0016 amendment).
  // GingerRenderTemplate itself stays frame-neutral -- {% include %}/
  // {% import %} already push their own frame before calling it
  // recursively, and import's ModuleCtx.DumpFrame(0)/
  // TakeOwnedObjects(0) specifically depend on a module's top-level
  // bindings landing in *that* frame, not one more level in.
  SavedAutoescape := Ctx.Autoescape;
  Ctx.PushFrame;
  try
    // The environment's default can only turn escaping ON for this
    // render, never off -- an unset (False) DefaultAutoescape must
    // never undo a caller's own Ctx.Autoescape := True (ADR-0021's own
    // documented recipe), or a zero-valued Boolean would silently
    // defeat an XSS-defense switch.
    Ctx.Autoescape := Ctx.Autoescape or DefaultAutoescape;
    Result := GingerRenderTemplate(GetTemplate(Name), Ctx, @GetTemplate);
  finally
    Ctx.Autoescape := SavedAutoescape;
    Ctx.PopFrame;
  end;
end;

end.
