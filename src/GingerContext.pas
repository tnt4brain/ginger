unit GingerContext;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, GingerValue;

type
  // A stack of name->value frames. Innermost frame (last in Frames) is
  // searched first, so a `for` loop variable shadows an outer name of the
  // same spelling and is gone the moment its frame is popped.
  TGingerContext = class
  private
    Frames: array of TGingerValueArray; // parallel to FrameNames
    FrameNames: array of array of string;
  public
    procedure PushFrame;
    procedure PopFrame;
    procedure SetVar(const Name: string; const Value: TGingerValue);
    function GetVar(const Name: string): TGingerValue;
  end;

implementation

procedure TGingerContext.PushFrame;
begin
  SetLength(Frames, Length(Frames) + 1);
  SetLength(FrameNames, Length(FrameNames) + 1);
end;

procedure TGingerContext.PopFrame;
begin
  SetLength(Frames, Length(Frames) - 1);
  SetLength(FrameNames, Length(FrameNames) - 1);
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

end.
