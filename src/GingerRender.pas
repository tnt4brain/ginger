unit GingerRender;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerValue, GingerContext, GingerAst, GingerTemplateAst, GingerEval, GingerUtf8;

// Loads and parses a template by name (TGingerEnvironment.GetTemplate already
// has exactly this signature). Declared here, not in GingerLoader.pas, so
// GingerRender.pas does not need to depend on that unit at all -- it already
// depends the other way (GingerLoader needs GingerRenderTemplate for its own
// convenience RenderTemplate method), and a unit cannot depend on itself
// through a cycle (see ADR-0007).
type
  TGingerTemplateLookup = function(const Name: string): TGingerTplNodeArray of object;

// Renders a parsed template body against Ctx. Mirrors Jinja's default
// keep_trailing_newline=False: a single trailing newline on the whole
// rendered output is stripped (see ADR-0004).
//
// Lookup resolves {% include %}/{% extends %} by name (see ADR-0007); pass
// nil when the template is known not to use either (every existing caller
// before ADR-0007 does this). Using either tag with no Lookup raises.
//
// Deliberately pushes/pops no frame of its own -- {% include %}/
// {% import %} already push one before calling this recursively, and
// {% import %}'s ModuleCtx.DumpFrame(0)/TakeOwnedObjects(0) depend on a
// module's top-level bindings landing in *that* frame, not one more
// level in. TGingerEnvironment.RenderTemplate (GingerLoader.pas) is the
// render-scoped entry point real callers should use; calling this
// function directly on a Ctx shared across multiple renders, bypassing
// that wrapper, reproduces the same unbounded-growth/use-after-free
// risk ADR-0016's amendment fixed there.
function GingerRenderTemplate(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup = nil): string;

implementation

type
  TGingerTplNodeArrayArray = array of TGingerTplNodeArray;

  // Bodies holds every level's override for this name, nearest-first --
  // not just the nearest winner -- so super() (ADR-0008) can walk from a
  // block's override to whatever it is overriding.
  TGingerBlockOverride = record
    Name: string;
    Bodies: TGingerTplNodeArrayArray;
  end;
  TGingerBlockOverrideArray = array of TGingerBlockOverride;

