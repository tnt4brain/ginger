unit TestGingerLoader;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry,
  GingerValue, GingerContext, GingerTemplateAst, GingerLoader, GingerFilters;

type
  // Wraps TGingerDictLoader.Load to count calls, so a cache hit (no new
  // call) is observable without reaching into TGingerEnvironment internals.
  TCountingLoader = class
  private
    Dict: TGingerDictLoader;
  public
    CallCount: Integer;
    constructor Create(ADict: TGingerDictLoader);
    function Load(const Name: string; out Source: string): Boolean;
  end;

  TTestGingerLoader = class(TTestCase)
  private
    Ctx: TGingerContext;
    Dict: TGingerDictLoader;
    TempDir: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestDictLoaderRoundTrip;
    procedure TestEnvironmentCachesParsedTemplate;
    procedure TestUnknownTemplateRaises;
    procedure TestUnassignedLoaderRaises;
    procedure TestRenderTemplateByName;
    // ADR-0037: TrimBlocks/LstripBlocks are environment-level, applied at
    // GetTemplate's own parse time -- this must reach an included
    // template too, since {% include %} re-enters GetTemplate rather
    // than parsing its child directly.
    procedure TestEnvironmentTrimBlocksAppliesToIncludedTemplateToo;
    procedure TestEnvironmentTrimBlocksViaIncludeMatchesSourceLevelStrip;
    procedure TestFileSystemLoaderRoundTrip;
    procedure TestFileSystemLoaderRejectsTraversal;
    procedure TestFileSystemLoaderUnknownFile;
    // Environment.RegisterGlobal: the Jinja-equivalent custom-globals API
    // (env.globals in real Jinja), mirroring the plain-value/precedence
    // rules GingerRegisterFilter/Test already have for filters.
    procedure TestRegisterGlobalIsVisibleWithoutContextData;
    procedure TestRegisterGlobalLosesToAContextVariableOfTheSameName;
    procedure TestRegisterGlobalCanShadowAHardcodedBuiltin;
    procedure TestRegisterGlobalOverwritesPreviousValueForSameName;
    procedure TestRegisterGlobalIsVisibleInsideImportedModule;
    // Environment.RegisterFilter/RegisterEvalCtxFilter/RegisterTest: the
    // Jinja-equivalent per-Environment env.filters/env.tests, mirroring
    // RegisterGlobal above -- unlike the process-wide
    // GingerRegisterFilter/GingerRegisterTest (GingerFilters.pas), two
    // different TGingerEnvironment instances get two different
    // filter/test sets.
    procedure TestRegisterFilterIsCallableLikeABuiltin;
    procedure TestRegisterEvalCtxFilterIsCallableLikeABuiltin;
    procedure TestRegisterTestIsUsableLikeABuiltin;
    procedure TestRegisterFilterCanShadowAProcessWideFilterOfTheSameName;
    procedure TestRegisterFilterOverwritesPreviousValueForSameName;
    procedure TestRegisterFilterIsVisibleInsideImportedModule;
    procedure TestRegisterFilterIsNotSharedBetweenTwoEnvironments;
    // ADR-0055: map('name')/select('name') (GingerDispatchFilterByName/
    // SelectOrReject's by-name dispatch) must see an Environment-
    // registered filter/test too, not just a process-wide one --
    // the gap ADR-0053 left open.
    procedure TestMapByFilterNameSeesAnEnvironmentRegisteredFilter;
    procedure TestSelectByTestNameSeesAnEnvironmentRegisteredTest;
  end;

implementation

