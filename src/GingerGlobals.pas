{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerGlobals;

{$mode objfpc}{$H+}

// ADR-0038/ADR-0039/ADR-0051: Jinja's default global namespace
// (jinja2.defaults.DEFAULT_NAMESPACE, ground-truthed against a real jinja2
// 3.1.6 via E:\Python, not from memory): range, dict, cycler, joiner,
// namespace, lipsum.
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
    function LipsumFn(const Positional: TGingerValueArray;
      const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
  end;

  // Plain Pascal string array for lipsum()'s word list/paragraph
  // building -- never exposed as a Ginger value.
  TGingerStringArr = array of string;

const
  // Verbatim copy of jinja2.constants.LOREM_IPSUM_WORDS (186 words).
  LOREM_IPSUM_WORDS =
    'a ac accumsan ad adipiscing aenean aliquam aliquet amet ante aptent ' +
    'arcu at auctor augue bibendum blandit class commodo condimentum congue ' +
    'consectetuer consequat conubia convallis cras cubilia cum curabitur ' +
    'curae cursus dapibus diam dictum dictumst dignissim dis dolor donec ' +
    'dui duis egestas eget eleifend elementum elit enim erat eros est et ' +
    'etiam eu euismod facilisi facilisis fames faucibus felis fermentum ' +
    'feugiat fringilla fusce gravida habitant habitasse hac hendrerit ' +
    'hymenaeos iaculis id imperdiet in inceptos integer interdum ipsum ' +
    'justo lacinia lacus laoreet lectus leo libero ligula litora lobortis ' +
    'lorem luctus maecenas magna magnis malesuada massa mattis mauris metus ' +
    'mi molestie mollis montes morbi mus nam nascetur natoque nec neque ' +
    'netus nibh nisi nisl non nonummy nostra nulla nullam nunc odio orci ' +
    'ornare parturient pede pellentesque penatibus per pharetra phasellus ' +
    'placerat platea porta porttitor posuere potenti praesent pretium ' +
    'primis proin pulvinar purus quam quis quisque rhoncus ridiculus risus ' +
    'rutrum sagittis sapien scelerisque sed sem semper senectus sit sociis ' +
    'sociosqu sodales sollicitudin suscipit suspendisse taciti tellus ' +
    'tempor tempus tincidunt torquent tortor tristique turpis ullamcorper ' +
    'ultrices ultricies urna ut varius vehicula vel velit venenatis ' +
    'vestibulum vitae vivamus viverra volutpat vulputate';

// ADR-0051: lipsum()'s RNG is seeded lazily, once, on first use -- not
// at unit-init time (that would be a bigger, unrequested behavioral
// change affecting every program that links this unit, whether or not
// it ever calls lipsum()) and not left unseeded like the pre-existing
// |random| filter (whose determinism is out of scope here; the user
// explicitly asked that lipsum() specifically "should not be
// deterministical").
var
  LipsumRandomized: Boolean = False;

function SplitLoremWords(const S: string): TGingerStringArr;
var
  I, Start, Count: Integer;
begin
  Result := nil;
  Count := 0;
  Start := 1;
  for I := 1 to Length(S) + 1 do
  begin
    if (I > Length(S)) or (S[I] = ' ') then
    begin
      if I > Start then
      begin
        SetLength(Result, Count + 1);
        Result[Count] := Copy(S, Start, I - Start);
        Inc(Count);
      end;
      Start := I + 1;
    end;
  end;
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

// lipsum(n=5, html=True, min=20, max=100) -- ADR-0051. A faithful port of
// jinja2.utils.generate_lorem_ipsum: ground-truthed per behavior (word
// choice never repeats the immediately preceding word; a fresh word
// count in [min, max) drawn once per paragraph, not once overall;
// comma/period placement driven by the same idx-minus-randrange density
// check, called unconditionally every word exactly like upstream, so the
// RNG is consumed the same number of times per word; the first word of
// a paragraph, and the word right after a "." capitalizes; a trailing
// "," becomes "." and a paragraph with neither gets one appended).
// html=True returns the Safe, pre-escaped "<p>...</p>"-wrapped form
// (ground-truthed: upstream returns a markupsafe.Markup, never
// re-escaped by autoescape); html=False returns a plain, unescaped
// "\n\n"-joined string (autoescape still applies normally to a plain
// string, though lorem ipsum text never contains an HTML-unsafe
// character in practice).
function TGingerGlobalBinder.LipsumFn(const Positional: TGingerValueArray;
  const KwNames: array of string; const KwValues: TGingerValueArray): TGingerValue;
const
  ParamNames: array[0..3] of string = ('n', 'html', 'min', 'max');
var
  Bound: array[0..3] of TGingerValue;
  I, J, Idx: Integer;
  NArg, MinArg, MaxArg: Int64;
  HtmlArg: Boolean;
  Words: TGingerStringArr;
  Paragraphs: TGingerStringArr;
  PIdx, WordCount, WIdx: Integer;
  NextCapitalized: Boolean;
  LastComma, LastFullstop: Integer;
  LastWord, W: string;
  P: TGingerStringArr;
  PStr, Joined: string;
begin
  if Length(Positional) > 4 then
    raise EGingerEvalError.Create('Ginger: lipsum() takes at most 4 arguments');
  Bound[0] := GingerInt(5);
  Bound[1] := GingerBool(True);
  Bound[2] := GingerInt(20);
  Bound[3] := GingerInt(100);
  for I := 0 to High(Positional) do
    Bound[I] := Positional[I];
  for I := 0 to High(KwNames) do
  begin
    Idx := -1;
    for J := 0 to 3 do
      if ParamNames[J] = KwNames[I] then Idx := J;
    if Idx < 0 then
      raise EGingerEvalError.CreateFmt(
        'Ginger: lipsum() got an unexpected keyword argument "%s"', [KwNames[I]]);
    if Idx <= High(Positional) then
      raise EGingerEvalError.CreateFmt(
        'Ginger: lipsum() got multiple values for argument "%s"', [KwNames[I]]);
    if I <= High(KwValues) then
      Bound[Idx] := KwValues[I];
  end;

  if (Bound[0].Kind <> gvInt) or (Bound[2].Kind <> gvInt) or (Bound[3].Kind <> gvInt) then
    raise EGingerEvalError.Create('Ginger: lipsum() "n"/"min"/"max" arguments must be integers');
  NArg := Bound[0].IntVal;
  HtmlArg := GingerIsTruthy(Bound[1]);
  MinArg := Bound[2].IntVal;
  MaxArg := Bound[3].IntVal;
  if NArg < 0 then NArg := 0;
  // Ground-truthed: lipsum(0, false, 10, 5) does NOT raise upstream --
  // randrange(min, max) only ever runs inside the per-paragraph loop,
  // so an inverted min/max is unreachable, and therefore harmless, when
  // n is 0.
  if (NArg > 0) and (MaxArg <= MinArg) then
    raise EGingerEvalError.Create('Ginger: lipsum() "min" must be less than "max"');

  if not LipsumRandomized then
  begin
    Randomize;
    LipsumRandomized := True;
  end;

  Words := SplitLoremWords(LOREM_IPSUM_WORDS);
  SetLength(Paragraphs, NArg);
  for PIdx := 0 to NArg - 1 do
  begin
    NextCapitalized := True;
    LastComma := 0;
    LastFullstop := 0;
    LastWord := '';
    P := nil;
    WordCount := MinArg + Random(MaxArg - MinArg);
    for WIdx := 0 to WordCount - 1 do
    begin
      repeat
        W := Words[Random(Length(Words))];
      until W <> LastWord;
      LastWord := W;
      if NextCapitalized then
      begin
        W := UpperCase(Copy(W, 1, 1)) + Copy(W, 2, Length(W) - 1);
        NextCapitalized := False;
      end;
      if WIdx - (3 + Random(5)) > LastComma then
      begin
        LastComma := WIdx;
        Inc(LastFullstop, 2);
        W := W + ',';
      end;
      if WIdx - (10 + Random(10)) > LastFullstop then
      begin
        LastComma := WIdx;
        LastFullstop := WIdx;
        W := W + '.';
        NextCapitalized := True;
      end;
      SetLength(P, Length(P) + 1);
      P[High(P)] := W;
    end;
    PStr := '';
    for WIdx := 0 to High(P) do
    begin
      if WIdx > 0 then PStr := PStr + ' ';
      PStr := PStr + P[WIdx];
    end;
    if (PStr <> '') and (PStr[Length(PStr)] = ',') then
      PStr := Copy(PStr, 1, Length(PStr) - 1) + '.'
    else if (PStr = '') or (PStr[Length(PStr)] <> '.') then
      PStr := PStr + '.';
    Paragraphs[PIdx] := PStr;
  end;

  if not HtmlArg then
  begin
    Joined := '';
    for PIdx := 0 to High(Paragraphs) do
    begin
      if PIdx > 0 then Joined := Joined + #10#10;
      Joined := Joined + Paragraphs[PIdx];
    end;
    Result := GingerStr(Joined);
  end
  else
  begin
    Joined := '';
    for PIdx := 0 to High(Paragraphs) do
    begin
      if PIdx > 0 then Joined := Joined + #10;
      Joined := Joined + '<p>' + GingerEscapeHtml(Paragraphs[PIdx]).StrVal + '</p>';
    end;
    Result := GingerSafeStr(Joined);
  end;
end;

function GingerLookupGlobal(const Name: string; Ctx: TGingerContext;
  out V: TGingerValue): Boolean;
var
  Binder: TGingerGlobalBinder;
  I: Integer;
begin
  // TGingerEnvironment.RegisterGlobal's entries -- checked first, so a
  // user global can shadow one of the hardcoded six below (matching
  // real Jinja, where env.globals is a plain dict the built-in six
  // themselves live in and can be reassigned) but never a plain context
  // variable, which GingerEval.pas's caller already tried before this
  // function runs at all.
  for I := 0 to High(Ctx.EnvGlobals) do
    if Ctx.EnvGlobals[I].Name = Name then
    begin
      V := Ctx.EnvGlobals[I].Value;
      Exit(True);
    end;
  if not ((Name = 'range') or (Name = 'dict') or (Name = 'cycler') or (Name = 'joiner')
    or (Name = 'namespace') or (Name = 'lipsum')) then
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
  else if Name = 'namespace' then
    V := GingerCallable(@Binder.NamespaceFn)
  else
    V := GingerCallable(@Binder.LipsumFn);
end;

end.
