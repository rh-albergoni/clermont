{ Arr: lists and objects in TJson. In an app, use Clermont.Support, which brings this one }
unit Clermont.Support.Arr;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Json;

type
  { Lists and objects in TJson. Dotted paths; a number accesses a list item: 'items.0.name' }
  Arr = class
  public
    { nil if it does not exist }
    class function Get(Data: TJson; const Path: string): TJson; static;
    class function GetString(Data: TJson; const Path: string; const Default: string = ''): string; static;
    class function GetInt(Data: TJson; const Path: string; Default: Int64 = 0): Int64; static;
    class function GetFloat(Data: TJson; const Path: string; Default: Double = 0): Double; static;
    class function GetBool(Data: TJson; const Path: string; Default: Boolean = False): Boolean; static;
    class function Has(Data: TJson; const Path: string): Boolean; static;
    class function HasAny(Data: TJson; const Paths: array of string): Boolean; static;
    { Arr::set. Creates the missing levels. Data takes ownership of Value }
    class procedure Put(Data: TJson; const Path: string; Value: TJson); static; overload;
    class procedure Put(Data: TJson; const Path, Value: string); static; overload;
    class procedure Put(Data: TJson; const Path: string; Value: Int64); static; overload;
    class procedure Forget(Data: TJson; const Path: string); static;
    { new copies }
    class function Only(Data: TJson; const Keys: array of string): TJson; static;
    class function Except_(Data: TJson; const Keys: array of string): TJson; static;
    { values of each item: Pluck(list, 'user.name') }
    class function Pluck(Data: TJson; const Path: string): TJson; static;
    { nested <-> dotted keys }
    class function Dot(Data: TJson): TJson; static;
    class function Undot(Data: TJson): TJson; static;
    class function First(Data: TJson): TJson; static;
    class function Last(Data: TJson): TJson; static;
    { data_get with wildcard: DataGet(J, 'items.*.name') returns a list }
    class function DataGet(Data: TJson; const Path: string): TJson; static;
  end;

implementation

uses
  Clermont.Support.Base;

{ ---------- Arr ---------- }

function NextPart(const Path: string; var P: Integer; out Part: string): Boolean;
var
  E: Integer;
begin
  Result := P <= Length(Path);
  if not Result then Exit;
  E := P;
  while (E <= Length(Path)) and (Path[E] <> '.') do Inc(E);
  Part := Copy(Path, P, E - P);
  P := E + 1;
end;

function Child(Data: TJson; const Part: string): TJson;
var
  I, Code: Integer;
begin
  Result := nil;
  if Data = nil then Exit;
  if Data.Kind = jkObject then Exit(Data.Find(Part));
  if Data.Kind <> jkArray then Exit;
  Val(Part, I, Code);
  if (Code = 0) and (I >= 0) and (I < Data.Count) then Result := Data[I];
end;

class function Arr.Get(Data: TJson; const Path: string): TJson;
var
  P: Integer;
  Part: string;
begin
  if Path = '' then Exit(Data);
  if Data = nil then Exit(nil);
  { a key that contains a dot takes precedence }
  if Data.Kind = jkObject then
  begin
    Result := Data.Find(Path);
    if Result <> nil then Exit;
  end;
  Result := Data;
  P := 1;
  while (Result <> nil) and NextPart(Path, P, Part) do Result := Child(Result, Part);
end;

class function Arr.GetString(Data: TJson; const Path, Default: string): string;
var
  J: TJson;
begin
  J := Get(Data, Path);
  if (J = nil) or (J.Kind = jkNull) then Result := Default else Result := J.AsString;
end;

class function Arr.GetInt(Data: TJson; const Path: string; Default: Int64): Int64;
var
  J: TJson;
begin
  J := Get(Data, Path);
  if (J = nil) or not J.TryInt(Result) then Result := Default;
end;

class function Arr.GetFloat(Data: TJson; const Path: string; Default: Double): Double;
var
  J: TJson;
begin
  J := Get(Data, Path);
  if (J = nil) or not J.TryFloat(Result) then Result := Default;
end;

class function Arr.GetBool(Data: TJson; const Path: string; Default: Boolean): Boolean;
var
  J: TJson;
begin
  J := Get(Data, Path);
  if (J = nil) or (J.Kind = jkNull) then Result := Default else Result := J.AsBool;
end;

class function Arr.Has(Data: TJson; const Path: string): Boolean;
begin
  Result := (Path <> '') and (Get(Data, Path) <> nil);
end;

class function Arr.HasAny(Data: TJson; const Paths: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Paths) do
    if Has(Data, Paths[I]) then Exit(True);
  Result := False;
