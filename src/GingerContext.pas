{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerContext;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerValue, GingerFilters;

type
  TGingerObjectArray = array of TObject;

  // TGingerEnvironment.RegisterGlobal (GingerLoader.pas) appends to one
  // of these; GingerLookupGlobal (GingerGlobals.pas) reads it back off
  // whatever Ctx is live. Declared here, not in GingerLoader.pas, so
  // GingerContext/GingerGlobals need not depend on the environment unit
  // at all -- see EnvGlobals below.
  TGingerEnvGlobalEntry = record
    Name: string;
    Value: TGingerValue;
  end;
  TGingerEnvGlobalArray = array of TGingerEnvGlobalEntry;

  // TGingerEnvFilterArray/TGingerEnvEvalCtxFilterArray/TGingerEnvTestArray
  // live in GingerFilters.pas (ADR-0053), not here, to avoid a
  // unit-dependency cycle; this unit's uses clause pulls them in.

  // ADR-0024: the escaping decision baked in wherever {{ }}/"~" sit,
  // kept separate from Autoescape (below) -- a macro/caller()/block
  // body's own output escapes per where it was written, while its
  // return value and any filter it calls use the live call site.
  // laDefer (the zero value) means no literal {% autoescape %} is
  // lexically active -- fall through to Autoescape.
  TGingerLexicalAutoescape = (laDefer, laTrue, laFalse);

  // What HideFramesAbove set aside, for UnhideFrames to put back (ADR-0010).
  TGingerHiddenFrames = record
    Frames: array of TGingerValueArray;
    FrameNames: array of array of string;
    OwnedObjects: array of array of TObject;
  end;

  // A stack of name->value frames. Innermost frame (last in Frames) is
  // searched first, so a `for` loop variable shadows an outer name of the
  // same spelling and is gone the moment its frame is popped.
  TGingerContext = class
  private
    Frames: array of TGingerValueArray; // parallel to FrameNames
    FrameNames: array of array of string;
    // A macro's callable (ADR-0009) must outlive the RenderBody call
    // that defines it; owning it here ties its lifetime to the frame
    // its {% macro %} binding lives in.
    OwnedObjects: array of array of TObject;
    // Names of templates currently being loaded via {% include %}/
    // {% extends %}/{% import %}/{% from import %}, outermost first --
    // a stack, not a "visited" set, so the same template included twice
    // in a row isn't mistaken for a cycle; only unbounded nesting trips
    // MaxLoadDepth (ADR-0011).
    LoadChain: array of string;
  public
    // ADR-0039: which frame OwnObjectAtRoot owns into -- the frame the
    // outermost caller pushed for THIS render, captured once per
    // outermost entry. Never frame 0 unconditionally: a caller that
    // already pushed a persistent frame 0 before rendering would
    // otherwise leak Binders onto it forever instead of freeing them.
    RenderRootFrame: Integer;
    // ADR-0021: whether {{ output }} HTML-escapes a non-Safe gvString.
    // Defaults False. Lives on Ctx, not the environment, since RenderOf
    // and other direct callers bypass TGingerEnvironment entirely.
    Autoescape: Boolean;
    // ADR-0027: a deliberate Ginger-only extension (real Jinja's
    // |upper/|lower take no locale argument). Defaults to '' (locale-
    // independent). Recognizes 'tr'/'az'/'lt' casing exceptions; ADR-0031
    // adds 'nl' (a deliberate divergence, |title/|capitalize only).
    Locale: string;
    // ADR-0031: a deliberate, opt-in divergence from upstream |title --
    // makes |title use true Unicode titlecase (like |capitalize) instead
    // of plain uppercasing. Defaults False. See GingerUtf8.Utf8Title.
    TitlecaseWords: Boolean;
    // A dynamic array is a reference (FPC refcounts it), so assigning
    // TGingerEnvironment's own array here shares it rather than copying;
    // nothing here mutates it in place. GingerLookupGlobal checks
    // EnvGlobals as a fallback after the hardcoded six.
    EnvGlobals: TGingerEnvGlobalArray;
    // Same sharing/propagation story as EnvGlobals above, for
    // TGingerEnvironment.RegisterFilter/RegisterEvalCtxFilter/
    // RegisterTest (ADR-0053) -- checked first by GingerEval.pas's
    // dispatch and by GingerDispatchFilterByName's by-name mode.
    EnvFilters: TGingerEnvFilterArray;
    EnvEvalCtxFilters: TGingerEnvEvalCtxFilterArray;
    EnvTests: TGingerEnvTestArray;
    // ADR-0024: see TGingerLexicalAutoescape above. Read only by
    // EffectiveAutoescape below.
    LexicalAutoescape: TGingerLexicalAutoescape;
    // ADR-0024: the baseline a block body resets LexicalAutoescape to,
    // regardless of where its {% block %} tag or an ancestor's
    // {% autoescape %} sits. Kept in sync with OutermostBaseline by
    // GingerRenderTemplate on every entry.
    BlockBaseline: Boolean;
    // ADR-0024: Autoescape as it stood at the outermost
    // GingerRenderTemplate entry for this Ctx -- captured once and
    // reused, unchanged, by every nested {% include %}/{% import %}
    // re-entry, so an included/imported template's own baseline is
    // never contaminated by its dynamic surroundings.
    OutermostBaseline: Boolean;
    // ADR-0024: how many GingerRenderTemplate calls are nested on this
    // Ctx (include/import add one; {% extends %} does not) -- 0 only
    // before the first one, when OutermostBaseline is captured.
    RenderEntryDepth: Integer;
    // ADR-0024: LexicalAutoescape resolved to a concrete Boolean --
    // laTrue/laFalse used as-is, laDefer falls through to live
    // Autoescape. The one thing output/"~" sites should ever read.
    function EffectiveAutoescape: Boolean;
    destructor Destroy; override;
    procedure PushFrame;
    procedure PopFrame;
    procedure SetVar(const Name: string; const Value: TGingerValue);
    function GetVar(const Name: string): TGingerValue;
    // A gvDict of FrameIndex's own names/values -- harvests a rendered
    // module's top-level bindings for {% import %} (ADR-0009).
    function DumpFrame(FrameIndex: Integer): TGingerValue;
    // Obj is freed when the current (innermost) frame is popped -- see
    // OwnedObjects above.
    procedure OwnObject(Obj: TObject);
    // ADR-0039: Obj is freed when RenderRootFrame pops, not whatever
    // frame is innermost right now -- used by range()/dict()/cycler()/
    // joiner()/namespace() binders, whose objects can be assigned onto
    // something outliving the frame they were created in.
    procedure OwnObjectAtRoot(Obj: TObject);
    // Hands back FrameIndex's owned objects and clears that frame's own
    // list, so destroying this context no longer frees them -- used by
    // {% import %} (ADR-0009) to move a macro's lifetime onward.
    function TakeOwnedObjects(FrameIndex: Integer): TGingerObjectArray;
    // How many frames are on the stack -- a caller() callable (ADR-0010)
    // records this at the call site to tell its own frames from the macro's.
    function FrameDepth: Integer;
    // How deep LoadChain currently is -- used by tests to confirm a
    // raising include/extends/import/macro/caller() path leaves no
    // stale entry behind (ADR-0016).
    function LoadDepth: Integer;
    // Temporarily removes every frame above Depth (without freeing their
    // owned objects) so a caller() callable can render against the call
    // site's scope (ADR-0010). UnhideFrames puts them back; pair in a
    // try/finally.
    function HideFramesAbove(Depth: Integer): TGingerHiddenFrames;
    procedure UnhideFrames(const Hidden: TGingerHiddenFrames);
    // Pushes Name onto LoadChain, raising if that makes the chain deeper
    // than MaxLoadDepth -- the error message prints the whole chain, so
    // a genuine cycle is obvious rather than looking like a crash
    // (ADR-0011). Always pair with PopLoad in a try/finally.
    procedure PushLoad(const Name: string);
    procedure PopLoad;
    // {% import %} renders into a brand-new TGingerContext (ADR-0009);
    // without this, its LoadChain would restart at zero and never catch
    // an import cycle the way an include/extends cycle would (ADR-0011).
    procedure CopyLoadChainFrom(Src: TGingerContext);
  end;

// Scans Ctx.EnvFilters/EnvEvalCtxFilters/EnvTests by name -- see those
// fields' own comment above for the precedence story. Free functions,
// not methods, matching GingerGlobals.GingerLookupGlobal's own shape.
function GingerLookupEnvFilter(Ctx: TGingerContext; const Name: string;
  out Func: TGingerFilterFunc): Boolean;
function GingerLookupEnvEvalCtxFilter(Ctx: TGingerContext; const Name: string;
  out Func: TGingerEvalCtxFilterFunc): Boolean;
function GingerLookupEnvTest(Ctx: TGingerContext; const Name: string;
  out Func: TGingerTestFunc): Boolean;

const
  // A pragmatic cap, not a reproduction of any real-world limit -- deep
  // enough no legitimate recursive template hits it, while a real cycle
  // still fails fast (ADR-0011).
  MaxLoadDepth = 100;

implementation

function TGingerContext.EffectiveAutoescape: Boolean;
begin
  case LexicalAutoescape of
    laTrue: Result := True;
    laFalse: Result := False;
  else
    Result := Autoescape;
  end;
end;

destructor TGingerContext.Destroy;
begin
  while Length(Frames) > 0 do PopFrame;
  inherited Destroy;
end;

procedure TGingerContext.PushFrame;
begin
  SetLength(Frames, Length(Frames) + 1);
  SetLength(FrameNames, Length(FrameNames) + 1);
  SetLength(OwnedObjects, Length(OwnedObjects) + 1);
end;

procedure TGingerContext.PopFrame;
var
  I: Integer;
begin
  for I := 0 to High(OwnedObjects[High(OwnedObjects)]) do
    OwnedObjects[High(OwnedObjects)][I].Free;
  SetLength(Frames, Length(Frames) - 1);
  SetLength(FrameNames, Length(FrameNames) - 1);
  SetLength(OwnedObjects, Length(OwnedObjects) - 1);
end;

procedure TGingerContext.OwnObject(Obj: TObject);
var
  Top: Integer;
begin
  if Length(Frames) = 0 then PushFrame;
  Top := High(OwnedObjects);
  SetLength(OwnedObjects[Top], Length(OwnedObjects[Top]) + 1);
  OwnedObjects[Top][High(OwnedObjects[Top])] := Obj;
end;

procedure TGingerContext.OwnObjectAtRoot(Obj: TObject);
var
  Root: Integer;
begin
  if Length(Frames) = 0 then PushFrame;
  Root := RenderRootFrame;
  if (Root < 0) or (Root > High(OwnedObjects)) then Root := 0;
  SetLength(OwnedObjects[Root], Length(OwnedObjects[Root]) + 1);
  OwnedObjects[Root][High(OwnedObjects[Root])] := Obj;
end;

procedure TGingerContext.SetVar(const Name: string; const Value: TGingerValue);
var
  Top: Integer;
  I: Integer;
begin
  if Length(Frames) = 0 then PushFrame;
  Top := High(Frames);
  for I := 0 to High(FrameNames[Top]) do
    if FrameNames[Top][I] = Name then
    begin
      Frames[Top][I] := Value;
      Exit;
    end;
  SetLength(FrameNames[Top], Length(FrameNames[Top]) + 1);
  SetLength(Frames[Top], Length(Frames[Top]) + 1);
  FrameNames[Top][High(FrameNames[Top])] := Name;
  Frames[Top][High(Frames[Top])] := Value;
end;

function TGingerContext.GetVar(const Name: string): TGingerValue;
var
  F, I: Integer;
begin
  for F := High(Frames) downto Low(Frames) do
    for I := 0 to High(FrameNames[F]) do
      if FrameNames[F][I] = Name then
        Exit(Frames[F][I]);
  Result := GingerUndefined;
end;

function TGingerContext.TakeOwnedObjects(FrameIndex: Integer): TGingerObjectArray;
begin
  if (FrameIndex < 0) or (FrameIndex > High(OwnedObjects)) then Exit(nil);
  Result := OwnedObjects[FrameIndex];
  OwnedObjects[FrameIndex] := nil;
end;

function TGingerContext.FrameDepth: Integer;
begin
  Result := Length(Frames);
end;

function TGingerContext.HideFramesAbove(Depth: Integer): TGingerHiddenFrames;
begin
  Result.Frames := Copy(Frames, Depth, Length(Frames) - Depth);
  Result.FrameNames := Copy(FrameNames, Depth, Length(FrameNames) - Depth);
  Result.OwnedObjects := Copy(OwnedObjects, Depth, Length(OwnedObjects) - Depth);
  SetLength(Frames, Depth);
  SetLength(FrameNames, Depth);
  SetLength(OwnedObjects, Depth);
end;

procedure TGingerContext.UnhideFrames(const Hidden: TGingerHiddenFrames);
var
  OldLen, I: Integer;
begin
  OldLen := Length(Frames);
  SetLength(Frames, OldLen + Length(Hidden.Frames));
  SetLength(FrameNames, OldLen + Length(Hidden.FrameNames));
  SetLength(OwnedObjects, OldLen + Length(Hidden.OwnedObjects));
  for I := 0 to High(Hidden.Frames) do
  begin
    Frames[OldLen + I] := Hidden.Frames[I];
    FrameNames[OldLen + I] := Hidden.FrameNames[I];
    OwnedObjects[OldLen + I] := Hidden.OwnedObjects[I];
  end;
end;

procedure TGingerContext.PushLoad(const Name: string);
var
  Chain: string;
  I: Integer;
begin
  // Checked before appending, the only mutation here, so a caught
  // cycle/depth error never leaves a stale entry behind (ADR-0016).
  if Length(LoadChain) >= MaxLoadDepth then
  begin
    Chain := '';
    for I := 0 to High(LoadChain) do
      Chain := Chain + LoadChain[I] + ' -> ';
    Chain := Chain + Name;
    raise EGingerEvalError.Create(
      'Ginger: include/extends/import chain too deep (possible cycle): ' + Chain);
  end;
  SetLength(LoadChain, Length(LoadChain) + 1);
  LoadChain[High(LoadChain)] := Name;
end;

procedure TGingerContext.PopLoad;
begin
  SetLength(LoadChain, Length(LoadChain) - 1);
end;

function TGingerContext.LoadDepth: Integer;
begin
  Result := Length(LoadChain);
end;

procedure TGingerContext.CopyLoadChainFrom(Src: TGingerContext);
begin
  LoadChain := Copy(Src.LoadChain, 0, Length(Src.LoadChain));
end;

function TGingerContext.DumpFrame(FrameIndex: Integer): TGingerValue;
var
  I: Integer;
begin
  Result := GingerEmptyDict;
  if (FrameIndex < 0) or (FrameIndex > High(Frames)) then Exit;
  for I := 0 to High(FrameNames[FrameIndex]) do
    Result := GingerDictSet(Result, FrameNames[FrameIndex][I], Frames[FrameIndex][I]);
end;

function GingerLookupEnvFilter(Ctx: TGingerContext; const Name: string;
  out Func: TGingerFilterFunc): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Ctx.EnvFilters) do
    if Ctx.EnvFilters[I].Name = Name then
    begin
      Func := Ctx.EnvFilters[I].Func;
      Exit(True);
    end;
  Result := False;
end;

function GingerLookupEnvEvalCtxFilter(Ctx: TGingerContext; const Name: string;
  out Func: TGingerEvalCtxFilterFunc): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Ctx.EnvEvalCtxFilters) do
    if Ctx.EnvEvalCtxFilters[I].Name = Name then
    begin
      Func := Ctx.EnvEvalCtxFilters[I].Func;
      Exit(True);
    end;
  Result := False;
end;

function GingerLookupEnvTest(Ctx: TGingerContext; const Name: string;
  out Func: TGingerTestFunc): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Ctx.EnvTests) do
    if Ctx.EnvTests[I].Name = Name then
    begin
      Func := Ctx.EnvTests[I].Func;
      Exit(True);
    end;
  Result := False;
end;

end.
