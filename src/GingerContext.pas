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

  // Same shape and purpose as TGingerEnvGlobalEntry above, but for
  // TGingerEnvironment.RegisterFilter/RegisterEvalCtxFilter/RegisterTest
  // (GingerLoader.pas) -- GingerFilters.pas already declares the three
  // function types these close over, and (unlike GingerLoader) has no
  // dependency on GingerContext, so this unit can safely depend on
  // GingerFilters without a cycle.
  TGingerEnvFilterEntry = record
    Name: string;
    Func: TGingerFilterFunc;
  end;
  TGingerEnvFilterArray = array of TGingerEnvFilterEntry;
  TGingerEnvEvalCtxFilterEntry = record
    Name: string;
    Func: TGingerEvalCtxFilterFunc;
  end;
  TGingerEnvEvalCtxFilterArray = array of TGingerEnvEvalCtxFilterEntry;
  TGingerEnvTestEntry = record
    Name: string;
    Func: TGingerTestFunc;
  end;
  TGingerEnvTestArray = array of TGingerEnvTestEntry;

  // ADR-0024: the escaping decision baked in wherever {{ }}/the "~"
  // concat operator syntactically sit, kept separate from Autoescape
  // (below) -- mirrors upstream's frame.eval_ctx (lexical, compile-time)
  // vs context.eval_ctx (runtime) split, needed because a macro/
  // caller()/block body's *own* output statements must escape according
  // to where that body was written, while the Safe-wrap decision for
  // its *return value*, and any filter it calls, must still use
  // whatever is live at the call site (ADR-0024 Consequences). laDefer
  // (the zero value, so an unset Ctx defaults to it) means no literal-
  // valued {% autoescape %} is lexically active here -- fall through to
  // Autoescape, matching every template before this ADR exactly.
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
    // A macro's callable (ADR-0009) must outlive the single RenderBody
    // call that defines it -- it stays reachable for as long as its
    // {% macro %} binding does, which is the lifetime of the frame that
    // binding lives in, not of any particular render call. Owning it here
    // and freeing it when that same frame pops ties the two lifetimes
    // together exactly, with no separate bookkeeping anywhere else.
    OwnedObjects: array of array of TObject;
    // Names of templates currently being loaded via {% include %}/
    // {% extends %}/{% import %}/{% from import %}, outermost first --
    // not a "visited" set, a stack, so the same template included twice
    // in a row (a loop body, say) is never mistaken for a cycle; only
    // genuinely unbounded nesting (a real cycle, or just a very deep
    // chain) trips MaxLoadDepth (ADR-0011).
    LoadChain: array of string;
  public
    // ADR-0039: which frame OwnObjectAtRoot actually owns into -- the
    // frame GingerRenderTemplate's outermost caller (RenderOf,
    // TGingerEnvironment.RenderTemplate, or a fresh {% import %}
    // ModuleCtx) pushed for THIS render, captured once per outermost
    // entry (RenderEntryDepth transitioning 0 -> 1) by
    // GingerRenderTemplate itself (GingerRender.pas). Frame 0 is only
    // that frame when Ctx had no frames of its own before the render
    // started -- a caller that does Ctx.SetVar(...) (which auto-pushes
    // a persistent frame 0) before calling RenderTemplate would
    // otherwise make every render's Binders pile up on that frame
    // forever instead of being freed when each render ends (caught by
    // advisor before this shipped: the test suite's own RenderOf always
    // starts from an empty Ctx, so index 0 happened to be right there
    // and this regression was invisible to it).
    RenderRootFrame: Integer;
    // ADR-0021: whether {{ output }} HTML-escapes a non-Safe gvString.
    // Defaults False (object fields are always zero-initialized on
    // Create). Lives on Ctx, not the environment, since RenderOf and
    // other direct GingerRenderTemplate callers bypass
    // TGingerEnvironment entirely.
    Autoescape: Boolean;
    // ADR-0027: a deliberate Ginger-only extension, no upstream
    // Jinja equivalent (real Jinja's |upper/|lower take no locale
    // argument at all). Defaults to '' (locale-independent default
    // Unicode casing). Recognized by |upper/|lower
    // (GingerFilters.pas/GingerUtf8.pas), case-insensitive with an
    // optional -REGION/_REGION subtag stripped: 'tr'/'az' (the
    // classic "Turkish I" exceptions: plain ASCII 'I' lowers to 'ı',
    // 'i' uppers to 'İ') and 'lt' (Lithuanian's dot-preservation
    // rules around i/j/į). ADR-0031 adds 'nl' -- unlike tr/az/lt, this
    // one is a DELIBERATE DIVERGENCE from Jinja2, not a parity fix,
    // and only affects |title/|capitalize (Dutch orthography has no
    // |upper/|lower exception). Any other value behaves like ''.
    Locale: string;
    // ADR-0031: a deliberate, opt-in divergence from upstream Jinja2's
    // |title (real Jinja's do_title plain-uppercases each word's first
    // character; this flag instead makes |title capitalize each word
    // the way |capitalize does -- true Unicode titlecase for the
    // handful of codepoints where that differs). Defaults False, so
    // every template matches upstream byte-for-byte until a template
    // author turns this on deliberately. See GingerUtf8.Utf8Title and
    // docs/adr/0031-opt-in-unicode-titlecase.md.
    TitlecaseWords: Boolean;
    // A dynamic array is a reference (FPC refcounts the underlying
    // storage), so assigning TGingerEnvironment's own array onto this
    // field -- here and into a fresh {% import %} ModuleCtx alongside
    // Locale/Autoescape/TitlecaseWords above -- shares it rather than
    // copying it; nothing here ever mutates it in place.
    // TGingerEnvironment.RegisterGlobal appends to the environment's own
    // array; GingerLookupGlobal (GingerGlobals.pas) checks it as an
    // extra fallback, after the hardcoded six, so a render driven
    // directly through GingerRenderTemplate (no TGingerEnvironment at
    // all) simply sees an empty array here and behaves exactly as before.
    EnvGlobals: TGingerEnvGlobalArray;
    // Same sharing/propagation story as EnvGlobals immediately above,
    // for TGingerEnvironment.RegisterFilter/RegisterEvalCtxFilter/
    // RegisterTest -- GingerEval.pas's TGingerFilter/TGingerTest
    // dispatch checks these first (so an Environment-registered filter
    // or test can shadow a process-wide one of the same name, same as
    // EnvGlobals can shadow one of the hardcoded six), falling back to
    // GingerFilters.pas's own process-wide GingerLookupFilter/
    // GingerLookupEvalCtxFilter/GingerLookupTest only when no match is
    // found here. GingerDispatchFilterByName (GingerFilters.pas, used
    // by |map('name')/|select(...)/|reject(...)'s by-name mode) has no
    // Ctx available and does NOT consult these -- an accepted, documented
    // gap, not an oversight (see the ADR for this feature).
    EnvFilters: TGingerEnvFilterArray;
    EnvEvalCtxFilters: TGingerEnvEvalCtxFilterArray;
    EnvTests: TGingerEnvTestArray;
    // ADR-0024: see TGingerLexicalAutoescape above. Read only by
    // EffectiveAutoescape below.
    LexicalAutoescape: TGingerLexicalAutoescape;
    // ADR-0024: the baseline a block body (its primary render or any
    // super() link) resets LexicalAutoescape to, regardless of where
    // its {% block %} tag or an ancestor's {% autoescape %} happens to
    // sit -- upstream compiles every block as its own top-level
    // function against the template's own root eval_ctx, never an
    // enclosing tag's. Kept in sync with OutermostBaseline by
    // GingerRenderTemplate on every entry (GingerRender.pas).
    BlockBaseline: Boolean;
    // ADR-0024: Autoescape as it stood at the outermost
    // GingerRenderTemplate entry for this Ctx -- captured once (see
    // RenderEntryDepth) and reused, unchanged, by every nested
    // {% include %}/{% import %} re-entry, so an included/imported
    // template's own baseline is never contaminated by whatever
    // {% autoescape %} region the include/import tag happens to be
    // dynamically inside at the moment it fires (the same independence
    // upstream gets from compiling each template against its own
    // environment.autoescape(name), unrelated to its caller).
    OutermostBaseline: Boolean;
    // ADR-0024: how many GingerRenderTemplate calls are currently
    // nested on this Ctx (include/import each add one; {% extends %}
    // does not, since it renders within the same call) -- 0 only
    // before the very first one, which is when OutermostBaseline gets
    // captured from Autoescape.
    RenderEntryDepth: Integer;
    // ADR-0024: LexicalAutoescape resolved to a concrete Boolean --
    // laTrue/laFalse used as-is, laDefer falls through to the live,
    // dynamic Autoescape. The one thing RenderBody's TGingerTplOutput
    // case and EvalBinary's "~" branch should ever read.
    function EffectiveAutoescape: Boolean;
    destructor Destroy; override;
    procedure PushFrame;
    procedure PopFrame;
    procedure SetVar(const Name: string; const Value: TGingerValue);
    function GetVar(const Name: string): TGingerValue;
    // A gvDict of FrameIndex's own names/values (not outer frames) --
    // used to harvest a rendered module's top-level bindings for
    // {% import %}/{% from import %} (ADR-0009). An out-of-range
    // FrameIndex yields an empty dict.
    function DumpFrame(FrameIndex: Integer): TGingerValue;
    // Obj is freed when the current (innermost) frame is popped -- see
    // OwnedObjects above.
    procedure OwnObject(Obj: TObject);
    // ADR-0039: Obj is freed when RenderRootFrame (the render's own
    // root frame, captured once per outermost GingerRenderTemplate
    // entry and popped only at the very end of that render) is popped
    // -- not whatever frame happens to be innermost right now. Used by
    // GingerGlobals.pas's range()/dict()/cycler()/joiner()/namespace()
    // binders: any of their built objects can be assigned onto a value
    // that outlives the frame it was created in (most directly, a
    // namespace attribute set inside a {% for %}/{% with %} body), so
    // OwnObject's innermost-frame lifetime would leave a dangling
    // pointer the moment that frame pops -- tying it to the whole
    // render instead safely over-approximates Python's real "lives
    // while referenced" lifetime (caught by advisor before ADR-0039
    // shipped: namespace() is the first of these to actually let a
    // held object escape its creating frame this way).
    procedure OwnObjectAtRoot(Obj: TObject);
    // Hands back FrameIndex's owned objects and clears that frame's own
    // list, so popping/destroying this context no longer frees them --
    // used by {% import %}/{% from import %} (ADR-0009) to move a macro
    // callable's lifetime from a throwaway module context to the real
    // one, before the throwaway context is torn down.
    function TakeOwnedObjects(FrameIndex: Integer): TGingerObjectArray;
    // How many frames are currently on the stack -- a caller() callable
    // (ADR-0010) records this at the call site, before the invoked
    // macro pushes its own frame, so it can later tell which frames on
    // top are the macro's own and not the call site's.
    function FrameDepth: Integer;
    // How deep LoadChain currently is -- used by tests to confirm a
    // raising include/extends/import/macro/caller() path leaves no
    // stale entry behind (ADR-0016).
    function LoadDepth: Integer;
    // Temporarily removes every frame above Depth (without freeing their
    // owned objects, unlike PopFrame) and hands them back so a caller()
    // callable can render its Body against the call site's scope even
    // while invoked from deeper inside the macro's own frames (ADR-0010).
    // UnhideFrames puts them back; always pair the two in a try/finally.
    function HideFramesAbove(Depth: Integer): TGingerHiddenFrames;
    procedure UnhideFrames(const Hidden: TGingerHiddenFrames);
    // Pushes Name onto LoadChain, raising if that makes the chain deeper
    // than MaxLoadDepth -- the error message prints the whole chain, so
    // a genuine cycle is obvious rather than looking like a crash
    // (ADR-0011). Always pair with PopLoad in a try/finally.
    procedure PushLoad(const Name: string);
    procedure PopLoad;
    // {% import %}/{% from import %} render into a brand-new, otherwise
    // unrelated TGingerContext (ADR-0009) -- without this, that fresh
    // context's own LoadChain would restart at zero and never see depth
    // building up across an import, letting an import cycle recurse
    // forever where an equivalent include/extends cycle would not
    // (ADR-0011).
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
  // A pragmatic cap, not a reproduction of any particular real-world
  // limit (Jinja/Python has none built in beyond the interpreter's own
  // recursion limit) -- just deep enough that no legitimate recursive
  // template (a tree view including itself per node, say) plausibly
  // hits it, while an actual cycle still fails fast with a clean error
  // instead of an unrecoverable FPC stack overflow (ADR-0011).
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
  // Checked *before* appending, and this is the only mutation in the
  // procedure: on a raise, LoadChain is left exactly as it was, so a
  // caught cycle/depth error never leaves a stale entry behind for a
  // reused Ctx to inherit (ADR-0016).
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
