unit GingerContext;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerValue;

type
  TGingerObjectArray = array of TObject;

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
  public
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
    // Temporarily removes every frame above Depth (without freeing their
    // owned objects, unlike PopFrame) and hands them back so a caller()
    // callable can render its Body against the call site's scope even
    // while invoked from deeper inside the macro's own frames (ADR-0010).
    // UnhideFrames puts them back; always pair the two in a try/finally.
    function HideFramesAbove(Depth: Integer): TGingerHiddenFrames;
    procedure UnhideFrames(const Hidden: TGingerHiddenFrames);
  end;

implementation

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

function TGingerContext.DumpFrame(FrameIndex: Integer): TGingerValue;
var
  I: Integer;
begin
  Result := GingerEmptyDict;
  if (FrameIndex < 0) or (FrameIndex > High(Frames)) then Exit;
  for I := 0 to High(FrameNames[FrameIndex]) do
    Result := GingerDictSet(Result, FrameNames[FrameIndex][I], Frames[FrameIndex][I]);
end;

end.