function OverrideIndex(const Overrides: TGingerBlockOverrideArray; const Name: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(Overrides) do
    if Overrides[I].Name = Name then Exit(I);
  Result := -1;
end;

function FindBlockOverride(const Overrides: TGingerBlockOverrideArray;
  const Name: string; out Bodies: TGingerTplNodeArrayArray): Boolean;
var
  Idx: Integer;
begin
  Idx := OverrideIndex(Overrides, Name);
  if Idx < 0 then Exit(False);
  Bodies := Overrides[Idx].Bodies;
  Result := True;
end;

function RenderBody(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup; const Overrides: TGingerBlockOverrideArray): string; forward;

// Shared by a "{% for %}"'s per-item body iteration and its ADR-0032
// inline-"if" filter pass -- both bind the same loop target(s) to the same
// kind of value the same way (single name, or tuple-unpacking into several).
procedure BindForLoopTargets(Ctx: TGingerContext; const VarNames: array of string;
  const Item: TGingerValue);
var
  K: Integer;
begin
  if Length(VarNames) = 1 then
    Ctx.SetVar(VarNames[0], Item)
  else
  begin
    if (Item.Kind <> gvList) or (Length(Item.ListVal) <> Length(VarNames)) then
      raise EGingerEvalError.Create('Ginger: cannot unpack this loop item into ' +
        IntToStr(Length(VarNames)) + ' names');
    for K := 0 to High(VarNames) do
      Ctx.SetVar(VarNames[K], Item.ListVal[K]);
  end;
end;

// ADR-0021/0020: wraps a text producer's (macro/caller()/super()/
// block-form {% set %}) rendered body as a value -- Safe when Ctx has
// autoescape on, since this is template-authored markup, not a raw
// user value that still needs escaping once it reaches {{ output }}.
function GingerTextResult(const S: string; Ctx: TGingerContext): TGingerValue;
begin
  if Ctx.Autoescape then
    Result := GingerSafeStr(S)
  else
    Result := GingerStr(S);
end;

// Registers the resolved (final, non-extends) template's own block
// bodies -- including ones nested inside another block, inside
// if/for/with/set -- as the LAST link of each name's override chain,
// without consuming them (unlike CollectBlocks, this template is
// actually about to be rendered for real, live Body intact). Without
// this, a name overridden only through an ancestor whose own copy of
// that name is nested inside something else never gets this
// template's real content into its chain at all: super() walked far
// enough would otherwise reach an empty link instead of the base
// template's actual default (ADR-0014 bugfix). First-occurrence-per-
// name wins within this one walk (same convention as CollectBlocks),
// tracked via Registered so a name appearing in two branches of the
// template's own if/else is not registered twice.
procedure RegisterOwnBlocks(const Nodes: TGingerTplNodeArray;
  var Overrides: TGingerBlockOverrideArray; var Registered: TGingerStringArray);
var
  I, J, Idx: Integer;
  Blk: TGingerTplBlock;
  Already: Boolean;
begin
  for I := 0 to High(Nodes) do
  begin
    if Nodes[I] is TGingerTplBlock then
    begin
      Blk := TGingerTplBlock(Nodes[I]);
      Already := False;
      for J := 0 to High(Registered) do
        if Registered[J] = Blk.BlockName then
        begin
          Already := True;
          Break;
        end;
      if not Already then
      begin
        SetLength(Registered, Length(Registered) + 1);
        Registered[High(Registered)] := Blk.BlockName;
        Idx := OverrideIndex(Overrides, Blk.BlockName);
        if Idx < 0 then
        begin
          SetLength(Overrides, Length(Overrides) + 1);
          Idx := High(Overrides);
          Overrides[Idx].Name := Blk.BlockName;
        end;
        SetLength(Overrides[Idx].Bodies, Length(Overrides[Idx].Bodies) + 1);
        Overrides[Idx].Bodies[High(Overrides[Idx].Bodies)] := Blk.Body;
      end;
      RegisterOwnBlocks(Blk.Body, Overrides, Registered); // block-inside-block
    end
    else if Nodes[I] is TGingerTplIf then
    begin
      for J := 0 to High(TGingerTplIf(Nodes[I]).Branches) do
        RegisterOwnBlocks(TGingerTplIf(Nodes[I]).Branches[J].Body, Overrides, Registered);
    end
    else if Nodes[I] is TGingerTplFor then
    begin
      RegisterOwnBlocks(TGingerTplFor(Nodes[I]).Body, Overrides, Registered);
      RegisterOwnBlocks(TGingerTplFor(Nodes[I]).ElseBody, Overrides, Registered);
    end
    else if Nodes[I] is TGingerTplWith then
      RegisterOwnBlocks(TGingerTplWith(Nodes[I]).Body, Overrides, Registered)
    else if Nodes[I] is TGingerTplAutoescape then
      RegisterOwnBlocks(TGingerTplAutoescape(Nodes[I]).Body, Overrides, Registered)
    else if Nodes[I] is TGingerTplSet then
      RegisterOwnBlocks(TGingerTplSet(Nodes[I]).Body, Overrides, Registered);
  end;
end;

// Renders one link of a block's override chain (Chain[Index]), making
// "super" available inside it as a callable that renders Chain[Index+1]
// -- an ordinary frame-scoped template variable for the duration of this
// one render, exactly like a {% with %} binding. Calling super() past
// the chain's last link raises, matching Jinja's "no parent block".
type
  TGingerSuperChain = class
  private
    Chain: TGingerTplNodeArrayArray;
    Index: Integer;
    Ctx: TGingerContext;
    Lookup: TGingerTemplateLookup;
    Overrides: TGingerBlockOverrideArray;
    function RenderSuperHook(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
  public
    function RenderCurrent: string;
  end;

function TGingerSuperChain.RenderSuperHook(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Next: TGingerSuperChain;
begin
  if (Length(Positional) > 0) or (Length(KwNames) > 0) then
    raise EGingerEvalError.Create('Ginger: super() does not take arguments');
  if Index + 1 > High(Chain) then
    raise EGingerEvalError.Create('Ginger: super() called with no parent block to call');
  Next := TGingerSuperChain.Create;
  try
    Next.Chain := Chain;
    Next.Index := Index + 1;
    Next.Ctx := Ctx;
    Next.Lookup := Lookup;
    Next.Overrides := Overrides;
    Result := GingerTextResult(Next.RenderCurrent, Ctx);
  finally
    Next.Free;
  end;
end;

function TGingerSuperChain.RenderCurrent: string;
var
  SavedLexical: TGingerLexicalAutoescape;
begin
  Ctx.PushFrame;
  SavedLexical := Ctx.LexicalAutoescape;
  try
    Ctx.SetVar('super', GingerCallable(@RenderSuperHook));
    // ADR-0024: every block body -- its primary render and every
    // super() link alike -- resets to the render-entry baseline,
    // never whatever {% autoescape %} region its {% block %} tag (in
    // the base template) or its override (in a {% extends %} child)
    // happens to sit inside dynamically. Upstream compiles every
    // block as its own top-level function against the template's own
    // root eval_ctx (compiler.py:911-933), unaffected by any tag
    // wrapping the {% block %} tag itself.
    if Ctx.BlockBaseline then
      Ctx.LexicalAutoescape := laTrue
    else
      Ctx.LexicalAutoescape := laFalse;
    Result := RenderBody(Chain[Index], Ctx, Lookup, Overrides);
  finally
    Ctx.LexicalAutoescape := SavedLexical;
    Ctx.PopFrame;
  end;
end;

// A {% macro %}'s callable (ADR-0009): binding the arguments of one call,
// Python-style (positional fill left to right, then keyword args fill by
// name, then defaults -- evaluated at call time, in parameter order, inside
// the macro's own new frame, so a later default can read an earlier
// parameter -- for whatever is still unbound; too many positional args, an
// unknown keyword, or a still-unbound parameter with no default all raise),
// then rendering Body against whatever Ctx was active at the *call* site --
// dynamic, not lexical, scoping (documented deviation, ADR-0009).
type
  TGingerMacroCallable = class
  private
    Name: string; // for PushLoad's chain message only (ADR-0014)
    ParamNames: array of string;
    ParamDefaults: TGingerNodeArray;
    Body: TGingerTplNodeArray;
    Ctx: TGingerContext;
    Lookup: TGingerTemplateLookup;
    Overrides: TGingerBlockOverrideArray;
    // Computed once, at macro-definition time, from the macro's own body
    // (see GingerTemplateAst.pas's TplNodesReferenceName) -- whether this
    // specific macro accepts an excess-positional/-keyword catch-all or a
    // {% call %}-supplied caller (ADR-0010).
    UsesVarargs, UsesKwargs, UsesCaller: Boolean;
    // Dynamic scoping (ADR-0009) means a macro called from inside a
    // {% for %} body would otherwise see that loop's ambient "loop"
    // binding leak through, same risk as caller/varargs/kwargs (ADR-
    // 0014) -- except there is no way to pass a macro its own real
    // "loop", so whenever the macro's body references it at all, it is
    // always rebound to Undefined in the macro's own frame (ADR-0019).
    UsesLoop: Boolean;
    // ADR-0024: Ctx.LexicalAutoescape as it stood at the {% macro %}
    // tag itself, captured once at definition time -- swapped in only
    // for the duration of rendering Body (and evaluating ParamDefaults),
    // so the macro's own {{ }}/"~" sites escape according to where the
    // macro was *written*, matching upstream's macro_body sharing
    // frame.eval_ctx with its enclosing frame (compiler.py:614). The
    // *dynamic* Ctx.Autoescape is deliberately left untouched by Call --
    // GingerTextResult's Safe-wrap below, and any filter Body calls,
    // must still see the call site's live value (compiler.py's
    // Macro.__call__ docstring: "whether a macro is safe ... depends ...
    // when it was used").
    LexicalMode: TGingerLexicalAutoescape;
    function Call(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
  end;

function TGingerMacroCallable.Call(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Bound: array of Boolean;
  I, J: Integer;
  Found, HaveCaller: Boolean;
  ExtraPositional, ExtraKwValues: TGingerValueArray;
  ExtraKwNames: array of string;
  ExtraDict, CallerVal: TGingerValue;
  SavedLexical: TGingerLexicalAutoescape;
begin
  if (Length(Positional) > Length(ParamNames)) and not UsesVarargs then
    raise EGingerEvalError.Create('Ginger: too many positional arguments for this macro');
  SetLength(Bound, Length(ParamNames));
  // Counted against the same budget as include/extends/import (ADR-0011)
  // -- unbounded macro recursion is just as unrecoverable an FPC stack
  // overflow as an include cycle, and nothing bounded it before
  // (ADR-0014 bugfix).
  Ctx.PushLoad('macro ' + Name);
  try
    // ADR-0024: only the lexical field is swapped -- Ctx.Autoescape
    // stays the call site's live value throughout (see LexicalMode's
    // comment above).
    SavedLexical := Ctx.LexicalAutoescape;
    Ctx.LexicalAutoescape := LexicalMode;
  try
    Ctx.PushFrame;
    try
      for I := 0 to High(Positional) do
      begin
        if I <= High(ParamNames) then
        begin
          Ctx.SetVar(ParamNames[I], Positional[I]);
          Bound[I] := True;
        end
        else
        begin
          SetLength(ExtraPositional, Length(ExtraPositional) + 1);
          ExtraPositional[High(ExtraPositional)] := Positional[I];
        end;
      end;
      if UsesVarargs then
      Ctx.SetVar('varargs', GingerList(ExtraPositional));

    HaveCaller := False;
    CallerVal := GingerUndefined;
    for I := 0 to High(KwNames) do
    begin
      if KwNames[I] = 'caller' then
      begin
        CallerVal := KwValues[I];
        HaveCaller := True;
        Continue;
      end;
      Found := False;
      for J := 0 to High(ParamNames) do
        if ParamNames[J] = KwNames[I] then
        begin
          if Bound[J] then
            raise EGingerEvalError.Create('Ginger: got multiple values for argument "' + KwNames[I] + '"');
          Ctx.SetVar(ParamNames[J], KwValues[I]);
          Bound[J] := True;
          Found := True;
          Break;
        end;
      if not Found then
      begin
        if UsesKwargs then
        begin
          SetLength(ExtraKwNames, Length(ExtraKwNames) + 1);
          SetLength(ExtraKwValues, Length(ExtraKwValues) + 1);
          ExtraKwNames[High(ExtraKwNames)] := KwNames[I];
          ExtraKwValues[High(ExtraKwValues)] := KwValues[I];
        end
        else
          raise EGingerEvalError.Create('Ginger: unexpected keyword argument "' + KwNames[I] + '"');
      end;
    end;
    if UsesKwargs then
    begin
      ExtraDict := GingerEmptyDict;
      for I := 0 to High(ExtraKwNames) do
        ExtraDict := GingerDictSet(ExtraDict, ExtraKwNames[I], ExtraKwValues[I]);
      Ctx.SetVar('kwargs', ExtraDict);
    end;
    // A "caller" keyword is never "unexpected" -- a {% call %} always
    // supplies one, whether or not this macro reads it (ADR-0010).
    // Bound unconditionally whenever UsesCaller, even to Undefined when
    // this particular call passed none (dynamic scoping means a macro
    // called plainly, with no {% call %} wrapper, from *inside* another
    // macro's caller() body would otherwise see that outer caller
    // leaking through, same reason varargs/kwargs are always bound
    // too -- ADR-0014 bugfix).
    if UsesCaller then
      Ctx.SetVar('caller', CallerVal);
    if UsesLoop then
      Ctx.SetVar('loop', GingerUndefined);

    for I := 0 to High(ParamNames) do
      if not Bound[I] then
      begin
        if not Assigned(ParamDefaults[I]) then
          raise EGingerEvalError.Create('Ginger: missing required argument "' + ParamNames[I] + '"');
        Ctx.SetVar(ParamNames[I], GingerEvalExpr(ParamDefaults[I], Ctx));
      end;
    Result := GingerTextResult(RenderBody(Body, Ctx, Lookup, Overrides), Ctx);
  finally
    Ctx.PopFrame;
  end;
  finally
    Ctx.LexicalAutoescape := SavedLexical;
  end;
  finally
    Ctx.PopLoad;
  end;
end;

// loop.cycle(...)/loop.changed(...) (ADR-0019/0020). cycle() picks
// "args[index0 % len(args)]" -- keyed off the loop's current position,
// not a count of how many times cycle() itself has been called (so two
// cycle() calls in the same iteration give the same value, and a
// cycle() guarded by {% if %} still tracks the row it's on), matching
// real Jinja's own LoopContext.cycle exactly; it now returns the
// original value unchanged (ADR-0020), not a rendered string. Index0 is
// set fresh each iteration (see the "for" case below). changed() is the
// one piece of loop.* state that genuinely must survive from one call
// to the next -- compared via GingerValuesEqual (GingerValue.pas), the
// same function that already backs "=="/"!=" and "in"'s list-membership
// check -- which is why this whole object, not just Index0, is owned
// by the loop's outer frame rather than recreated per-iteration.
type
  TGingerLoopCallable = class
  private
    Index0: Integer;
    HaveLastChanged: Boolean;
    LastChanged: TGingerValueArray;
    function Cycle(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
    function Changed(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
  end;

function TGingerLoopCallable.Cycle(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  if Length(Positional) = 0 then
    raise EGingerEvalError.Create('Ginger: loop.cycle() needs at least one argument');
  Result := Positional[Index0 mod Length(Positional)];
end;

function TGingerLoopCallable.Changed(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  I: Integer;
  SameAsLast: Boolean;
begin
  SameAsLast := HaveLastChanged and (Length(Positional) = Length(LastChanged));
  if SameAsLast then
    for I := 0 to High(Positional) do
      if not GingerValuesEqual(Positional[I], LastChanged[I]) then
      begin
        SameAsLast := False;
        Break;
      end;
  if not SameAsLast then
  begin
    LastChanged := Copy(Positional, 0, Length(Positional));
    HaveLastChanged := True;
  end;
  Result := GingerBool(not SameAsLast);
end;

// {% call(params) macro_call_expr %} Body {% endcall %} (ADR-0010): Body
// becomes the "caller" argument passed to whatever macro_call_expr
// invokes. Ctx/Lookup/Overrides captured here are the *call site's* --
// CallSiteDepth (Ctx.FrameDepth at construction, before the invoked
// macro pushes its own frame) lets Call hide every frame the macro
// pushed on top for the duration of rendering Body, so a macro
// parameter never shadows a same-named call-site variable inside the
// passed-in block (dynamic scoping, ADR-0009, otherwise leaks the
// macro's own frame into content that was never the macro's to begin
// with).
type
  TGingerCallerCallable = class
  private
    ParamNames: array of string;
    ParamDefaults: TGingerNodeArray; // parallel to ParamNames; nil entry = required (ADR-0013)
    Body: TGingerTplNodeArray;
    Ctx: TGingerContext;
    Lookup: TGingerTemplateLookup;
    Overrides: TGingerBlockOverrideArray;
    CallSiteDepth: Integer;
    // ADR-0024: Ctx.LexicalAutoescape as it stood at the {% call %} tag
    // itself (not wherever caller() is later invoked from inside the
    // macro) -- upstream's visit_CallBlock routes the caller body
    // through the same macro_body/frame.inner() mechanism as a real
    // macro (compiler.py:1345-1348), so it gets the identical lexical
    // treatment.
    LexicalMode: TGingerLexicalAutoescape;
    function Call(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
  end;

function TGingerCallerCallable.Call(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Hidden: TGingerHiddenFrames;
  Bound: array of Boolean;
  I, J: Integer;
  Found: Boolean;
  SavedLexical: TGingerLexicalAutoescape;
begin
  if Length(Positional) > Length(ParamNames) then
    raise EGingerEvalError.Create('Ginger: too many positional arguments for this caller()');
  SetLength(Bound, Length(ParamNames));
  // Counted against the same budget as macro calls and include/extends/
  // import (ADR-0011/0014): a macro calling caller() which itself calls
  // the same macro again, say, is just as real a recursion risk.
  Ctx.PushLoad('caller()');
  try
  // ADR-0024: same lexical-only swap as TGingerMacroCallable.Call --
  // Ctx.Autoescape stays live/dynamic throughout.
  SavedLexical := Ctx.LexicalAutoescape;
  Ctx.LexicalAutoescape := LexicalMode;
  try
  Hidden := Ctx.HideFramesAbove(CallSiteDepth);
  try
    Ctx.PushFrame;
    try
      for I := 0 to High(Positional) do
      begin
        Ctx.SetVar(ParamNames[I], Positional[I]);
        Bound[I] := True;
      end;
      // caller(x=1) -- keyword args bound by name, same as a macro call
      // (ADR-0013 said there was "no syntax" for this; there is, and
      // silently dropping KwNames/KwValues here was a bug -- ADR-0014).
      for I := 0 to High(KwNames) do
      begin
        Found := False;
        for J := 0 to High(ParamNames) do
          if ParamNames[J] = KwNames[I] then
          begin
            if Bound[J] then
              raise EGingerEvalError.Create('Ginger: got multiple values for argument "' + KwNames[I] + '" to caller()');
            Ctx.SetVar(ParamNames[J], KwValues[I]);
            Bound[J] := True;
            Found := True;
            Break;
          end;
        if not Found then
          raise EGingerEvalError.Create('Ginger: unexpected keyword argument "' + KwNames[I] + '" to caller()');
      end;
      for I := 0 to High(ParamNames) do
        if not Bound[I] then
        begin
          if not Assigned(ParamDefaults[I]) then
            raise EGingerEvalError.Create('Ginger: missing required argument "' + ParamNames[I] + '" to caller()');
          Ctx.SetVar(ParamNames[I], GingerEvalExpr(ParamDefaults[I], Ctx));
        end;
      Result := GingerTextResult(RenderBody(Body, Ctx, Lookup, Overrides), Ctx);
    finally
      Ctx.PopFrame;
    end;
  finally
    Ctx.UnhideFrames(Hidden);
  end;
  finally
    Ctx.LexicalAutoescape := SavedLexical;
  end;
  finally
    Ctx.PopLoad;
  end;
end;

// {% import %}/{% from import %} (ADR-0009): renders ModuleName in total
// isolation -- a brand-new TGingerContext, never the caller's -- and
// returns a gvDict of whatever ended up bound at its top level (normally
// just macros). The rendered text itself is discarded; only the bindings
// matter. PushFrame first so DumpFrame(0) is well-defined even for a
// module with no top-level statements at all.
//
// Any macro the module defines is owned by *that* throwaway context's
// frame (see TGingerContext.OwnObject) -- freeing it the moment this
// function returns would leave the dict's callable dangling the first
// time anyone actually calls it. TakeOwnedObjects/OwnObject move those
// objects' lifetime onto OwnerCtx (the importing template's own context)
// before the throwaway one is torn down. A macro also *runs* against
// whatever Ctx it was bound to at definition time (dynamic scoping, ADR-
// 0009's point 3) -- for an in-template macro that is already the live
// render Ctx, but here it would otherwise be the ModuleCtx about to be
// destroyed, so it is rebound to OwnerCtx too: an imported macro, once
// called, sees the *importer's* scope, not a dangling reference to the
// module's own throwaway one.
function ImportModuleNamespace(const ModuleName: string; Lookup: TGingerTemplateLookup;
  OwnerCtx: TGingerContext): TGingerValue;
var
  ModuleCtx: TGingerContext;
  Taken: TGingerObjectArray;
  I: Integer;
begin
  if not Assigned(Lookup) then
    raise EGingerEvalError.Create(
      'Ginger: {% import %}/{% from import %} needs an environment -- render via TGingerEnvironment.RenderTemplate');
  OwnerCtx.PushLoad(ModuleName);
  try
    ModuleCtx := TGingerContext.Create;
    try
      ModuleCtx.CopyLoadChainFrom(OwnerCtx);
      // ADR-0024: OwnerCtx.OutermostBaseline, not its live Autoescape --
      // a fresh ModuleCtx's own GingerRenderTemplate call (about to
      // happen below) is itself an "outermost" entry for ModuleCtx
      // (RenderEntryDepth starts at 0), so whatever this is set to
      // becomes the imported module's own baseline, same independence
      // {% include %} gets from OutermostBaseline directly.
      ModuleCtx.Autoescape := OwnerCtx.OutermostBaseline;
      // ADR-0027: Locale has no "baseline" concept of its own (nothing
      // sets it mid-render the way {% autoescape %} sets Autoescape),
      // so it just copies straight from the live OwnerCtx -- same
      // shape as CopyLoadChainFrom above, not OutermostBaseline's.
      ModuleCtx.Locale := OwnerCtx.Locale;
      // ADR-0031: same shape as Locale above -- no baseline concept,
      // just copies the live value.
      ModuleCtx.TitlecaseWords := OwnerCtx.TitlecaseWords;
      ModuleCtx.PushFrame;
      GingerRenderTemplate(Lookup(ModuleName), ModuleCtx, Lookup);
      Result := ModuleCtx.DumpFrame(0);
      Taken := ModuleCtx.TakeOwnedObjects(0);
      for I := 0 to High(Taken) do
      begin
        OwnerCtx.OwnObject(Taken[I]);
        if Taken[I] is TGingerMacroCallable then
          TGingerMacroCallable(Taken[I]).Ctx := OwnerCtx;
      end;
    finally
      ModuleCtx.Free;
    end;
  finally
    OwnerCtx.PopLoad;
  end;
end;

// Walks from Nodes upward through however many {% extends %} links are
// chained, merging block overrides as it goes (a name already present --
// from a closer descendant -- wins over one found further up), and returns
// the Nodes of whichever template is *not* itself a single extends node --
// the one that actually gets rendered. Each level's own Preamble is
// *collected* into Preambles (nearest-last; see below) but deliberately
// not rendered here -- GingerRenderTemplate renders the whole collected
// list once, after RegisterOwnBlocks has finished, and before the
// resolved template's own body (ADR-0018 amendment). Rendering a
// preamble this early would run it against an incomplete Overrides: a
// block-form {% set %} that itself has a {% block %} nested in its own
// body still has that block *node* sitting in the set's Body after
// CollectBlocks runs (CollectBlocks moves the block's own content out
// and nils the block node's Body, but leaves the block node itself in
// place) -- so rendering that set node as a preamble walks straight into
// RenderBody's normal TGingerTplBlock/super() handling, against
// whatever Overrides looks like *at that point in the recursion*, which
// is missing every ancestor further up the chain and the base
// template's own fallback link (RegisterOwnBlocks hasn't run yet). A
// super() call reaching the end of that still-incomplete chain would
// raise "no parent block" for an otherwise-valid template.
function ResolveExtendsChain(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup; var Overrides: TGingerBlockOverrideArray;
  var Preambles: TGingerTplNodeArray): TGingerTplNodeArray;
var
  Ext: TGingerTplExtends;
  ParentName: TGingerValue;
  I, Idx: Integer;
begin
  if (Length(Nodes) <> 1) or not (Nodes[0] is TGingerTplExtends) then
    Exit(Nodes);

  Ext := TGingerTplExtends(Nodes[0]);
  for I := 0 to High(Ext.BlockNames) do
  begin
    Idx := OverrideIndex(Overrides, Ext.BlockNames[I]);
    if Idx < 0 then
    begin
      SetLength(Overrides, Length(Overrides) + 1);
      Idx := High(Overrides);
      Overrides[Idx].Name := Ext.BlockNames[I];
    end;
    SetLength(Overrides[Idx].Bodies, Length(Overrides[Idx].Bodies) + 1);
    Overrides[Idx].Bodies[High(Overrides[Idx].Bodies)] := Ext.BlockBodies[I];
  end;

  if not Assigned(Lookup) then
    raise EGingerEvalError.Create(
      'Ginger: {% extends %} needs an environment -- render via TGingerEnvironment.RenderTemplate');

  ParentName := GingerEvalExpr(Ext.ParentExpr, Ctx);
  if ParentName.Kind <> gvString then
    raise EGingerEvalError.Create('Ginger: {% extends %} name must be a string');

  Ctx.PushLoad(ParentName.StrVal);
  try
    Result := ResolveExtendsChain(Lookup(ParentName.StrVal), Ctx, Lookup, Overrides, Preambles);
  finally
    Ctx.PopLoad;
  end;

  // Appended *after* the recursive call: every ancestor further up the
  // chain (reached above) is already in Preambles by now, so this
  // level's own nodes land last -- nearest-wins once the whole list
  // finally renders in GingerRenderTemplate, mirroring how a block
  // override already picks the nearest definition. Child-first
  // (appending before recursing) was tried first and is wrong: every
  // preamble writes into the same Ctx frame when it eventually renders,
  // so child-first order would leave the *farthest* ancestor's
  // same-named binding standing, not the nearest template's.
  for I := 0 to High(Ext.Preamble) do
  begin
    SetLength(Preambles, Length(Preambles) + 1);
    Preambles[High(Preambles)] := Ext.Preamble[I];
  end;
end;

function RenderBody(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup; const Overrides: TGingerBlockOverrideArray): string;
var
  I, J: Integer;
  Node: TGingerTplNode;
  Items: TGingerValueArray;
  Chars: TGingerCharArray;
  IterVal, NameVal, ModuleDict, ImportedVal, OutVal: TGingerValue;
  OverrideBodies, FullChain: TGingerTplNodeArrayArray;
  SuperChain: TGingerSuperChain;
  Macro: TGingerMacroCallable;
  LoopState: TGingerLoopCallable;
  LoopDict: TGingerValue;
  Filtered: TGingerValueArray;
  BindName: string;
  Found: Boolean;
  CallBlk: TGingerTplCallBlock;
  CallNode: TGingerCall;
  CalleeVal: TGingerValue;
  CallerObj: TGingerCallerCallable;
  Positional, KwValues: TGingerValueArray;
  KwNames: TGingerStringArray;
  SavedAutoescape: Boolean;
  SavedLexical: TGingerLexicalAutoescape;
  AutoescapeExpr: TGingerNode;
  AutoescapeBool: Boolean;
begin
  Result := '';
  for I := 0 to High(Nodes) do
  begin
    Node := Nodes[I];
    if Node is TGingerTplText then
      Result := Result + TGingerTplText(Node).Text
    else if Node is TGingerTplOutput then
    begin
      OutVal := GingerEvalExpr(TGingerTplOutput(Node).Expr, Ctx);
      // ADR-0021: the one place autoescape actually escapes -- not
      // {% call %}/{% include %}/block concatenation, which append text
      // that's already fully rendered. ADR-0024: EffectiveAutoescape,
      // not the live/dynamic Autoescape -- a macro/caller()/block body's
      // own {{ }} statements escape according to where that body was
      // written, not wherever it happens to be called from.
      if Ctx.EffectiveAutoescape and not ((OutVal.Kind = gvString) and OutVal.Safe) then
        Result := Result + GingerEscapeHtml(GingerToDisplayString(OutVal)).StrVal
      else
        Result := Result + GingerToDisplayString(OutVal);
    end
    else if Node is TGingerTplIf then
    begin
      for J := 0 to High(TGingerTplIf(Node).Branches) do
      begin
        if (TGingerTplIf(Node).Branches[J].Cond = nil) or
           GingerIsTruthy(GingerEvalExpr(TGingerTplIf(Node).Branches[J].Cond, Ctx)) then
        begin
          Result := Result + RenderBody(TGingerTplIf(Node).Branches[J].Body, Ctx, Lookup, Overrides);
          Break;
        end;
      end;
    end
    else if Node is TGingerTplFor then
    begin
      IterVal := GingerEvalExpr(TGingerTplFor(Node).Iterable, Ctx);
      case IterVal.Kind of
        gvList: Items := IterVal.ListVal;
        gvString:
          begin
            Chars := Utf8SplitChars(IterVal.StrVal);
            SetLength(Items, Length(Chars));
            for J := 0 to High(Items) do
              Items[J] := GingerStr(Chars[J]);
          end;
        gvDict:
          begin
            SetLength(Items, Length(IterVal.DictKeys));
            for J := 0 to High(Items) do
              Items[J] := GingerStr(IterVal.DictKeys[J]);
          end;
      else
        Items := nil;
      end;

      // ADR-0032: filter eagerly, before anything loop.*-related is built,
      // so index/first/last/length/revindex/cycle all reflect the filtered
      // sequence, not the original one (matches upstream: the generated
      // Python wraps a filtering generator around the iterable *before*
      // LoopContext ever sees it). Evaluated in its own scratch frame with
      // only the loop target(s) bound -- "loop" is deliberately not set
      // here, same as upstream's separate test_frame (see TGingerTplFor.Test's
      // doc comment for the one place this still differs from upstream).
      if (Length(Items) > 0) and Assigned(TGingerTplFor(Node).Test) then
      begin
        Filtered := [];
        Ctx.PushFrame;
        try
          for J := 0 to High(Items) do
          begin
            BindForLoopTargets(Ctx, TGingerTplFor(Node).VarNames, Items[J]);
            if GingerIsTruthy(GingerEvalExpr(TGingerTplFor(Node).Test, Ctx)) then
            begin
              SetLength(Filtered, Length(Filtered) + 1);
              Filtered[High(Filtered)] := Items[J];
            end;
          end;
        finally
          Ctx.PopFrame;
        end;
        Items := Filtered;
      end;

      if Length(Items) = 0 then
        Result := Result + RenderBody(TGingerTplFor(Node).ElseBody, Ctx, Lookup, Overrides)
      else
      begin
        // Outer, per-loop frame: owns LoopState so loop.cycle()'s bound
        // index survives across iterations (freed with this frame, not
        // recreated each pass). Each iteration then gets its own nested
        // frame -- ADR-0019 -- so a {% set %} inside the body does not
        // leak into the next iteration (test_intended_scoping_with_set).
        Ctx.PushFrame;
        try
          LoopState := TGingerLoopCallable.Create;
          Ctx.OwnObject(LoopState);
          for J := 0 to High(Items) do
          begin
            Ctx.PushFrame;
            try
              LoopState.Index0 := J;
              BindForLoopTargets(Ctx, TGingerTplFor(Node).VarNames, Items[J]);

              LoopDict := GingerEmptyDict;
              LoopDict := GingerDictSet(LoopDict, 'index', GingerInt(J + 1));
              LoopDict := GingerDictSet(LoopDict, 'index0', GingerInt(J));
              LoopDict := GingerDictSet(LoopDict, 'revindex', GingerInt(Length(Items) - J));
              LoopDict := GingerDictSet(LoopDict, 'revindex0', GingerInt(Length(Items) - J - 1));
              LoopDict := GingerDictSet(LoopDict, 'first', GingerBool(J = 0));
              LoopDict := GingerDictSet(LoopDict, 'last', GingerBool(J = High(Items)));
              LoopDict := GingerDictSet(LoopDict, 'length', GingerInt(Length(Items)));
              if J > 0 then
                LoopDict := GingerDictSet(LoopDict, 'previtem', Items[J - 1])
              else
                LoopDict := GingerDictSet(LoopDict, 'previtem', GingerUndefined);
              if J < High(Items) then
                LoopDict := GingerDictSet(LoopDict, 'nextitem', Items[J + 1])
              else
                LoopDict := GingerDictSet(LoopDict, 'nextitem', GingerUndefined);
              LoopDict := GingerDictSet(LoopDict, 'cycle', GingerCallable(@LoopState.Cycle));
              LoopDict := GingerDictSet(LoopDict, 'changed', GingerCallable(@LoopState.Changed));
              Ctx.SetVar('loop', LoopDict);

              Result := Result + RenderBody(TGingerTplFor(Node).Body, Ctx, Lookup, Overrides);
            finally
              Ctx.PopFrame;
            end;
          end;
        finally
          Ctx.PopFrame;
        end;
      end;
    end
    else if Node is TGingerTplSet then
    begin
      if Assigned(TGingerTplSet(Node).Expr) then
        Ctx.SetVar(TGingerTplSet(Node).VarName,
          GingerEvalExpr(TGingerTplSet(Node).Expr, Ctx))
      else
        Ctx.SetVar(TGingerTplSet(Node).VarName,
          GingerTextResult(RenderBody(TGingerTplSet(Node).Body, Ctx, Lookup, Overrides), Ctx));
    end
    else if Node is TGingerTplWith then
    begin
      Ctx.PushFrame;
      try
        for J := 0 to High(TGingerTplWith(Node).Names) do
          Ctx.SetVar(TGingerTplWith(Node).Names[J],
            GingerEvalExpr(TGingerTplWith(Node).Exprs[J], Ctx));
        Result := Result + RenderBody(TGingerTplWith(Node).Body, Ctx, Lookup, Overrides);
      finally
        Ctx.PopFrame;
      end;
    end
    else if Node is TGingerTplAutoescape then
    begin
      // ADR-0023: scoped like {% with %} (matches upstream's
      // parse_autoescape wrapping its body in nodes.Scope) -- a
      // {% set %} inside doesn't leak out, and if the body raises,
      // the try/finally still restores Ctx.Autoescape before the
      // exception propagates (same ADR-0016 bug class as every other
      // scoped construct touching a Ctx that may be reused).
      Ctx.PushFrame;
      SavedAutoescape := Ctx.Autoescape;
      SavedLexical := Ctx.LexicalAutoescape;
      try
        AutoescapeExpr := TGingerTplAutoescape(Node).Expr;
        AutoescapeBool := GingerIsTruthy(GingerEvalExpr(AutoescapeExpr, Ctx));
        // Always written, literal or not -- matches upstream's
        // unconditional "context.eval_ctx.autoescape = " (compiler.py's
        // visit_EvalContextModifier). This is the field filters, the
        // macro/caller()/super() Safe-wrap, and {% include %}/
        // {% import %}'s own baseline all read.
        Ctx.Autoescape := AutoescapeBool;
        // ADR-0024: only a literal boolean bakes a concrete lexical
        // value for everything nested in Body (matching upstream's
        // compile-time constant propagation) -- a non-literal Expr
        // instead marks the frame "volatile" (compiler.py:1978), so
        // nested {{ }}/"~" sites fall through to the live Autoescape
        // at the moment *they* execute, same as before this ADR.
        // A literal nested *inside* an already-volatile region must not
        // re-bake a concrete value: upstream's visit_EvalContextModifier
        // only ever sets frame.eval_ctx.volatile = True, never clears it
        // back on a later literal (compiler.py:1969-1981) -- once a
        // non-literal ancestor made this subtree volatile, it stays
        // volatile all the way down to wherever the *outermost* volatile
        // tag's own scope ends, regardless of how many literal
        // {% autoescape %} tags nest inside it. SavedLexical is this
        // tag's own pre-entry (inherited) value.
        if (AutoescapeExpr is TGingerConst) and (TGingerConst(AutoescapeExpr).Kind = ckBool)
           and (SavedLexical <> laDefer) then
        begin
          if AutoescapeBool then
            Ctx.LexicalAutoescape := laTrue
          else
            Ctx.LexicalAutoescape := laFalse;
        end
        else
          Ctx.LexicalAutoescape := laDefer;
        Result := Result + RenderBody(TGingerTplAutoescape(Node).Body, Ctx, Lookup, Overrides);
      finally
        Ctx.Autoescape := SavedAutoescape;
        Ctx.LexicalAutoescape := SavedLexical;
        Ctx.PopFrame;
      end;
    end
    else if Node is TGingerTplBlock then
    begin
      // The full super() chain: every override, nearest-first. The base
      // template's own body -- this node's, when nothing overrode it,
      // or the node RegisterOwnBlocks found with this same name
      // elsewhere in the base template when something did -- is always
      // already the chain's last link by the time RenderBody runs
      // (GingerRenderTemplate calls RegisterOwnBlocks on the resolved
      // tree before this), so no extra append is needed here (ADR-0014
      // bugfix: appending this *node's* own Body here, unconditionally,
      // used to silently lose the base template's real content whenever
      // this node was itself a nested block inside an over-written
      // ancestor body, whose own Body had already been emptied out by
      // CollectBlocks).
      if FindBlockOverride(Overrides, TGingerTplBlock(Node).BlockName, OverrideBodies) then
        FullChain := OverrideBodies
      else
        FullChain := [TGingerTplBlock(Node).Body]; // defensive fallback; should not happen

      SuperChain := TGingerSuperChain.Create;
      try
        SuperChain.Chain := FullChain;
        SuperChain.Index := 0;
        SuperChain.Ctx := Ctx;
        SuperChain.Lookup := Lookup;
        SuperChain.Overrides := Overrides;
        Result := Result + SuperChain.RenderCurrent;
      finally
        SuperChain.Free;
      end;
    end
    else if Node is TGingerTplInclude then
    begin
      NameVal := GingerEvalExpr(TGingerTplInclude(Node).NameExpr, Ctx);
      if NameVal.Kind <> gvString then
        raise EGingerEvalError.Create('Ginger: {% include %} name must be a string');
      if not Assigned(Lookup) then
        raise EGingerEvalError.Create(
          'Ginger: {% include %} needs an environment -- render via TGingerEnvironment.RenderTemplate');
      // Its own frame: "with context" (it can read the includer's
      // variables, the Jinja default), but a set/loop-var inside it does
      // not leak back once the include returns -- same scoping "for" and
      // "with" already give themselves.
      // PushLoad before PushFrame, each inside its own try/finally: if
      // PushLoad raises (depth cap), no frame was ever pushed to strand
      // (ADR-0016 -- PushFrame used to run first and unconditionally,
      // so a caught depth-cap error left one frame on Ctx forever).
      Ctx.PushLoad(NameVal.StrVal);
      try
        Ctx.PushFrame;
        try
          Result := Result + GingerRenderTemplate(Lookup(NameVal.StrVal), Ctx, Lookup);
        finally
          Ctx.PopFrame;
        end;
      finally
        Ctx.PopLoad;
      end;
    end
    else if Node is TGingerTplMacro then
    begin
      Macro := TGingerMacroCallable.Create;
      Ctx.OwnObject(Macro); // freed when the frame holding this binding pops
      Macro.Name := TGingerTplMacro(Node).Name;
      Macro.ParamNames := TGingerTplMacro(Node).ParamNames;
      Macro.ParamDefaults := TGingerTplMacro(Node).ParamDefaults;
      Macro.Body := TGingerTplMacro(Node).Body;
      Macro.Ctx := Ctx;
      Macro.Lookup := Lookup;
      Macro.Overrides := Overrides;
      Macro.UsesVarargs := TplNodesReferenceName(Macro.Body, 'varargs');
      Macro.UsesKwargs := TplNodesReferenceName(Macro.Body, 'kwargs');
      Macro.UsesCaller := TplNodesReferenceName(Macro.Body, 'caller');
      Macro.UsesLoop := TplNodesReferenceName(Macro.Body, 'loop');
      Macro.LexicalMode := Ctx.LexicalAutoescape; // ADR-0024
      Ctx.SetVar(TGingerTplMacro(Node).Name, GingerCallable(@Macro.Call));
    end
    else if Node is TGingerTplImport then
    begin
      NameVal := GingerEvalExpr(TGingerTplImport(Node).NameExpr, Ctx);
      if NameVal.Kind <> gvString then
        raise EGingerEvalError.Create('Ginger: {% import %} name must be a string');
      ModuleDict := ImportModuleNamespace(NameVal.StrVal, Lookup, Ctx);
      Ctx.SetVar(TGingerTplImport(Node).Alias, ModuleDict);
    end
    else if Node is TGingerTplFromImport then
    begin
      NameVal := GingerEvalExpr(TGingerTplFromImport(Node).NameExpr, Ctx);
      if NameVal.Kind <> gvString then
        raise EGingerEvalError.Create('Ginger: {% from %} name must be a string');
      ModuleDict := ImportModuleNamespace(NameVal.StrVal, Lookup, Ctx);
      for J := 0 to High(TGingerTplFromImport(Node).ImportNames) do
      begin
        ImportedVal := GingerDictGet(ModuleDict, TGingerTplFromImport(Node).ImportNames[J], Found);
        if not Found then
          raise EGingerEvalError.Create('Ginger: "' + TGingerTplFromImport(Node).ImportNames[J] +
            '" is not defined in the imported template');
        BindName := TGingerTplFromImport(Node).ImportAliases[J];
        if BindName = '' then
          BindName := TGingerTplFromImport(Node).ImportNames[J];
        Ctx.SetVar(BindName, ImportedVal);
      end;
    end
    else if Node is TGingerTplCallBlock then
    begin
      CallBlk := TGingerTplCallBlock(Node);
      CallNode := TGingerCall(CallBlk.CallExpr); // parser guarantees TGingerCall
      CalleeVal := GingerEvalExpr(CallNode.Callee, Ctx);
      if CalleeVal.Kind <> gvCallable then
        raise EGingerEvalError.Create('Ginger: {% call %} target is not callable');
      GingerEvalArgs(CallNode.Args, Ctx, Positional, KwNames, KwValues);

      CallerObj := TGingerCallerCallable.Create;
      Ctx.OwnObject(CallerObj); // freed when the frame holding this scope pops
      CallerObj.ParamNames := CallBlk.ParamNames;
      CallerObj.ParamDefaults := CallBlk.ParamDefaults;
      CallerObj.Body := CallBlk.Body;
      CallerObj.Ctx := Ctx;
      CallerObj.Lookup := Lookup;
      CallerObj.Overrides := Overrides;
      CallerObj.CallSiteDepth := Ctx.FrameDepth;
      CallerObj.LexicalMode := Ctx.LexicalAutoescape; // ADR-0024

      SetLength(KwNames, Length(KwNames) + 1);
      SetLength(KwValues, Length(KwValues) + 1);
      KwNames[High(KwNames)] := 'caller';
      KwValues[High(KwValues)] := GingerCallable(@CallerObj.Call);

      Result := Result + GingerToDisplayString(
        TGingerCallableFunc(CalleeVal.CallableVal)(Positional, KwNames, KwValues));
    end;
  end;
end;

function GingerRenderTemplate(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup): string;
var
  Overrides: TGingerBlockOverrideArray;
  ResolvedNodes: TGingerTplNodeArray;
  Registered: TGingerStringArray;
  Preambles: TGingerTplNodeArray;
  SavedLexical: TGingerLexicalAutoescape;
  SavedBlockBaseline: Boolean;
  SavedAutoescapeEntry: Boolean;
begin
  // ADR-0024: OutermostBaseline is captured once, the first time this
  // Ctx enters GingerRenderTemplate at all (direct render, or the very
  // first {% include %}/{% import %}), and left completely alone by
  // every nested re-entry from here on -- {% extends %} never reaches
  // this branch a second time, since it resolves within one call. This
  // is what gives an included/imported template's own baseline the
  // same independence upstream gets from compiling it against its own
  // environment.autoescape(name): neither sees whatever {% autoescape %}
  // region its own {% include %}/{% import %} tag happens to be
  // dynamically nested inside at the moment it fires.
  if Ctx.RenderEntryDepth = 0 then
    Ctx.OutermostBaseline := Ctx.Autoescape;
  Inc(Ctx.RenderEntryDepth);
  SavedLexical := Ctx.LexicalAutoescape;
  SavedBlockBaseline := Ctx.BlockBaseline;
  // ADR-0024: Autoescape (runtime) is reset here too, not just the
  // lexical field -- an included/imported template gets a genuinely
  // fresh runtime eval_ctx in upstream (runtime.py:176), so its own
  // macro/caller()/super() Safe-wraps and eval-ctx filters must see
  // the baseline too, not the includer's live value (otherwise a
  // text producer inside the include renders against one value while
  // the includer's surrounding {% autoescape %} tag re-escapes the
  // (already correctly escaped) result against a different one --
  // double escaping, not just a missed escape). At the outermost
  // entry this is a no-op (Autoescape already equals the baseline it
  // was captured from).
  SavedAutoescapeEntry := Ctx.Autoescape;
  Ctx.Autoescape := Ctx.OutermostBaseline;
  if Ctx.OutermostBaseline then
    Ctx.LexicalAutoescape := laTrue
  else
    Ctx.LexicalAutoescape := laFalse;
  Ctx.BlockBaseline := Ctx.OutermostBaseline;
  try
    Overrides := nil;
    Preambles := nil;
    ResolvedNodes := ResolveExtendsChain(Nodes, Ctx, Lookup, Overrides, Preambles);
    Registered := nil;
    RegisterOwnBlocks(ResolvedNodes, Overrides, Registered);
    // Rendered only now, after Overrides is fully finalized (every
    // ancestor's block override merged in, and the base template's own
    // fallback links registered by RegisterOwnBlocks just above) -- see
    // ResolveExtendsChain's comment for why rendering any earlier, while
    // the chain was still being resolved, was a real bug (ADR-0018
    // amendment). Text discarded; only the bindings matter, same as
    // {% import %} itself.
    RenderBody(Preambles, Ctx, Lookup, Overrides);
    Result := RenderBody(ResolvedNodes, Ctx, Lookup, Overrides);
    if (Result <> '') and (Result[Length(Result)] = #10) then
    begin
      if (Length(Result) >= 2) and (Result[Length(Result) - 1] = #13) then
        Delete(Result, Length(Result) - 1, 2)
      else
        Delete(Result, Length(Result), 1);
    end;
  finally
    Ctx.Autoescape := SavedAutoescapeEntry;
    Ctx.LexicalAutoescape := SavedLexical;
    Ctx.BlockBaseline := SavedBlockBaseline;
    Dec(Ctx.RenderEntryDepth);
  end;
end;

end.
