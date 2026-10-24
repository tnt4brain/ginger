unit TestGingerLoader;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry,
  GingerValue, GingerContext, GingerTemplateAst, GingerLoader;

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
    procedure TestFileSystemLoaderRoundTrip;
    procedure TestFileSystemLoaderRejectsTraversal;
    procedure TestFileSystemLoaderUnknownFile;
  end;

implementation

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

initialization
  RegisterTest(TTestGingerLoader);

end.