// Standalone routines registered below, exactly as an external user would
// write them against the public TGingerFilterFunc/TGingerEvalCtxFilterFunc/
// TGingerTestFunc types.
function EnvFilterShout(const Value: TGingerValue;
  const Args: TGingerValueArray; const KwNames: array of string;
  const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := GingerStr(UpperCase(GingerToDisplayString(Value)) + '!!!');
end;

function EnvFilterWhisper(const Value: TGingerValue;
  const Args: TGingerValueArray; const KwNames: array of string;
  const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := GingerStr(LowerCase(GingerToDisplayString(Value)) + '...');
end;

function EnvEvalCtxFilterLoud(const Value: TGingerValue;
  const Args: TGingerValueArray; const KwNames: array of string;
  const KwValues: TGingerValueArray; Autoescape: Boolean;
  const Locale: string; TitlecaseWords: Boolean): TGingerValue;
begin
  Result := GingerStr(UpperCase(GingerToDisplayString(Value)));
end;

function EnvTestIsTheAnswer(const Value: TGingerValue;
  const Args: TGingerValueArray): Boolean;
begin
  Result := GingerToDisplayString(Value) = '42';
end;

{ TCountingLoader }

constructor TCountingLoader.Create(ADict: TGingerDictLoader);
begin
  inherited Create;
  Dict := ADict;
  CallCount := 0;
end;

function TCountingLoader.Load(const Name: string; out Source: string): Boolean;
begin
  Inc(CallCount);
  Result := Dict.Load(Name, Source);
end;

{ TTestGingerLoader }

procedure TTestGingerLoader.SetUp;
begin
  Ctx := TGingerContext.Create;
  Dict := TGingerDictLoader.Create;
  TempDir := '';
end;

procedure TTestGingerLoader.TearDown;
begin
  Ctx.Free;
  Dict.Free;
  if (TempDir <> '') and DirectoryExists(TempDir) then
  begin
    DeleteFile(TempDir + 'tpl.txt');
    RemoveDir(TempDir);
  end;
end;

procedure TTestGingerLoader.TestDictLoaderRoundTrip;
var
  Source: string;
begin
  Dict.SetTemplate('greeting.txt', 'Hello, {{ name }}!');
  AssertTrue(Dict.Load('greeting.txt', Source));
  AssertEquals('Hello, {{ name }}!', Source);
  AssertFalse(Dict.Load('nope.txt', Source));
end;

procedure TTestGingerLoader.TestEnvironmentCachesParsedTemplate;
var
  Counting: TCountingLoader;
  Env: TGingerEnvironment;
begin
  Dict.SetTemplate('t.txt', 'x');
  Counting := TCountingLoader.Create(Dict);
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Counting.Load;
    Env.GetTemplate('t.txt');
    Env.GetTemplate('t.txt');
    Env.GetTemplate('t.txt');
    AssertEquals(1, Counting.CallCount); // only the first call missed the cache
  finally
    Env.Free;
    Counting.Free;
  end;
end;

procedure TTestGingerLoader.TestUnknownTemplateRaises;
var
  Env: TGingerEnvironment;
begin
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    try
      Env.GetTemplate('nope.txt');
      Fail('expected EGingerTemplateNotFound for an unknown template');
    except
      on E: EGingerTemplateNotFound do
        ; // expected
    end;
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestUnassignedLoaderRaises;
var
  Env: TGingerEnvironment;
begin
  Env := TGingerEnvironment.Create;
  try
    try
      Env.GetTemplate('anything.txt');
      Fail('expected EGingerTemplateNotFound with no loader assigned');
    except
      on E: EGingerTemplateNotFound do
        ; // expected
    end;
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRenderTemplateByName;
var
  Env: TGingerEnvironment;
begin
  Dict.SetTemplate('greeting.txt', 'Hello, {{ name }}!');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Ctx.SetVar('name', GingerStr('World'));
    AssertEquals('Hello, World!', Env.RenderTemplate('greeting.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestEnvironmentTrimBlocksAppliesToIncludedTemplateToo;
var
  Env: TGingerEnvironment;
begin
  // Jinja (trim_blocks=True, lstrip_blocks=True):
  // "    {% if true %}\n    X\n    {% endif %}Y" -> "    X" + LF + "Y".
  // The trailing "Y" keeps this purely a flags-threading test: it is
  // not testing the trailing-newline strip at all (that has its own
  // dedicated tests in TestGingerRender.pas), just that TrimBlocks and
  // LstripBlocks, set on the environment, actually reach child.txt's
  // own GetTemplate call via {% include %}, not only a top-level one.
  Dict.SetTemplate('main.txt', '{% include "child.txt" %}');
  Dict.SetTemplate('child.txt', '    {% if true %}' + #10 + '    X' + #10 +
    '    {% endif %}Y');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.TrimBlocks := True;
    Env.LstripBlocks := True;
    // Would render "    " + LF + "    X" + LF + "    Y" (both tags' own
    // indentation and the newline right after "if true %}" all kept) if
    // these flags never reached child.txt's own GetTemplate call.
    AssertEquals('    X' + #10 + 'Y', Env.RenderTemplate('main.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestEnvironmentTrimBlocksViaIncludeMatchesSourceLevelStrip;
var
  Env: TGingerEnvironment;
begin
  // The exact shape that originally exposed the bug this ADR's own
  // trailing-newline-strip fix closes: ground-truthed directly
  // (jinja2.Environment(trim_blocks=True), DictLoader with this same
  // main.txt/child.txt pair) and rendered through Ginger with TrimBlocks
  // -- both give "X\n". Before that fix, the old per-render strip ran
  // again on child.txt's own already-stripped "X\n" result once more
  // when main.txt's own GingerRenderTemplate call embedded it, losing
  // the newline a second time and yielding "X" instead.
  Dict.SetTemplate('main.txt', '{% include "child.txt" %}');
  Dict.SetTemplate('child.txt', '{% if true %}' + #10 + 'X' + #10 +
    '{% endif %}' + #10);
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.TrimBlocks := True;
    AssertEquals('X' + #10, Env.RenderTemplate('main.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestFileSystemLoaderRoundTrip;
var
  FsLoader: TGingerFileSystemLoader;
  Source: string;
  SL: TStringList;
begin
  TempDir := IncludeTrailingPathDelimiter(GetTempDir(True)) + 'ginger_loader_test' + PathDelim;
  ForceDirectories(TempDir);
  SL := TStringList.Create;
  try
    SL.Text := 'file contents';
    SL.SaveToFile(TempDir + 'tpl.txt');
  finally
    SL.Free;
  end;

  FsLoader := TGingerFileSystemLoader.Create(TempDir);
  try
    AssertTrue(FsLoader.Load('tpl.txt', Source));
    AssertEquals('file contents', Trim(Source));
  finally
    FsLoader.Free;
  end;
end;

procedure TTestGingerLoader.TestFileSystemLoaderRejectsTraversal;
var
  FsLoader: TGingerFileSystemLoader;
  Source: string;
begin
  TempDir := IncludeTrailingPathDelimiter(GetTempDir(True)) + 'ginger_loader_test' + PathDelim;
  ForceDirectories(TempDir);
  FsLoader := TGingerFileSystemLoader.Create(TempDir);
  try
    AssertFalse(FsLoader.Load('..' + PathDelim + 'secret.txt', Source));
  finally
    FsLoader.Free;
  end;
end;

procedure TTestGingerLoader.TestFileSystemLoaderUnknownFile;
var
  FsLoader: TGingerFileSystemLoader;
  Source: string;
begin
  TempDir := IncludeTrailingPathDelimiter(GetTempDir(True)) + 'ginger_loader_test' + PathDelim;
  ForceDirectories(TempDir);
  FsLoader := TGingerFileSystemLoader.Create(TempDir);
  try
    AssertFalse(FsLoader.Load('nope.txt', Source));
  finally
    FsLoader.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterGlobalIsVisibleWithoutContextData;
var
  Env: TGingerEnvironment;
begin
  Dict.SetTemplate('t.txt', 'Hello from {{ appName }}!');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterGlobal('appName', GingerStr('Ginger'));
    AssertEquals('Hello from Ginger!', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterGlobalLosesToAContextVariableOfTheSameName;
var
  Env: TGingerEnvironment;
begin
  Dict.SetTemplate('t.txt', '{{ x }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterGlobal('x', GingerStr('fromEnv'));
    Ctx.SetVar('x', GingerStr('fromContext'));
    AssertEquals('fromContext', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterGlobalCanShadowAHardcodedBuiltin;
var
  Env: TGingerEnvironment;
begin
  Dict.SetTemplate('t.txt', '{{ range }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterGlobal('range', GingerStr('shadowed'));
    AssertEquals('shadowed', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterGlobalOverwritesPreviousValueForSameName;
var
  Env: TGingerEnvironment;
begin
  Dict.SetTemplate('t.txt', '{{ x }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterGlobal('x', GingerStr('first'));
    Env.RegisterGlobal('x', GingerStr('second'));
    AssertEquals('second', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterGlobalIsVisibleInsideImportedModule;
var
  Env: TGingerEnvironment;
begin
  // "captured" is set from "appName" while mod.txt itself is rendered,
  // against the fresh ModuleCtx {% import %} creates -- not against
  // Ctx, the one Env.RenderTemplate seeded directly. Only reaching it
  // through "captured" (rather than referencing appName straight from
  // show()'s own body, which runs later against a namespace snapshot on
  // Ctx, same as every other imported-macro lookup) actually exercises
  // ModuleCtx inheriting EnvGlobals.
  Dict.SetTemplate('mod.txt',
    '{% set captured = appName %}{% macro show() %}{{ captured }}{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% import "mod.txt" as m %}{{ m.show() }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterGlobal('appName', GingerStr('Ginger'));
    AssertEquals('Ginger', Env.RenderTemplate('main.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterFilterIsCallableLikeABuiltin;
var
  Env: TGingerEnvironment;
begin
  Dict.SetTemplate('t.txt', '{{ "hi" | shout }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterFilter('shout', @EnvFilterShout);
    AssertEquals('HI!!!', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterEvalCtxFilterIsCallableLikeABuiltin;
var
  Env: TGingerEnvironment;
begin
  Dict.SetTemplate('t.txt', '{{ "hi" | loud }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterEvalCtxFilter('loud', @EnvEvalCtxFilterLoud);
    AssertEquals('HI', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterTestIsUsableLikeABuiltin;
var
  Env: TGingerEnvironment;
begin
  Dict.SetTemplate('t.txt', '{{ 42 is theanswer }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterTest('theanswer', @EnvTestIsTheAnswer);
    AssertEquals('True', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterFilterCanShadowAProcessWideFilterOfTheSameName;
var
  Env: TGingerEnvironment;
begin
  // "upper" is a process-wide built-in (GingerRegisterEvalCtxFilter in
  // GingerFilters.pas) -- an Environment-registered filter of the *plain*
  // kind under the same name must still win, regardless of the kind
  // mismatch (see GingerEval.pas's TGingerFilter dispatch order).
  Dict.SetTemplate('t.txt', '{{ "hi" | upper }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterFilter('upper', @EnvFilterShout);
    AssertEquals('HI!!!', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterFilterOverwritesPreviousValueForSameName;
var
  Env: TGingerEnvironment;
begin
  Dict.SetTemplate('t.txt', '{{ "hi" | shout }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterFilter('shout', @EnvFilterWhisper);
    Env.RegisterFilter('shout', @EnvFilterShout);
    AssertEquals('HI!!!', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterFilterIsVisibleInsideImportedModule;
var
  Env: TGingerEnvironment;
begin
  // Same shape as TestRegisterGlobalIsVisibleInsideImportedModule: forces
  // evaluation against the fresh ModuleCtx {% import %} creates, which
  // must inherit EnvFilters from GingerRender.pas's ImportModuleNamespace.
  Dict.SetTemplate('mod.txt',
    '{% set captured = "hi" | shout %}{% macro show() %}{{ captured }}{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% import "mod.txt" as m %}{{ m.show() }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterFilter('shout', @EnvFilterShout);
    AssertEquals('HI!!!', Env.RenderTemplate('main.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestRegisterFilterIsNotSharedBetweenTwoEnvironments;
var
  EnvA, EnvB: TGingerEnvironment;
  DictB: TGingerDictLoader;
  CtxB: TGingerContext;
begin
  // The exact gap the user flagged: two TGingerEnvironment instances used
  // to necessarily share the same filter/test set (process-wide
  // GingerRegisterFilter) even though they could already have different
  // globals -- not Jinja-like, since real Jinja scopes env.filters per
  // Environment just like env.globals. EnvB never registers "shout", so
  // the same template raises there instead of silently finding EnvA's.
  Dict.SetTemplate('t.txt', '{{ "hi" | shout }}');
  DictB := TGingerDictLoader.Create;
  CtxB := TGingerContext.Create;
  EnvA := TGingerEnvironment.Create;
  EnvB := TGingerEnvironment.Create;
  try
    DictB.SetTemplate('t.txt', '{{ "hi" | shout }}');
    EnvA.Loader := @Dict.Load;
    EnvB.Loader := @DictB.Load;
    EnvA.RegisterFilter('shout', @EnvFilterShout);
    AssertEquals('HI!!!', EnvA.RenderTemplate('t.txt', Ctx));
    try
      EnvB.RenderTemplate('t.txt', CtxB);
      Fail('expected an unknown-filter error: EnvB never registered "shout"');
    except
      on E: Exception do
        ; // expected -- no filter named "shout" visible to EnvB
    end;
  finally
    EnvA.Free;
    EnvB.Free;
    DictB.Free;
    CtxB.Free;
  end;
end;

procedure TTestGingerLoader.TestMapByFilterNameSeesAnEnvironmentRegisteredFilter;
var
  Env: TGingerEnvironment;
begin
  // "shout" exists only on Env, never process-wide (GingerRegisterFilter)
  // -- only reachable here if GingerDispatchFilterByName's new EnvFilters
  // parameter actually gets consulted.
  Dict.SetTemplate('t.txt', '{{ ["a", "b"] | map("shout") | join(",") }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterFilter('shout', @EnvFilterShout);
    AssertEquals('A!!!,B!!!', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

procedure TTestGingerLoader.TestSelectByTestNameSeesAnEnvironmentRegisteredTest;
var
  Env: TGingerEnvironment;
begin
  // "theanswer" exists only on Env, never process-wide (GingerRegisterTest)
  // -- only reachable here if SelectOrReject's new EnvTests parameter
  // actually gets consulted.
  Dict.SetTemplate('t.txt', '{{ [40, 41, 42] | select("theanswer") | join(",") }}');
  Env := TGingerEnvironment.Create;
  try
    Env.Loader := @Dict.Load;
    Env.RegisterTest('theanswer', @EnvTestIsTheAnswer);
    AssertEquals('42', Env.RenderTemplate('t.txt', Ctx));
  finally
    Env.Free;
  end;
end;

initialization
  RegisterTest(TTestGingerLoader);

end.
