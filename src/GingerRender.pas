{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerRender;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerValue, GingerContext, GingerAst, GingerTemplateAst, GingerEval, GingerUtf8;

// Template-by-name lookup (TGingerEnvironment.GetTemplate's shape); declared
// here, not GingerLoader.pas, to avoid a unit-dependency cycle (ADR-0007).
type
  TGingerTemplateLookup = function(const Name: string): TGingerTplNodeArray of object;

// Renders a parsed template body against Ctx. Trailing-newline handling
// happens before lexing, not here (ADR-0037). Lookup resolves
// {% include %}/{% extends %} by name; nil raises if either is used
// (ADR-0007). Pushes no frame of its own -- use
// TGingerEnvironment.RenderTemplate (GingerLoader.pas), not this
// directly, to avoid the use-after-free risk ADR-0016 fixed.
function GingerRenderTemplate(const Nodes: TGingerTplNodeArray; Ctx: TGingerContext;
  Lookup: TGingerTemplateLookup = nil): string;

implementation

type
  TGingerTplNodeArrayArray = array of TGingerTplNodeArray;

  // Bodies holds every level's override, nearest-first, so super() (ADR-0008)
  // can walk from an override to whatever it overrides.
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

// ADR-0033: renders one level of a "{% for ... recursive %}" loop (outermost
// pass or a loop(iterable) re-entry), returning a Safe-or-not TGingerValue
// rather than appending it directly.
function RenderForLevel(ForNode: TGingerTplFor; const Items: TGingerValueArray;
  Ctx: TGingerContext; Lookup: TGingerTemplateLookup; const Overrides: TGingerBlockOverrideArray;
  ForBaseline: TGingerLexicalAutoescape; Depth0: Integer): TGingerValue; forward;

// Coerces a list/string/dict into one TGingerValueArray of items (per-element,
// per-character, or per-key); anything else iterates as empty. Shared by
// "{% for %}"'s Iterable (ADR-0033) and BindForLoopTargets below (ADR-0050).
function GingerIterableToItems(const V: TGingerValue): TGingerValueArray;
var
  Chars: TGingerCharArray;
  J: Integer;
begin
  case V.Kind of
    gvList: Result := V.ListVal;
    gvString:
      begin
        Chars := Utf8SplitChars(V.StrVal);
        SetLength(Result, Length(Chars));
        for J := 0 to High(Result) do
          Result[J] := GingerStr(Chars[J]);
      end;
    gvDict:
      begin
        SetLength(Result, Length(V.DictKeys));
        for J := 0 to High(Result) do
          Result[J] := GingerStr(V.DictKeys[J]);
      end;
  else
    Result := nil;
  end;
end;

// Binds a single name, or tuple-unpacks into several; shared by "{% for %}"'s
// per-item binding, its inline-"if" filter pass (ADR-0032), and tuple-target
// "{% set %}" (ADR-0050).
procedure BindForLoopTargets(Ctx: TGingerContext; const VarNames: array of string;
  const Item: TGingerValue);
var
  K: Integer;
  Items: TGingerValueArray;
begin
  if Length(VarNames) = 1 then
    Ctx.SetVar(VarNames[0], Item)
  else
  begin
    // ADR-0050: a string/dict unpacks per-character/per-key, same as
    // GingerIterableToItems; anything else is not iterable.
    case Item.Kind of
      gvList: Items := Item.ListVal;
      gvString, gvDict: Items := GingerIterableToItems(Item);
    else
      Items := nil;
    end;
    if Length(Items) <> Length(VarNames) then
      raise EGingerEvalError.Create('Ginger: cannot unpack this value into ' +
        IntToStr(Length(VarNames)) + ' names');
    for K := 0 to High(VarNames) do
      Ctx.SetVar(VarNames[K], Items[K]);
  end;
end;

// Wraps a text producer's (macro/caller()/super()/block-form {% set %})
// rendered body as a value -- Safe under autoescape, since it's
// template-authored markup, not a raw value (ADR-0020/0021).
function GingerTextResult(const S: string; Ctx: TGingerContext): TGingerValue;
begin
  if Ctx.Autoescape then
    Result := GingerSafeStr(S)
  else
    Result := GingerStr(S);
end;

// Registers the resolved template's own block bodies (even ones nested
// inside if/for/with/set) as the LAST link of each name's override chain,
// without consuming them -- so super() always has a real default to fall
// back to (ADR-0014 bugfix). First occurrence per name wins.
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
      RegisterOwnBlocks(TGingerTplSet(Nodes[I]).Body, Overrides, Registered)
    else if Nodes[I] is TGingerTplFilterBlock then
      RegisterOwnBlocks(TGingerTplFilterBlock(Nodes[I]).Body, Overrides, Registered);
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
    // ADR-0024: every block body (primary render and every super() link)
    // resets to the render-entry baseline, never whatever {% autoescape %}
    // region it happens to sit inside dynamically.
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

// ADR-0034: self.blockname() -- always the block's final override (same
// chain super() walks, started at Index 0), lexically bound to whatever
// template defines the reference, not the dynamic call site.
type
  TGingerSelfBlockCallable = class
  private
    BlockName: string;
    Overrides: TGingerBlockOverrideArray;
    Ctx: TGingerContext;
    Lookup: TGingerTemplateLookup;
    function Call(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
  end;

function TGingerSelfBlockCallable.Call(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  FullChain: TGingerTplNodeArrayArray;
  Chain: TGingerSuperChain;
begin
  if (Length(Positional) > 0) or (Length(KwNames) > 0) then
    raise EGingerEvalError.Create('Ginger: self.' + BlockName + '() does not take arguments');
  // Counted against the same recursion budget as macro/include/extends/
  // import/recursive-for (ADR-0011/0014/0033) -- self.a() recursion is a
  // real unbounded-recursion hazard too.
  Ctx.PushLoad('self.' + BlockName + '()');
  try
    if not FindBlockOverride(Overrides, BlockName, FullChain) then
      raise EGingerEvalError.Create('Ginger: self.' + BlockName + '() has no such block'); // defensive; Self is only ever built from known names
    Chain := TGingerSuperChain.Create;
    try
      Chain.Chain := FullChain;
      Chain.Index := 0;
      Chain.Ctx := Ctx;
      Chain.Lookup := Lookup;
      Chain.Overrides := Overrides;
      // Same wrap as super() (RenderSuperHook): reads Ctx.Autoescape, the
      // call site's live dynamic value -- NOT a BlockBaseline-pinned read
      // (ADR-0024/0034). A BlockBaseline-pinned wrap would miss a real
      // double-escape case upstream also produces.
      Result := GingerTextResult(Chain.RenderCurrent, Ctx);
    finally
      Chain.Free;
    end;
  finally
    Ctx.PopLoad;
  end;
end;

// A {% macro %}'s callable (ADR-0009): binds call arguments Python-style
// (positional, then keyword, then defaults in parameter order), then
// renders Body against whatever Ctx is active at the call site --
// dynamic, not lexical, scoping.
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
    // Whether this macro accepts varargs/kwargs/caller, computed once at
    // definition time via TplNodesReferenceName (ADR-0010).
    UsesVarargs, UsesKwargs, UsesCaller: Boolean;
    // Dynamic scoping (ADR-0009) means "loop" would otherwise leak in from
    // the call site; rebound to Undefined in the macro's own frame instead
    // (ADR-0014/0019).
    UsesLoop: Boolean;
    // ADR-0034: same reasoning as UsesLoop -- "self" is lexically bound to
    // the macro's defining module, captured at definition time and
    // rebound on every call, never left to leak in from the call site.
    UsesSelf: Boolean;
    SelfVal: TGingerValue;
    // ADR-0036: only set for an {% import %}/{% from import %} macro.
    // Holds the module's *unfiltered* namespace (including ADR-0035's
    // underscore-hidden names) so a sibling macro can still call another
    // by its bare name, unlike the importer's own filtered view.
    ModuleNamespace: TGingerValue;
    // ADR-0024: Ctx.LexicalAutoescape as captured at macro-definition time,
    // swapped in only for rendering Body/ParamDefaults -- the macro's own
    // {{ }} sites escape per where it was written. Ctx.Autoescape (the
    // dynamic field) stays the call site's live value throughout.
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
  // Counted against the same recursion budget as include/extends/import
  // (ADR-0011/0014).
  Ctx.PushLoad('macro ' + Name);
  try
    // ADR-0024: only the lexical field is swapped; Ctx.Autoescape stays live.
    SavedLexical := Ctx.LexicalAutoescape;
    Ctx.LexicalAutoescape := LexicalMode;
  try
    Ctx.PushFrame;
    try
      // ADR-0036: bind the defining module's own top-level names FIRST,
      // so a parameter/caller/loop/self binding below can still shadow a
      // same-named sibling. No-op for an ordinary same-template macro.
      if ModuleNamespace.Kind = gvDict then
        for J := 0 to High(ModuleNamespace.DictKeys) do
          Ctx.SetVar(ModuleNamespace.DictKeys[J], ModuleNamespace.DictVals[J]);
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
    // A "caller" keyword is never "unexpected" (ADR-0010); bound
    // unconditionally, even to Undefined, so an outer caller() can't leak
    // through a plain call (ADR-0014 bugfix).
    if UsesCaller then
      Ctx.SetVar('caller', CallerVal);
    if UsesLoop then
      Ctx.SetVar('loop', GingerUndefined);
    if UsesSelf then
      Ctx.SetVar('self', SelfVal);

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
// "args[index0 mod len(args)]", keyed off the loop's current position, not
// a call count. changed() compares via GingerValuesEqual and must survive
// across iterations, so this whole object is owned by the loop's outer frame.
type
  TGingerLoopCallable = class
  private
    Index0: Integer;
    HaveLastChanged: Boolean;
    LastChanged: TGingerValueArray;
    // ADR-0033: Node/Lookup/Overrides/Ctx/ForBaseline, populated only for a
    // "recursive" for's loop dict, let Call() render one level deeper
    // without needing its caller's frame. Node nil on a non-recursive for;
    // Call still exists but raises in that case.
    Node: TGingerTplFor;
    Lookup: TGingerTemplateLookup;
    Overrides: TGingerBlockOverrideArray;
    Ctx: TGingerContext;
    ForBaseline: TGingerLexicalAutoescape;
    Depth0: Integer;
    function Cycle(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
    function Changed(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
    function Call(const Positional: TGingerValueArray;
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

// ADR-0033: loop(iterable) -- a recursive re-entry one level deeper. The
// PushLoad/PopLoad recursion guard sits only around the actual re-entry,
// not the initial depth-0 pass, so an ordinary for loop doesn't pay for a
// guard it doesn't need.
function TGingerLoopCallable.Call(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  if Node = nil then
    raise EGingerEvalError.Create(
      'Ginger: The loop must have the ''recursive'' marker to be called recursively.');
  if Length(Positional) <> 1 then
    raise EGingerEvalError.Create('Ginger: loop() takes exactly one argument');
  Ctx.PushLoad('loop recursion');
  try
    Result := RenderForLevel(Node, GingerIterableToItems(Positional[0]), Ctx, Lookup,
      Overrides, ForBaseline, Depth0 + 1);
  finally
    Ctx.PopLoad;
  end;
end;

// ADR-0033: the whole function, not just the final Safe-wrap, runs with
// Ctx.LexicalAutoescape pinned to ForBaseline -- a nested {% autoescape %}
// around only a loop(...) call site affects how its *returned text* gets
// re-escaped at the call site, never how the body itself renders at depth.
function RenderForLevel(ForNode: TGingerTplFor; const Items: TGingerValueArray;
  Ctx: TGingerContext; Lookup: TGingerTemplateLookup; const Overrides: TGingerBlockOverrideArray;
  ForBaseline: TGingerLexicalAutoescape; Depth0: Integer): TGingerValue;
var
  SavedLexical: TGingerLexicalAutoescape;
  BodyText: string;
  LoopState: TGingerLoopCallable;
  LoopDict: TGingerValue;
  J: Integer;
begin
  SavedLexical := Ctx.LexicalAutoescape;
  Ctx.LexicalAutoescape := ForBaseline;
  try
    BodyText := '';
    if Length(Items) = 0 then
    begin
      // ADR-0033: loop([]) at a leaf triggers its own else, through the
      // same wrap the body would use -- not an empty string.
      Ctx.PushFrame;
      try
        BodyText := RenderBody(ForNode.ElseBody, Ctx, Lookup, Overrides);
      finally
        Ctx.PopFrame;
      end;
    end
    else
    begin
      Ctx.PushFrame;
      try
        LoopState := TGingerLoopCallable.Create;
        Ctx.OwnObject(LoopState);
        LoopState.Node := ForNode;
        LoopState.Lookup := Lookup;
        LoopState.Overrides := Overrides;
        LoopState.Ctx := Ctx;
        LoopState.ForBaseline := ForBaseline;
        LoopState.Depth0 := Depth0;
        for J := 0 to High(Items) do
        begin
          Ctx.PushFrame;
          try
            LoopState.Index0 := J;
            BindForLoopTargets(Ctx, ForNode.VarNames, Items[J]);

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
            LoopDict := GingerDictSet(LoopDict, 'depth0', GingerInt(Depth0));
            LoopDict := GingerDictSet(LoopDict, 'depth', GingerInt(Depth0 + 1));
            LoopDict := GingerDictSet(LoopDict, 'cycle', GingerCallable(@LoopState.Cycle));
            LoopDict := GingerDictSet(LoopDict, 'changed', GingerCallable(@LoopState.Changed));
            // ADR-0033: loop itself is callable -- carried through for
            // free by GingerDictSet's whole-record copy.
            LoopDict.CallableVal := TMethod(TGingerCallableFunc(@LoopState.Call));
            Ctx.SetVar('loop', LoopDict);

            BodyText := BodyText + RenderBody(ForNode.Body, Ctx, Lookup, Overrides);
          finally
            Ctx.PopFrame;
          end;
        end;
      finally
        Ctx.PopFrame;
      end;
    end;
    // ADR-0021/0024-style wrap, evaluated while ForBaseline is still pinned
    // -- laTrue/laFalse used as-is, laDefer falls through to the live
    // Ctx.Autoescape. Deliberately NOT GingerTextResult, which only reads
    // the dynamic field.
    if Ctx.EffectiveAutoescape then
      Result := GingerSafeStr(BodyText)
    else
      Result := GingerStr(BodyText);
  finally
    Ctx.LexicalAutoescape := SavedLexical;
  end;
end;

// {% call(params) macro_call_expr %} Body {% endcall %} (ADR-0010): Body
// becomes the "caller" argument. CallSiteDepth lets Call hide every frame
// the invoked macro pushed, so a macro parameter never shadows a
// call-site variable inside the passed-in block (ADR-0009).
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
    // itself, not wherever caller() is later invoked from inside the macro.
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
  // Counted against the same recursion budget as macro/include/extends/
  // import (ADR-0011/0014).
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
      // (ADR-0013/0014 bugfix).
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
// isolation (a brand-new TGingerContext), returning a gvDict of whatever
// bound at its top level; rendered text is discarded.
//
// A macro the module defines is owned by that throwaway context's frame;
// TakeOwnedObjects/OwnObject move its lifetime onto OwnerCtx before the
// throwaway context is torn down, and it is rebound to OwnerCtx so it runs
// against the importer's scope for anything it doesn't already have --
// since ADR-0036, its own defining module's full namespace (ModuleNamespace).
function ImportModuleNamespace(const ModuleName: string; Lookup: TGingerTemplateLookup;
  OwnerCtx: TGingerContext): TGingerValue;
var
  ModuleCtx: TGingerContext;
  Taken: TGingerObjectArray;
  I, J: Integer;
  Filtered, RawNamespace: TGingerValue;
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
      // becomes the imported module's own baseline, same as {% include %}.
      ModuleCtx.Autoescape := OwnerCtx.OutermostBaseline;
      // ADR-0027: Locale has no "baseline" concept, so it copies the live
      // OwnerCtx value directly.
      ModuleCtx.Locale := OwnerCtx.Locale;
      // ADR-0031: same shape as Locale -- no baseline concept, copies live.
      ModuleCtx.TitlecaseWords := OwnerCtx.TitlecaseWords;
      // Shares the same underlying array as OwnerCtx (see EnvGlobals'
      // own comment in GingerContext.pas) -- an Environment-registered
      // global must resolve the same way inside an imported module as
      // it does at the top level, same as the hardcoded six already do.
      ModuleCtx.EnvGlobals := OwnerCtx.EnvGlobals;
      // Same reasoning, for Environment-registered filters/tests
      // (RegisterFilter/RegisterEvalCtxFilter/RegisterTest) -- an
      // imported module's filter/test dispatch must see the same
      // Environment-scoped overrides as the top-level template does.
      ModuleCtx.EnvFilters := OwnerCtx.EnvFilters;
      ModuleCtx.EnvEvalCtxFilters := OwnerCtx.EnvEvalCtxFilters;
      ModuleCtx.EnvTests := OwnerCtx.EnvTests;
      ModuleCtx.PushFrame;
      GingerRenderTemplate(Lookup(ModuleName), ModuleCtx, Lookup);
      // ADR-0034: "self" lands in frame 0 too, filtered back out here so
      // it never shows up as "ns.self". ADR-0035: a leading-underscore
      // top-level name is filtered the same way (the import-side half;
      // "{% from x import _name %}" is rejected at parse time instead).
      Result := ModuleCtx.DumpFrame(0);
      // ADR-0036: RawNamespace keeps the *unfiltered* dict for
      // TGingerMacroCallable.Call's own use; Filtering (into Result)
      // only controls what the *importer* can reach, never what a macro
      // from this same module can reach from inside its own body.
      RawNamespace := Result;
      if Result.Kind = gvDict then
      begin
        Filtered := GingerEmptyDict;
        for J := 0 to High(Result.DictKeys) do
          if (Result.DictKeys[J] <> 'self') and
             ((Length(Result.DictKeys[J]) = 0) or (Result.DictKeys[J][1] <> '_')) then
            Filtered := GingerDictSet(Filtered, Result.DictKeys[J], Result.DictVals[J]);
        Result := Filtered;
      end;
      Taken := ModuleCtx.TakeOwnedObjects(0);
      for I := 0 to High(Taken) do
      begin
        // ADR-0039: OwnerCtx's own ROOT frame, not whatever frame is
        // innermost right now -- a re-exported module-level object
        // assigned onto something outliving its body would otherwise
        // dangle once the current frame pops; also closes ADR-0009's
        // "macro defined inside a for-loop" lifetime gap for imports.
        OwnerCtx.OwnObjectAtRoot(Taken[I]);
        if Taken[I] is TGingerMacroCallable then
        begin
          TGingerMacroCallable(Taken[I]).Ctx := OwnerCtx;
          // ADR-0036: set ONLY the first time -- a nested import re-takes
          // the inner module's already-tagged macros too via cascading
          // TakeOwnedObjects; overwriting unconditionally would stamp them
          // with the outer module's namespace instead of their own.
          if TGingerMacroCallable(Taken[I]).ModuleNamespace.Kind <> gvDict then
            TGingerMacroCallable(Taken[I]).ModuleNamespace := RawNamespace;
        end
        else if Taken[I] is TGingerSelfBlockCallable then
          TGingerSelfBlockCallable(Taken[I]).Ctx := OwnerCtx;
      end;
    finally
      ModuleCtx.Free;
    end;
  finally
    OwnerCtx.PopLoad;
  end;
end;

// Walks from Nodes upward through chained {% extends %} links, merging
// block overrides (nearest wins), and returns the actually-rendered
// template's Nodes. Each level's Preamble is collected into Preambles
// (nearest-last) but rendered only once Overrides is fully finalized
// (ADR-0018 amendment) -- rendering one early would walk into
// RenderBody's block/super() handling against a still-incomplete chain.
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
  IterVal, NameVal, ModuleDict, ImportedVal, OutVal, ForValue, NsVal: TGingerValue;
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
  SavedLexical, ForBaseline: TGingerLexicalAutoescape;
  AutoescapeExpr: TGingerNode;
  AutoescapeBool: Boolean;
  FilterBlockText: string;
  FilteredVal: TGingerValue;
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
      // ADR-0021: the one place autoescape actually escapes. ADR-0024:
      // EffectiveAutoescape, not the live Autoescape -- a {{ }} escapes
      // per where its enclosing body was written, not where it's called.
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
      // ADR-0033: captured at the for-tag's own lexical position -- the
      // baseline every level of a "recursive" loop's body renders under,
      // regardless of a nested {% autoescape %} around a later loop() call.
      ForBaseline := Ctx.LexicalAutoescape;
      IterVal := GingerEvalExpr(TGingerTplFor(Node).Iterable, Ctx);
      Items := GingerIterableToItems(IterVal);

      // ADR-0032: filter eagerly, before loop.* is built, so
      // index/first/last/length/revindex/cycle reflect the filtered
      // sequence. Evaluated in its own scratch frame with only the loop
      // target(s) bound -- "loop" deliberately not set here.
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

      if TGingerTplFor(Node).Recursive then
      begin
        // ADR-0033: even the outermost pass of a recursive for goes
        // through the same output-escaping decision an ordinary
        // "{{ expr }}" would, appended here rather than RenderBody'd
        // directly into Result.
        ForValue := RenderForLevel(TGingerTplFor(Node), Items, Ctx, Lookup, Overrides,
          ForBaseline, 0);
        if Ctx.EffectiveAutoescape and not ((ForValue.Kind = gvString) and ForValue.Safe) then
          Result := Result + GingerEscapeHtml(GingerToDisplayString(ForValue)).StrVal
        else
          Result := Result + GingerToDisplayString(ForValue);
      end
      else if Length(Items) = 0 then
        Result := Result + RenderBody(TGingerTplFor(Node).ElseBody, Ctx, Lookup, Overrides)
      else
      begin
        // Outer, per-loop frame: owns LoopState so loop.cycle()'s index
        // survives across iterations. Each iteration gets its own nested
        // frame (ADR-0019) so a {% set %} inside doesn't leak between
        // iterations.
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
              // ADR-0033: depth/depth0 on every loop, not just a
              // recursive one's. CallableVal is also set unconditionally,
              // so Call() raises the "must have the 'recursive' marker"
              // message rather than falling through to a generic error.
              LoopDict := GingerDictSet(LoopDict, 'depth0', GingerInt(0));
              LoopDict := GingerDictSet(LoopDict, 'depth', GingerInt(1));
              LoopDict := GingerDictSet(LoopDict, 'cycle', GingerCallable(@LoopState.Cycle));
              LoopDict := GingerDictSet(LoopDict, 'changed', GingerCallable(@LoopState.Changed));
              LoopDict.CallableVal := TMethod(TGingerCallableFunc(@LoopState.Call));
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
      if TGingerTplSet(Node).AttrName <> '' then
      begin
        // ADR-0039: {% set ns.attr = ... %} mutates the namespace object
        // itself (reference semantics), not a frame binding; "ns" must
        // already be bound in some enclosing frame. ADR-0050: a
        // namespace-attribute target is always a single name.
        NsVal := Ctx.GetVar(TGingerTplSet(Node).VarNames[0]);
        if NsVal.Kind <> gvNamespace then
          raise EGingerEvalError.Create(
            'Ginger: cannot assign attribute on non-namespace object');
        if Assigned(TGingerTplSet(Node).Expr) then
          NsVal.NamespaceVal.SetAttr(TGingerTplSet(Node).AttrName,
            GingerEvalExpr(TGingerTplSet(Node).Expr, Ctx))
        else
          NsVal.NamespaceVal.SetAttr(TGingerTplSet(Node).AttrName,
            GingerTextResult(RenderBody(TGingerTplSet(Node).Body, Ctx, Lookup, Overrides), Ctx));
      end
      else if Assigned(TGingerTplSet(Node).Expr) then
        // ADR-0050: BindForLoopTargets handles both the ordinary
        // single-name case and tuple-target unpacking uniformly.
        BindForLoopTargets(Ctx, TGingerTplSet(Node).VarNames,
          GingerEvalExpr(TGingerTplSet(Node).Expr, Ctx))
      else
        // Block form -- the parser never builds more than one VarNames
        // entry here (tuple-unpacking is rejected at parse time).
        Ctx.SetVar(TGingerTplSet(Node).VarNames[0],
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
      // ADR-0023: scoped like {% with %} -- a {% set %} inside doesn't
      // leak out, and try/finally restores Ctx.Autoescape even if the
      // body raises (ADR-0016 bug class).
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
        // ADR-0024: only a literal boolean bakes a concrete lexical value;
        // a non-literal Expr marks the frame "volatile" instead, falling
        // through to the live Autoescape at each nested {{ }} site. A
        // literal nested inside an already-volatile region does not
        // re-bake a concrete value -- volatile stays volatile all the way
        // down. SavedLexical is this tag's pre-entry inherited value.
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
    else if Node is TGingerTplFilterBlock then
    begin
      // ADR-0048: Body renders like any other nested body (no
      // lexical-baseline reset); its text becomes Chain's implicit
      // "$filter" operand, and the filtered result is appended RAW, never
      // re-escaped, unlike {{ }}'s own output path.
      FilterBlockText := RenderBody(TGingerTplFilterBlock(Node).Body, Ctx, Lookup, Overrides);
      Ctx.PushFrame;
      try
        Ctx.SetVar('$filter', GingerTextResult(FilterBlockText, Ctx));
        FilteredVal := GingerEvalExpr(TGingerTplFilterBlock(Node).FilterChain, Ctx);
      finally
        Ctx.PopFrame;
      end;
      Result := Result + GingerToDisplayString(FilteredVal);
    end
    else if Node is TGingerTplBlock then
    begin
      // The full super() chain: every override, nearest-first. The base
      // template's own body is always already the chain's last link by
      // the time RenderBody runs, so no extra append is needed here
      // (ADR-0014 bugfix: appending this node's own Body unconditionally
      // used to silently lose it when nested inside an overwritten
      // ancestor, emptied out by CollectBlocks).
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
      // Its own frame: "with context" (reads the includer's variables),
      // but a set/loop-var inside it doesn't leak back, same as "for"/
      // "with". PushLoad before PushFrame, each in its own try/finally,
      // so a depth-cap raise never strands a pushed frame (ADR-0016).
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
      Macro.UsesSelf := TplNodesReferenceName(Macro.Body, 'self'); // ADR-0034
      Macro.SelfVal := Ctx.GetVar('self');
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

// ADR-0034: one TGingerSelfBlockCallable per finalized override name,
// built fresh on every GingerRenderTemplate entry -- an included
// template gets its own "self", never the includer's.
function BuildSelfDict(const Overrides: TGingerBlockOverrideArray;
  Lookup: TGingerTemplateLookup; Ctx: TGingerContext): TGingerValue;
var
  I: Integer;
  Obj: TGingerSelfBlockCallable;
begin
  Result := GingerEmptyDict;
  for I := 0 to High(Overrides) do
  begin
    Obj := TGingerSelfBlockCallable.Create;
    Ctx.OwnObject(Obj);
    Obj.BlockName := Overrides[I].Name;
    Obj.Overrides := Overrides;
    Obj.Lookup := Lookup;
    Obj.Ctx := Ctx;
    Result := GingerDictSet(Result, Overrides[I].Name, GingerCallable(@Obj.Call));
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
  SavedSelf: TGingerValue;
begin
  // ADR-0024: OutermostBaseline is captured once, on this Ctx's first
  // entry here, and left alone by every nested re-entry -- giving an
  // included/imported template's own baseline the same independence
  // from its dynamic surroundings upstream gets too.
  if Ctx.RenderEntryDepth = 0 then
  begin
    Ctx.OutermostBaseline := Ctx.Autoescape;
    // ADR-0039: the frame OwnObjectAtRoot owns into for this render --
    // whatever frame the outermost caller last pushed, never frame 0
    // unconditionally, since a caller may already have its own frame 0.
    Ctx.RenderRootFrame := Ctx.FrameDepth - 1;
    if Ctx.RenderRootFrame < 0 then Ctx.RenderRootFrame := 0;
  end;
  Inc(Ctx.RenderEntryDepth);
  SavedLexical := Ctx.LexicalAutoescape;
  SavedBlockBaseline := Ctx.BlockBaseline;
  // ADR-0024: Autoescape (runtime) is reset here too, not just the
  // lexical field -- an included/imported template gets a genuinely
  // fresh runtime value, else its text producers could double-escape
  // against the includer's live value. No-op at the outermost entry.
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
    // ADR-0034: "self" is (re)bound here, after Overrides is finalized,
    // on every entry -- so each template sees only its own blocks, and
    // an include restores its includer's own "self" binding afterward.
    SavedSelf := Ctx.GetVar('self');
    Ctx.SetVar('self', BuildSelfDict(Overrides, Lookup, Ctx));
    // Rendered only now, after Overrides is fully finalized -- rendering
    // any earlier was a real bug (ADR-0018 amendment). Text discarded;
    // only the bindings matter, same as {% import %}.
    RenderBody(Preambles, Ctx, Lookup, Overrides);
    Result := RenderBody(ResolvedNodes, Ctx, Lookup, Overrides);
  finally
    Ctx.SetVar('self', SavedSelf);
    Ctx.Autoescape := SavedAutoescapeEntry;
    Ctx.LexicalAutoescape := SavedLexical;
    Ctx.BlockBaseline := SavedBlockBaseline;
    Dec(Ctx.RenderEntryDepth);
  end;
end;

end.