end;

class procedure Arr.Put(Data: TJson; const Path: string; Value: TJson);
var
  P: Integer;
  Part: string;
  Next: TJson;
begin
  P := 1;
  if not NextPart(Path, P, Part) then
    raise EJson.Create('Provide the path of the value');
  while P <= Length(Path) do
  begin
    Next := Child(Data, Part);
    if (Next = nil) or not (Next.Kind in [jkObject, jkArray]) then
    begin
      Next := TJson.New(jkObject);
      Data.Attach(Part, Next);
    end;
    Data := Next;
    NextPart(Path, P, Part);
  end;
  Data.Attach(Part, Value);
end;

class procedure Arr.Put(Data: TJson; const Path, Value: string);
begin
  Put(Data, Path, TJson.New(jkString, Value));
end;

class procedure Arr.Put(Data: TJson; const Path: string; Value: Int64);
begin
  Put(Data, Path, TJson.New(jkNumber, IntToStr(Value)));
end;

class procedure Arr.Forget(Data: TJson; const Path: string);
var
  At: Integer;
  Parent: TJson;
begin
  if (Data.Kind = jkObject) and (Data.Find(Path) <> nil) then
  begin
    Data.Remove(Path);
    Exit;
  end;
  At := LastPos('.', Path);
  if At = 0 then Parent := Data else Parent := Get(Data, Copy(Path, 1, At - 1));
  if Parent <> nil then Parent.Remove(Copy(Path, At + 1, MaxInt));
end;

class function Arr.Only(Data: TJson; const Keys: array of string): TJson;
var
  C: TJson;
begin
  Result := TJson.New(jkObject);
  C := Data.First;
  while C <> nil do
  begin
    if InList(Keys, C.Key) then Result.Attach(C.Key, C.Clone);
    C := C.Next;
  end;
end;

class function Arr.Except_(Data: TJson; const Keys: array of string): TJson;
var
  I: Integer;
begin
  Result := Data.Clone;
  for I := 0 to High(Keys) do Forget(Result, Keys[I]);
end;

class function Arr.Pluck(Data: TJson; const Path: string): TJson;
var
  C, V: TJson;
begin
  Result := TJson.New(jkArray);
  C := Data.First;
  while C <> nil do
  begin
    V := Get(C, Path);
    if V = nil then Result.Add('', TJson.New(jkNull)) else Result.Add('', V.Clone);
    C := C.Next;
  end;
end;

procedure DotInto(Data, Target: TJson; const Prefix: string);
var
  C: TJson;
  I: Integer;
  Name: string;
begin
  C := Data.First;
  I := 0;
  while C <> nil do
  begin
    if Data.Kind = jkArray then Name := Prefix + IntToStr(I) else Name := Prefix + C.Key;
    if (C.Kind in [jkObject, jkArray]) and (C.Count > 0) then DotInto(C, Target, Name + '.')
    else Target.Attach(Name, C.Clone);
    C := C.Next;
    Inc(I);
  end;
end;

class function Arr.Dot(Data: TJson): TJson;
begin
  Result := TJson.New(jkObject);
  DotInto(Data, Result, '');
end;

class function Arr.Undot(Data: TJson): TJson;
var
  C: TJson;
begin
  Result := TJson.New(jkObject);
  C := Data.First;
  while C <> nil do
  begin
    Put(Result, C.Key, C.Clone);
    C := C.Next;
  end;
end;

class function Arr.First(Data: TJson): TJson;
begin
  Result := Data.First;
end;

class function Arr.Last(Data: TJson): TJson;
begin
  if Data.Count = 0 then Result := nil else Result := Data[Data.Count - 1];
end;

procedure Collect(Data: TJson; const Path: string; P: Integer; Target: TJson);
var
  Part: string;
  C: TJson;
begin
  while (Data <> nil) and NextPart(Path, P, Part) do
    if Part = '*' then
    begin
      if not (Data.Kind in [jkArray, jkObject]) then Exit;
      C := Data.First;
      while C <> nil do
      begin
        Collect(C, Path, P, Target);
        C := C.Next;
      end;
      Exit;
    end
    else
      Data := Child(Data, Part);
  if Data = nil then Target.Add('', TJson.New(jkNull)) else Target.Add('', Data.Clone);
end;

class function Arr.DataGet(Data: TJson; const Path: string): TJson;
begin
  if Pos('*', Path) = 0 then Exit(Get(Data, Path));
  Result := TJson.New(jkArray);
  Collect(Data, Path, 1, Result);
end;

end.
