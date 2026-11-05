{ Copyright (c) 2026 Sergei Pechenko. BSD 3-Clause License -- see LICENSE. }
unit GingerRtti;

{$mode objfpc}{$H+}

// ADR-0055: a deliberate Ginger-only extension, not a Jinja2 parity item --
// there is no RTTI in Python to ground-truth against. GingerFromObject
// snapshots Obj's published properties into a plain gvDict at the moment
// it's called (not a live view -- see the ADR's Consequences); every
// existing dict/list filter, iteration, and display path then applies to
// it for free, with zero changes to GingerEval.pas or anywhere else in
// the engine.

interface

uses
  Classes, TypInfo, GingerValue;

function GingerFromObject(Obj: TObject; MaxDepth: Integer = 3): TGingerValue;

implementation

function GingerFromStrings(S: TStrings): TGingerValue;
var
  Items: TGingerValueArray;
  I: Integer;
begin
  SetLength(Items, S.Count);
  for I := 0 to S.Count - 1 do
    Items[I] := GingerStr(S[I]);
  Result := GingerList(Items);
end;

function GingerFromObject(Obj: TObject; MaxDepth: Integer = 3): TGingerValue;
var
  PropList: PPropList;
  Count, I: Integer;
  PropInfo: PPropInfo;
  Kind: TTypeKind;
  Sub: TObject;
  Val: TGingerValue;
  HaveVal: Boolean;
begin
  if Obj = nil then
    Exit(GingerNone);
  // Depth is the only recursion guard (no visited-object cycle
  // detection) -- a self-referencing object graph still terminates,
  // just as a deeply (not infinitely) nested dict, since Pascal object
  // graphs are typically shallow trees, not Python-style arbitrary
  // cycles. Logged as a known simplification, not silently assumed.
  if MaxDepth <= 0 then
    Exit(GingerStr('<' + Obj.ClassName + '>'));

  Result := GingerEmptyDict;
  Count := GetPropList(Obj, PropList);
  try
    for I := 0 to Count - 1 do
    begin
      PropInfo := PropList^[I];
      Kind := PropInfo^.PropType^.Kind;
      HaveVal := True;
      case Kind of
        tkInteger, tkInt64, tkQWord:
          Val := GingerInt(GetOrdProp(Obj, PropInfo));
        tkBool:
          Val := GingerBool(GetOrdProp(Obj, PropInfo) <> 0);
        tkFloat:
          Val := GingerFloat(GetFloatProp(Obj, PropInfo));
        tkChar, tkWChar:
          Val := GingerStr(Chr(GetOrdProp(Obj, PropInfo)));
        tkSString, tkLString, tkAString, tkWString, tkUString:
          Val := GingerStr(GetStrProp(Obj, PropInfo));
        // Printed as the raw Pascal identifier (e.g. "psActive"), not a
        // cleaned-up label -- no naming convention exists to derive one.
        tkEnumeration:
          Val := GingerStr(GetEnumProp(Obj, PropInfo));
        tkClass:
          begin
            Sub := GetObjectProp(Obj, PropInfo);
            if Sub is TStrings then
              Val := GingerFromStrings(TStrings(Sub))
            else
              Val := GingerFromObject(Sub, MaxDepth - 1);
          end;
      else
        // Unsupported kinds (tkMethod, tkDynArray, tkSet, tkRecord, ...)
        // are skipped, not raised -- a published property Ginger can't
        // represent yet is simply absent from the dict, matching how an
        // Undefined context variable behaves rather than erroring out a
        // whole object conversion over one field.
        HaveVal := False;
      end;
      if HaveVal then
        Result := GingerDictSet(Result, PropInfo^.Name, Val);
    end;
  finally
    FreeMem(PropList);
  end;
end;

end.
