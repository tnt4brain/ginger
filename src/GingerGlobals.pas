{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerGlobals;

{$mode objfpc}{$H+}

// ADR-0038/ADR-0039: Jinja's default global namespace
// (jinja2.defaults.DEFAULT_NAMESPACE, ground-truthed against a real jinja2
// 3.1.6 via E:\Python, not from memory): range, dict, cycler, joiner,
// namespace. "lipsum" is NOT here -- see ADR-0038 for why it's backlogged.
//
// Resolved as a fallback in name lookup (GingerEval.pas's TGingerNameNode
// case), only when GingerContext.GetVar finds nothing bound in any frame --
// this gives a context variable of the same spelling priority over the
// global, exactly matching upstream's context-over-globals resolution order
// (ground-truthed: render(range="shadowed") makes "{{ range }}" print
// "shadowed", not the builtin).

interface

uses
  SysUtils, GingerValue, GingerContext;

function GingerLookupGlobal(const Name: string; Ctx: TGingerContext;
  out V: TGingerValue): Boolean;

implementation

type
  // cycler(*args) -- ADR-0038. Owned by TGingerGlobalBinder (below),
  // which is itself owned by the render's own ROOT frame
  // (Ctx.OwnObjectAtRoot), not whatever frame "cycler"/"joiner" was
  // resolved as a name in -- see ADR-0039: a cycler/joiner can be
  // assigned onto a namespace attribute that outlives its own creating
  // {% for %}/{% with %} frame, so tying its lifetime to that frame
  // (as ADR-0038 originally did) would dangle the moment the frame
  // pops. Tying it to the whole render instead costs nothing a
  // realistic template would notice (ADR-0038's own macro-in-a-loop
  // deviation, ADR-0009, is the one remaining case where an object's
  // lifetime is still shorter than a reference to it might need).
  TGingerCyclerObject = class
  private
    Items: TGingerValueArray;
    Pos: Integer;
    function NextFn(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
    function CurrentFn(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
    function ResetFn(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
  end;

  // joiner(sep=", ") -- ADR-0038. First call returns '' (plain, never
  // Safe -- ground-truthed: joiner's own first-call output is never
  // Markup upstream either way). Every later call returns Sep UNCHANGED
  // (a whole TGingerValue, not a re-wrapped string) -- ground-truthed:
  // joiner("<br>"|safe)'s separator stays Safe/unescaped
  // (Joiner.__call__ returns self.sep verbatim, so a Markup separator
  // passed in stays Markup all the way through).
  TGingerJoinerObject = class
  private
    Sep: TGingerValue;
    Used: Boolean;
    function CallFn(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
  end;

  // Every global is a method of this one object, not a plain function --
  // TGingerCallableFunc is declared "of object" (Code+Data: an "of
  // object" call passes a hidden Self, which a plain function has
  // nothing to supply), confirmed as a real compile error when
  // RangeFn/DictFn were first written as plain functions, not just
  // assumed. Owns every TGingerCyclerObject/TGingerJoinerObject it
  // builds directly (FOwned, freed in its own destructor) rather than
  // via the Ctx that was live when cycler()/joiner() was called --
  // that Ctx can be a throwaway {% import %} ModuleCtx, destroyed right
  // after rendering, which would otherwise leave a transferred-but-
  // un-retargeted Binder holding a dangling Ctx reference (caught by
  // advisor before this shipped: ImportModuleNamespace's
  // TakeOwnedObjects re-owns a Binder under the real OwnerCtx but has
  // no reason to know about this unit's private type, so it is never
  // specially retargeted the way TGingerMacroCallable.Ctx is -- owning
  // the built objects itself sidesteps needing that entirely). One
  // Binder instance per name resolution, owned at the render's own
  // root frame (Ctx.OwnObjectAtRoot in GingerLookupGlobal below) --
  // see ADR-0039 for why that's the root frame and not whatever frame
  // was innermost at resolution time.
  TGingerGlobalBinder = class
  private
    FOwned: array of TObject;
    procedure Own(Obj: TObject);
  public
    destructor Destroy; override;
    function RangeFn(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
    function DictFn(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
    function CyclerFn(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
    function JoinerFn(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
    function NamespaceFn(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
  end;

function TGingerCyclerObject.NextFn(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := Items[Pos mod Length(Items)];
  Pos := (Pos + 1) mod Length(Items);
end;

function TGingerCyclerObject.CurrentFn(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := Items[Pos mod Length(Items)];
end;

function TGingerCyclerObject.ResetFn(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  Pos := 0;
  // Ground-truthed: upstream's Cycler.reset() returns None, not ''/the
  // cycler itself -- "{{ c.reset() }}" literally prints "None".
  Result := GingerNone;
end;

function TGingerJoinerObject.CallFn(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
begin
  if not Used then
  begin
    Used := True;
    Result := GingerStr('');
  end
  else
    Result := Sep;
end;

procedure TGingerGlobalBinder.Own(Obj: TObject);
begin
  SetLength(FOwned, Length(FOwned) + 1);
  FOwned[High(FOwned)] := Obj;
end;

destructor TGingerGlobalBinder.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(FOwned) do
    FOwned[I].Free;
  inherited Destroy;
end;

function TGingerGlobalBinder.CyclerFn(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Obj: TGingerCyclerObject;
begin
  if Length(Positional) = 0 then
    raise EGingerEvalError.Create('Ginger: cycler() needs at least one item');
  Obj := TGingerCyclerObject.Create;
  Obj.Items := Copy(Positional, 0, Length(Positional));
  Own(Obj);
  Result := GingerEmptyDict;
  Result := GingerDictSet(Result, 'next', GingerCallable(@Obj.NextFn));
  Result := GingerDictSet(Result, 'current', GingerAutoInvokeCallable(@Obj.CurrentFn));
  Result := GingerDictSet(Result, 'reset', GingerCallable(@Obj.ResetFn));
end;

function TGingerGlobalBinder.JoinerFn(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Obj: TGingerJoinerObject;
begin
  Obj := TGingerJoinerObject.Create;
  if Length(Positional) > 0 then
    Obj.Sep := Positional[0]
  else
    Obj.Sep := GingerStr(', ');
  Own(Obj);
  Result := GingerCallable(@Obj.CallFn);
end;

// A range() argument must be a plain integer, never a float -- ground-
// truthed: upstream's range(2.5) raises "'float' object cannot be
// interpreted as an integer" (Python's range() does no numeric
// coercion at all, unlike most of the rest of Jinja's arithmetic).
function RangeArgToInt(const V: TGingerValue): Int64;
begin
  if V.Kind <> gvInt then
    raise EGingerEvalError.Create('Ginger: range() arguments must be integers');
  Result := V.IntVal;
end;

// range([start,] stop[, step]) -- ADR-0038. Materialized eagerly into a
// gvList (Ginger has no lazy-range value kind): a DELIBERATE, documented
// display deviation -- upstream's range() is a real Python range object
// whose repr prints as "range(0, 3)", so "{{ range(3) }}" differs from
// Ginger's "[0, 1, 2]". Iterating it in a {% for %} and passing it to
// |length/|first/|last etc. all behave identically either way, which is
// what every realistic use of range() in a template actually needs.
function TGingerGlobalBinder.RangeFn(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  StartV, StopV, StepV, I, Count: Int64;
  Vals: TGingerValueArray;
begin
  case Length(Positional) of
    1:
      begin
        StartV := 0;
        StopV := RangeArgToInt(Positional[0]);
        StepV := 1;
      end;
    2:
      begin
        StartV := RangeArgToInt(Positional[0]);
        StopV := RangeArgToInt(Positional[1]);
        StepV := 1;
      end;
    3:
      begin
        StartV := RangeArgToInt(Positional[0]);
        StopV := RangeArgToInt(Positional[1]);
        StepV := RangeArgToInt(Positional[2]);
      end;
  else
    raise EGingerEvalError.Create('Ginger: range() takes 1 to 3 arguments');
  end;
  if StepV = 0 then
    raise EGingerEvalError.Create('Ginger: range() arg 3 must not be zero');
  if StepV > 0 then
    Count := (StopV - StartV + StepV - 1) div StepV
  else
    Count := (StopV - StartV + StepV + 1) div StepV;
  if Count < 0 then Count := 0;
  SetLength(Vals, Count);
  I := StartV;
  for Count := 0 to High(Vals) do
  begin
    Vals[Count] := GingerInt(I);
    Inc(I, StepV);
  end;
  Result := GingerList(Vals);
end;

// dict(**kwargs) / dict(mapping) -- ADR-0038. Ground-truthed: upstream's
// dict() is the real Python builtin, supporting both forms; a single
// positional dict argument copies it, kwargs build fresh entries (kwargs
// win on a key collision, matching Python's own dict(mapping, **kwargs)).
// A list-of-pairs argument (Python's dict([(k, v), ...])) is NOT
// supported -- a known, narrower-than-upstream gap, logged in the ADR.
function TGingerGlobalBinder.DictFn(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  I: Integer;
begin
  Result := GingerEmptyDict;
  if Length(Positional) > 0 then
  begin
    if Positional[0].Kind <> gvDict then
      raise EGingerEvalError.Create('Ginger: dict() expected a mapping argument');
    for I := 0 to High(Positional[0].DictKeys) do
      Result := GingerDictSet(Result, Positional[0].DictKeys[I], Positional[0].DictVals[I]);
  end;
  for I := 0 to High(KwNames) do
    Result := GingerDictSet(Result, KwNames[I], KwValues[I]);
end;

// namespace([mapping, ]**kwargs) -- ADR-0039. Ground-truthed: upstream's
// namespace() accepts an optional single positional mapping plus kwargs,
// same merge order as dict() (kwargs win on a key collision). The returned
// TGingerNamespaceObject is owned by this Binder (Own), exactly like
// cycler()/joiner() -- it survives an {% import %} module boundary the
// same way those do, via TakeOwnedObjects re-owning this Binder itself
// (a plain TObject, no special retargeting needed) under the real
// OwnerCtx.
function TGingerGlobalBinder.NamespaceFn(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
var
  Obj: TGingerNamespaceObject;
  I: Integer;
begin
  if Length(Positional) > 1 then
    raise EGingerEvalError.Create('Ginger: namespace() takes at most 1 positional argument');
  Obj := TGingerNamespaceObject.Create;
  Own(Obj);
  if Length(Positional) = 1 then
  begin
    if Positional[0].Kind <> gvDict then
      raise EGingerEvalError.Create('Ginger: namespace() expected a mapping argument');
    for I := 0 to High(Positional[0].DictKeys) do
      Obj.SetAttr(Positional[0].DictKeys[I], Positional[0].DictVals[I]);
  end;
  for I := 0 to High(KwNames) do
    Obj.SetAttr(KwNames[I], KwValues[I]);
  Result := GingerNamespaceVal(Obj);
end;

function GingerLookupGlobal(const Name: string; Ctx: TGingerContext;
  out V: TGingerValue): Boolean;
var
  Binder: TGingerGlobalBinder;
begin
  if not ((Name = 'range') or (Name = 'dict') or (Name = 'cycler') or (Name = 'joiner')
    or (Name = 'namespace')) then
    Exit(False);
  Result := True;
  Binder := TGingerGlobalBinder.Create;
  Ctx.OwnObjectAtRoot(Binder);
  if Name = 'range' then
    V := GingerCallable(@Binder.RangeFn)
  else if Name = 'dict' then
    V := GingerCallable(@Binder.DictFn)
  else if Name = 'cycler' then
    V := GingerCallable(@Binder.CyclerFn)
  else if Name = 'joiner' then
    V := GingerCallable(@Binder.JoinerFn)
  else
    V := GingerCallable(@Binder.NamespaceFn);
end;

end.
