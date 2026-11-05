unit TestGingerRtti;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry,
  GingerValue, GingerContext, GingerTemplateAst, GingerTemplateParser,
  GingerFilters, GingerEval, GingerRender, GingerRtti;

type
  // ADR-0055: a plain published-property class standing in for "some
  // existing Pascal object the host app already has."
  TRttiTestAddress = class(TPersistent)
  private
    FCity: string;
  published
    property City: string read FCity write FCity;
  end;

  TRttiTestStatus = (rtsActive, rtsSuspended);

  TRttiTestPerson = class(TPersistent)
  private
    FName: string;
    FAge: Integer;
    FHeight: Double;
    FActive: Boolean;
    FStatus: TRttiTestStatus;
    FAddress: TRttiTestAddress;
    FTags: TStringList;
  public
    constructor Create;
    destructor Destroy; override;
  published
    property Name: string read FName write FName;
    property Age: Integer read FAge write FAge;
    property Height: Double read FHeight write FHeight;
    property Active: Boolean read FActive write FActive;
    property Status: TRttiTestStatus read FStatus write FStatus;
    property Address: TRttiTestAddress read FAddress write FAddress;
    property Tags: TStringList read FTags write FTags;
  end;

  TTestGingerRtti = class(TTestCase)
  private
    Ctx: TGingerContext;
    Person: TRttiTestPerson;
    function RenderOf(const Source: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestScalarProperties;
    procedure TestNestedObjectProperty;
    procedure TestNilObjectPropertyIsNone;
    procedure TestTStringsBecomesIterableList;
    procedure TestLengthFilterOnConvertedList;
    procedure TestSnapshotDoesNotSeeLaterMutation;
    procedure TestMaxDepthZeroYieldsClassNamePlaceholder;
  end;

implementation

constructor TRttiTestPerson.Create;
begin
  inherited Create;
  FAddress := TRttiTestAddress.Create;
  FTags := TStringList.Create;
end;

destructor TRttiTestPerson.Destroy;
begin
  FTags.Free;
  FAddress.Free;
  inherited Destroy;
end;

function TTestGingerRtti.RenderOf(const Source: string): string;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate(Source);
  try
    Ctx.PushFrame;
    try
      Result := GingerRenderTemplate(Nodes, Ctx);
    finally
      Ctx.PopFrame;
    end;
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerRtti.SetUp;
begin
  GingerRegisterBuiltins;
  Ctx := TGingerContext.Create;
  Person := TRttiTestPerson.Create;
  Person.Name := 'Ada Lovelace';
  Person.Age := 36;
  Person.Height := 1.68;
  Person.Active := True;
  Person.Status := rtsActive;
  Person.Address.City := 'London';
  Person.Tags.Add('mathematician');
  Person.Tags.Add('writer');
end;

procedure TTestGingerRtti.TearDown;
begin
  Person.Free;
  Ctx.Free;
end;

procedure TTestGingerRtti.TestScalarProperties;
begin
  Ctx.SetVar('p', GingerFromObject(Person));
  AssertEquals('Ada Lovelace,36,True', RenderOf('{{ p.Name }},{{ p.Age }},{{ p.Active }}'));
end;

procedure TTestGingerRtti.TestNestedObjectProperty;
begin
  Ctx.SetVar('p', GingerFromObject(Person));
  AssertEquals('London', RenderOf('{{ p.Address.City }}'));
end;

procedure TTestGingerRtti.TestNilObjectPropertyIsNone;
begin
  Person.Address.Free;
  Person.Address := nil;
  // Accessing a nil-valued converted property reads back as Ginger's
  // None, not a crash or an Undefined -- GetObjectProp on a nil-valued
  // property returns nil, and GingerFromObject(nil) is GingerNone.
  Ctx.SetVar('p', GingerFromObject(Person));
  AssertEquals('None', RenderOf('{{ p.Address }}'));
end;

procedure TTestGingerRtti.TestTStringsBecomesIterableList;
begin
  Ctx.SetVar('p', GingerFromObject(Person));
  AssertEquals('mathematician,writer', RenderOf(
    '{% for t in p.Tags %}{{ t }}{% if not loop.last %},{% endif %}{% endfor %}'));
end;

procedure TTestGingerRtti.TestLengthFilterOnConvertedList;
begin
  Ctx.SetVar('p', GingerFromObject(Person));
  AssertEquals('2', RenderOf('{{ p.Tags|length }}'));
end;

procedure TTestGingerRtti.TestSnapshotDoesNotSeeLaterMutation;
begin
  Ctx.SetVar('p', GingerFromObject(Person));
  Person.Name := 'Changed Name';
  AssertEquals('Ada Lovelace', RenderOf('{{ p.Name }}'));
end;

procedure TTestGingerRtti.TestMaxDepthZeroYieldsClassNamePlaceholder;
begin
  Ctx.SetVar('p', GingerFromObject(Person, 0));
  AssertEquals('<TRttiTestPerson>', RenderOf('{{ p }}'));
end;

initialization
  RegisterTest(TTestGingerRtti);

end.
