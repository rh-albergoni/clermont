{ JSON: reading into TJson (inside the scope) and writing objects through published properties.
  The layout of each class is built only once and reused. }
unit Clermont.Json;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Math, TypInfo, mormot.core.base, mormot.core.unicode, Clermont.Scope, Clermont.Nullable;

type
  EJson = class(Exception);
  { the text is not UTF-8 }
  EJsonEncoding = class(EJson);
  TJsonKind = (jkNull, jkBool, jkNumber, jkString, jkArray, jkObject);

  { vkMissing: the key is left out. vkMerge: FObj (TJson) has several fields and takes a single position }
  TValueKind = (vkNull, vkInt, vkText, vkFloat, vkDate, vkDay, vkMoney, vkBool, vkObject, vkMissing, vkMerge);

  { Accepts text, number, boolean, date, TNullable, object and nil: Obj(['id', 5, 'customer', Customer]) }
  TJsonValue = record
  private
    FKind: TValueKind;
    FInt: Int64;
    FFloat: Double;
    FText: string;
    FObj: TObject;
    procedure Start(AKind: TValueKind);
  public
    class operator := (V: Int64): TJsonValue;
    class operator := (const V: string): TJsonValue;
    class operator := (V: Double): TJsonValue;
    class operator := (V: TDateTime): TJsonValue;
    class operator := (V: Currency): TJsonValue;
    class operator := (V: Boolean): TJsonValue;
    class operator := (V: TObject): TJsonValue;
    class operator := (V: TDate): TJsonValue;
    class operator := (V: QWord): TJsonValue;
    class operator := (const V: TNullInt): TJsonValue;
    class operator := (const V: TNullInt32): TJsonValue;
    class operator := (const V: TNullFloat): TJsonValue;
    class operator := (const V: TNullMoney): TJsonValue;
    class operator := (const V: TNullText): TJsonValue;
    class operator := (const V: TNullBool): TJsonValue;
    class operator := (const V: TNullDateTime): TJsonValue;
    class operator := (const V: TNullDate): TJsonValue;
    { anything that is not text becomes text: 5 -> '5', True -> 'true' }
    function AsText: string;
    function IsText: Boolean;
    function IsNull: Boolean;
    { field that must not appear (Resource.When) }
    function IsMissing: Boolean;
    { stored object, or nil }
    function AsObject: TObject;
  end;

  TJson = class(TManaged)
  public type
    TEnum = record
      Item, Following: TJson;
      function MoveNext: Boolean;
      property Current: TJson read Item;
    end;
  private
    FRef: TObject; { object not converted yet; only becomes a tree if someone reads inside it }
    FAttached: Boolean;
    FKind: TJsonKind;
    FKey, FText: string;
    FFirst, FLast, FNext: TJson;
    FCount: Integer;
    FNumber: Double;
    FNumberState: (nsUnknown, nsOk, nsBad);
    function GetItem(I: Integer): TJson;
    function ReadFloat(out V: Double): Boolean;
    procedure Expand;
    function Outlives(Item: TJson): Boolean;
    function CloneHere(Item: TJson): TJson;
    function GetFirst: TJson;
    function GetCount: Integer;
    procedure Append(const Name: string; Item: TJson);
    function Locate(const Name: string; out Before: TJson): TJson;
    procedure Collect(P: PChar; Into: TJson);
    function Matches(const Name: string; const Names: array of string): Boolean;
  public
    { nil if it does not exist }
    function Find(const Name: string): TJson;
    { text of the value; for an object/array, the JSON itself }
    function AsString: string;
    function AsBool: Boolean;
    { 0 if it is not an integer }
    function AsInt: Int64;
    { empty or only spaces }
    function IsBlank: Boolean;
    function TryInt(out V: Int64): Boolean;
    function TryFloat(out V: Double): Boolean;
    { building JSON: J := TJson.New(jkObject); J.Add('name', TJson.New(jkString, 'x')); }
    constructor New(AKind: TJsonKind; const Text: string = '');
    procedure Add(const Name: string; Item: TJson);
    { copy of any value; an object goes in by reference }
    constructor From(const V: TJsonValue);
    { path with dots: 'items.0.name'; 'items.*.name' returns an array. nil if it does not exist }
    function Get(const Path: string): TJson;
    { writes a key, in the same place if it already exists. In a list, Name is the position; out of range, it goes to the end }
    procedure Put(const Name: string; const V: TJsonValue);
    { like Put, but Item itself goes into the tree, without a copy }
    procedure Attach(const Name: string; Item: TJson);
    procedure Remove(const Name: string);
    procedure Prepend(Item: TJson);
    { Detaches this node from its next sibling, so it can go into another tree. Save Next first; the source becomes invalid }
    function Detach: TJson;
    { reference to any object (model, list, resource); nil = null }
    constructor Wrap(O: TObject);
    { shallow copies with only the given keys, or without them }
    function Only(const Names: array of string): TJson;
    function Excluding(const Names: array of string): TJson;
    function Clone: TJson;
    { replaces the value of this node }
    procedure SetText(const S: string);
    procedure SetNull;
    { takes over the type and children of Source, which is left empty }
    procedure Assign(Source: TJson);
    property Kind: TJsonKind read FKind;
    property Key: string read FKey;
    { raw text of the value, without a copy (AsString is for general use) }
    property Text: string read FText;
    property Count: Integer read GetCount;
    { for Item in J do ...: items of the list, or values of the object (the name is in Item.Key). Nothing if J is nil }
    function GetEnumerator: TEnum;
    { the same, by hand: C := J.First; while C <> nil do C := C.Next; }
    property First: TJson read GetFirst;
    property Next: TJson read FNext;
    property Items[I: Integer]: TJson read GetItem; default;
  end;

  TJsonWriter = record
    Buf: string;
    Len: SizeInt;
    { last day written by Date: in lists it almost always repeats. 0 = none }
    Day: Integer;
    DayText: array[0..9] of Char;
    class operator Initialize(var W: TJsonWriter);
    procedure Grow(Need: SizeInt);
    procedure Raw(P: PChar; N: SizeInt); inline;
    procedure Add(const S: string); inline;
    procedure Ch(C: Char); inline;
    procedure Text(const S: string);
    procedure TextOf(P: PChar; N: SizeInt);
    procedure Int(V: Int64);
    procedure Float(V: Double);
    { integer with 4 decimal places (Currency) }
    procedure Money(V: Int64);
    { ISO 8601 in UTC: 2026-12-31T06:36:00.000000Z }
    procedure Date(V: TDateTime);
    procedure DateOnly(V: TDateTime);
    procedure Null;
    procedure Obj(O: TObject; Depth: Integer);
    function Done: string;
  end;

  { Object that decides, field by field, what goes into the JSON. Models use this. }
  TJsonRule = (jrNormal, jrSkip, jrNull);
  TJsonAware = class(TManaged)
  public
    { Index = position of the property in GetPropList }
    function JsonRule(Index: Integer): TJsonRule; virtual;
    { writes the whole object on its own and returns True; False = use the published properties }
    function WriteJson(var W: TJsonWriter; Depth: Integer): Boolean; virtual;
  end;

  { List of objects from the scope. It does not own the items: the scope does. }
  TManagedList = class(TManaged)
  protected
    FItems: array of TObject;
    FCount: Integer;
    function GetItem(I: Integer): TObject;
  public
    procedure Add(Obj: TObject);
    { keeps the first N }
    procedure Truncate(N: Integer);
    procedure Reverse;
    property Count: Integer read FCount;
    property Items[I: Integer]: TObject read GetItem; default;
  end;

var
  { Application time zone. Defaults to the system one; the app.timezone setting must replace both at boot.
    AppNow: now, in the application time zone. AppUtcOffset: minutes to ADD to UTC to get that local time (-180 = Brasilia) }
  AppNow: function: TDateTime;
  AppUtcOffset: function(Local: TDateTime): Integer;

{ Needs an open scope. Raises EJson if the text is invalid. }
function ParseJson(const S: string): TJson;
function ObjectToJson(Obj: TObject): string;
{ Obj(['message', 'ok', 'id', 5]) = {"message":"ok","id":5} }
function Obj(const Pairs: array of TJsonValue): TJson;
{ ListOf([1, 2]) = [1,2] }
function ListOf(const Items: array of TJsonValue): TJson;
function JsonNull: TJsonValue;
function JsonMissing: TJsonValue;
{ several fields in a single position of Obj([...]) }
function JsonMerge(Fields: TJson): TJsonValue;
{ date by letters: d m Y y H i s j n (the rest is output as is) }
function FormatDateChars(const Format: string; D: TDateTime): string;
function JsonString(const S: string): string;
function SnakeCase(const S: string): string;

implementation

const
  MaxDepth = 64;

{ ---------- reading ---------- }

type
  TParser = record
    P: PChar;
    procedure Fail;
    procedure Space;
    function Hex4: Cardinal;
    function Text: string;
    function Number: string;
    procedure Word(const W: string);
    function Value(Depth: Integer): TJson;
  end;

procedure TParser.Fail;
begin
  raise EJson.Create('Invalid JSON');
end;

procedure TParser.Space;
begin
  while P^ in [' ', #9, #10, #13] do Inc(P);
end;

procedure TParser.Word(const W: string);
var
  I: Integer;
begin
  for I := 1 to Length(W) do
  begin
    if P^ <> W[I] then Fail;
    Inc(P);
  end;
end;

function TParser.Hex4: Cardinal;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to 4 do
  begin
    Result := Result shl 4;
    case P^ of
      '0'..'9': Inc(Result, Ord(P^) - 48);
      'a'..'f': Inc(Result, Ord(P^) - 87);
      'A'..'F': Inc(Result, Ord(P^) - 55);
    else
      Fail;
    end;
    Inc(P);
  end;
end;

function TParser.Text: string;
var
  Start, D: PChar;
  C, L: Cardinal;
begin
  Inc(P);
  Start := P;
  while not (P^ in [#0..#31, '"', '\']) do Inc(P);
  if P^ = '"' then
  begin
    SetString(Result, Start, P - Start);
    Inc(P);
    Exit;
  end;
  { has an escape: find the end to know the maximum size }
  while P^ <> '"' do
  begin
    if P^ < ' ' then Fail;
    if P^ = '\' then
    begin
      Inc(P);
      if P^ < ' ' then Fail;
    end;
    Inc(P);
  end;
  Result := '';
  SetLength(Result, P - Start);
  D := PChar(Result);
  P := Start;
  while P^ <> '"' do
  begin
    if P^ <> '\' then
    begin
      D^ := P^;
      Inc(D); Inc(P);
      Continue;
    end;
    Inc(P, 2);
    case (P - 1)^ of
      '"', '\', '/': D^ := (P - 1)^;
      'b': D^ := #8;
      't': D^ := #9;
      'n': D^ := #10;
      'f': D^ := #12;
      'r': D^ := #13;
      'u':
        begin
          C := Hex4;
          if (C >= $DC00) and (C <= $DFFF) then Fail;
          if (C >= $D800) and (C <= $DBFF) then
          begin
            if (P^ <> '\') or ((P + 1)^ <> 'u') then Fail;
            Inc(P, 2);
            L := Hex4;
            if (L < $DC00) or (L > $DFFF) then Fail;
            C := $10000 + (C - $D800) shl 10 + (L - $DC00);
          end;
          if C < $80 then
            D^ := Chr(C)
          else if C < $800 then
          begin
            D^ := Chr($C0 or (C shr 6)); Inc(D);
            D^ := Chr($80 or (C and $3F));
          end
          else if C < $10000 then
          begin
            D^ := Chr($E0 or (C shr 12)); Inc(D);
            D^ := Chr($80 or ((C shr 6) and $3F)); Inc(D);
            D^ := Chr($80 or (C and $3F));
          end
          else
          begin
            D^ := Chr($F0 or (C shr 18)); Inc(D);
            D^ := Chr($80 or ((C shr 12) and $3F)); Inc(D);
            D^ := Chr($80 or ((C shr 6) and $3F)); Inc(D);
            D^ := Chr($80 or (C and $3F));
          end;
        end;
    else
      Fail;
    end;
    Inc(D);
  end;
  Inc(P);
  SetLength(Result, D - PChar(Result));
end;

function TParser.Number: string;
var
  Start: PChar;

  procedure Digits;
  begin
    if not (P^ in ['0'..'9']) then Fail;
    while P^ in ['0'..'9'] do Inc(P);
  end;

begin
  Start := P;
  if P^ = '-' then Inc(P);
  if P^ = '0' then Inc(P) else Digits;
  if P^ = '.' then
  begin
    Inc(P);
    Digits;
  end;
  if P^ in ['e', 'E'] then
  begin
    Inc(P);
    if P^ in ['+', '-'] then Inc(P);
    Digits;
  end;
  SetString(Result, Start, P - Start);
end;

function TParser.Value(Depth: Integer): TJson;
var
  Item: TJson;
  Name: string;
  Close: Char;
begin
  if Depth > MaxDepth then Fail;
  Space;
  Result := TJson.Create;
  case P^ of
    '"':
      begin
        Result.FKind := jkString;
        Result.FText := Text;
      end;
    '-', '0'..'9':
      begin
        Result.FKind := jkNumber;
        Result.FText := Number;
      end;
    't': begin Word('true'); Result.FKind := jkBool; Result.FText := 'true'; end;
    'f': begin Word('false'); Result.FKind := jkBool; Result.FText := 'false'; end;
    'n': Word('null');
    '{', '[':
      begin
        if P^ = '{' then
        begin
          Result.FKind := jkObject;
          Close := '}';
        end
        else
        begin
          Result.FKind := jkArray;
          Close := ']';
        end;
        Inc(P);
        Space;
        if P^ = Close then
        begin
          Inc(P);
          Exit;
        end;
        repeat
          if Result.FKind = jkObject then
          begin
            Space;
            if P^ <> '"' then Fail;
            Name := Text;
            Space;
            if P^ <> ':' then Fail;
            Inc(P);
            Item := Value(Depth + 1);
            Item.FKey := Name;
          end
          else
            Item := Value(Depth + 1);
          Item.FAttached := True;
          if Result.FLast = nil then Result.FFirst := Item
          else Result.FLast.FNext := Item;
          Result.FLast := Item;
          Inc(Result.FCount);
          Space;
          if P^ = Close then Break;
          if P^ <> ',' then Fail;
          Inc(P);
        until False;
        Inc(P);
      end;
  else
    Fail;
  end;
end;

{ without checking UTF-8: text we have just generated ourselves }
function ParseTrusted(const S: string): TJson;
var
  R: TParser;
begin
  Scope; { requires an open scope }
  R.P := PChar(S);
  Result := R.Value(0);
  R.Space;
  if R.P <> PChar(S) + Length(S) then R.Fail;
end;

function ParseJson(const S: string): TJson;
begin
  if (S <> '') and not IsValidUtf8(RawUtf8(S)) then raise EJsonEncoding.Create('Invalid JSON: the text is not UTF-8');
  Result := ParseTrusted(S);
end;

{ TJson }

constructor TJson.New(AKind: TJsonKind; const Text: string);
begin
  FKind := AKind;
  FText := Text;
end;

{ the text of numbers and dates, with dates still quoted }
function ScalarText(const V: TJsonValue): string;
var
  W: TJsonWriter;
begin
  W.Len := 0;
  W.Buf := '';
  case V.FKind of
    vkInt: W.Int(V.FInt);
    vkFloat: W.Float(V.FFloat);
    vkMoney: W.Money(V.FInt);
    vkDate: W.Date(V.FFloat);
    vkDay: W.DateOnly(V.FFloat);
  end;
  Result := W.Done;
end;

constructor TJson.From(const V: TJsonValue);
begin
  case V.FKind of
    vkNull, vkMissing, vkMerge: FKind := jkNull;
    vkText: begin FKind := jkString; FText := V.FText; end;
    vkBool: begin FKind := jkBool; if V.FInt <> 0 then FText := 'true' else FText := 'false'; end;
    vkObject:
      begin
        FRef := V.FObj;
        FKind := jkObject;
        if FRef is TJson then FKind := TJson(FRef).FKind
        else if FRef is TManagedList then FKind := jkArray;
        { a scalar needs no reference }
        if (FRef is TJson) and not (FKind in [jkArray, jkObject]) then
        begin
          FText := TJson(FRef).FText;
          FRef := nil;
        end;
      end;
  else
    FKind := jkNumber;
    FText := ScalarText(V);
    if FText = 'null' then
    begin
      FKind := jkNull;
      FText := '';
    end
    else if V.FKind in [vkDate, vkDay] then
    begin
      FKind := jkString;
      FText := Copy(FText, 2, Length(FText) - 2);
    end;
  end;
end;

{ a node can only be in one tree: if it is already in another, a reference to it goes in }
procedure TJson.Append(const Name: string; Item: TJson);
begin
  Item.FKey := Name;
  Item.FAttached := True;
  if FLast = nil then FFirst := Item else FLast.FNext := Item;
  FLast := Item;
  Inc(FCount);
end;

procedure TJson.Add(const Name: string; Item: TJson);
begin
  Expand;
  if Outlives(Item) then Append(Name, CloneHere(Item))
  else if Item.FAttached or (Item = Self) then Append(Name, Item.Clone)
  else Append(Name, Item);
end;

function TJson.Detach: TJson;
begin
  FNext := nil;
  FAttached := False;
  Result := Self;
end;

procedure TJson.Prepend(Item: TJson);
begin
  Expand;
  if Outlives(Item) then Item := CloneHere(Item)
  else if Item.FAttached or (Item = Self) then Item := Item.Clone;
  Item.FKey := '';
  Item.FAttached := True;
  Item.FNext := FFirst;
  FFirst := Item;
  if FLast = nil then FLast := Item;
  Inc(FCount);
end;

constructor TJson.Wrap(O: TObject);
var
  V: TJsonValue;
begin
  V := O;
  From(V);
end;

procedure TJson.Expand;
var
  Source, C: TJson;
  Before: TScope;
begin
  if FRef = nil then Exit;
  { the nodes stay in this tree: they must live as long as it does, even when read from inside an inner scope }
  Before := EnterScope;
  try
    if FRef is TJson then Source := TJson(FRef) else Source := ParseTrusted(ObjectToJson(FRef));
    FRef := nil;
    FKind := Source.FKind;
    FText := Source.FText;
    C := Source.First;
    while C <> nil do
    begin
      Append(C.FKey, C.Clone);
      C := C.FNext;
    end;
  finally
    SwitchScope(Before);
  end;
end;

{ was Item created in an inner scope, which closes before this tree? }
function TJson.Outlives(Item: TJson): Boolean;
var
  S: TScope;
begin
  Result := False;
  if (Item.OwnerScope = OwnerScope) or (Item.OwnerScope = nil) or (OwnerScope = nil) then Exit;
  S := Item.OwnerScope.Parent;
  while (S <> nil) and (S <> OwnerScope) do S := S.Parent;
  Result := S <> nil;
end;

function TJson.CloneHere(Item: TJson): TJson;
var
  Before: TScope;
begin
  Before := EnterScope;
  try
    { through the text: a Clone would carry along references to objects of the inner scope }
    Result := ParseTrusted(ObjectToJson(Item));
  finally
    SwitchScope(Before);
  end;
end;

{ the next one is saved first: you can remove the item inside the loop }
function TJson.TEnum.MoveNext: Boolean;
begin
  Item := Following;
  Result := Item <> nil;
  if Result then Following := Item.FNext;
end;

function TJson.GetEnumerator: TEnum;
begin
  Result.Item := nil;
  Result.Following := nil;
  if Self <> nil then Result.Following := GetFirst;
end;

function TJson.GetFirst: TJson;
begin
  if FRef <> nil then Expand;
  Result := FFirst;
end;

function TJson.GetCount: Integer;
begin
  if FRef <> nil then Expand;
  Result := FCount;
end;

function TJson.Clone: TJson;
var
  C: TJson;
begin
  Result := TJson.New(FKind, FText);
  if FRef <> nil then
  begin
    Result.FRef := FRef;
    Exit;
  end;
  C := FFirst;
  while C <> nil do
  begin
    Result.Append(C.FKey, C.Clone);
    C := C.FNext;
  end;
end;

function TJson.Locate(const Name: string; out Before: TJson): TJson;
var
  I, Code: Integer;
  C, Prev: TJson;
begin
  Before := nil;
  Result := First;
  if FKind = jkArray then
  begin
    Val(Name, I, Code);
    if (Code <> 0) or (I < 0) then Exit(nil);
    while (Result <> nil) and (I > 0) do
    begin
      Before := Result;
      Result := Result.FNext;
      Dec(I);
    end;
    Exit;
  end;
  { repeated key: the last one, the same that Find reads. Replacing the first would leave what the client sent in effect }
  C := Result;
  Result := nil;
  Prev := nil;
  while C <> nil do
  begin
    if C.FKey = Name then
    begin
      Before := Prev;
      Result := C;
    end;
    Prev := C;
    C := C.FNext;
  end;
end;

procedure TJson.Attach(const Name: string; Item: TJson);
var
  Old, Before: TJson;
begin
  if not (Kind in [jkObject, jkArray]) then raise EJson.Create('Only objects and lists hold other values');
  Old := Locate(Name, Before);
  if Old = nil then
  begin
    if FKind = jkArray then Append('', Item) else Append(Name, Item);
    Exit;
  end;
  if Item = Old then Exit;
  Item.FAttached := True;
  Item.FKey := Old.FKey;
  Item.FNext := Old.FNext;
  if Before = nil then FFirst := Item else Before.FNext := Item;
  if FLast = Old then FLast := Item;
  Old.FNext := nil;
  Old.FAttached := False;
end;

procedure TJson.Put(const Name: string; const V: TJsonValue);
var
  Item: TJson;
begin
  Item := TJson.From(V);
  if Outlives(Item) then
  begin
    Attach(Name, CloneHere(Item));
    Exit;
  end;
  { the tree now owns its own piece: changing it here does not affect the source }
  if (Item.FRef is TJson) then Item.Expand;
  Attach(Name, Item);
end;

procedure TJson.Remove(const Name: string);
var
  Old, Before: TJson;
begin
  Expand;
  repeat
    Old := Locate(Name, Before);
    if Old = nil then Exit;
    if Before = nil then FFirst := Old.FNext else Before.FNext := Old.FNext;
    if FLast = Old then FLast := Before;
    Old.FNext := nil;
    Old.FAttached := False;
    Dec(FCount);
  until FKind = jkArray; { repeated key: removes them all }
end;

function TJson.Matches(const Name: string; const Names: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Names) do
    if Names[I] = Name then Exit(True);
  Result := False;
end;

function TJson.Only(const Names: array of string): TJson;
var
  C: TJson;
begin
  Result := TJson.New(jkObject);
  C := First;
  while C <> nil do
  begin
    if Matches(C.FKey, Names) then Result.Append(C.FKey, C.Clone);
    C := C.FNext;
  end;
end;

function TJson.Excluding(const Names: array of string): TJson;
var
  C: TJson;
begin
  Result := TJson.New(jkObject);
  C := First;
  while C <> nil do
  begin
    if not Matches(C.FKey, Names) then Result.Append(C.FKey, C.Clone);
    C := C.FNext;
  end;
end;

procedure TJson.SetText(const S: string);
begin
  FRef := nil;
  FFirst := nil;
  FLast := nil;
  FCount := 0;
  FKind := jkString;
  FText := S;
  FNumberState := nsUnknown;
end;

procedure TJson.SetNull;
begin
  SetText('');
  FKind := jkNull;
end;

procedure TJson.Assign(Source: TJson);
begin
  Source.Expand;
  FRef := nil;
  FKind := Source.FKind;
  FText := Source.FText;
  FFirst := Source.FFirst;
  FLast := Source.FLast;
  FCount := Source.FCount;
  FNumberState := nsUnknown;
  Source.SetNull;
end;

{ walks the path starting at P; with * it collects the matches in Into }
procedure TJson.Collect(P: PChar; Into: TJson);
var
  C: TJson;
  Tail: string;
begin
  if P^ = #0 then
  begin
    Into.Append('', Clone);
    Exit;
  end;
  if (P^ = '*') and (P[1] in ['.', #0]) then
  begin
    Inc(P);
    if P^ = '.' then Inc(P);
    C := First;
    while C <> nil do
    begin
      C.Collect(P, Into);
      C := C.FNext;
    end;
    Exit;
  end;
  Tail := P;
  { up to the next *, a plain Get is enough }
  if Pos('*', Tail) = 0 then
  begin
    C := Get(Tail);
    if C <> nil then Into.Append('', C.Clone);
    Exit;
  end;
  C := Get(Copy(Tail, 1, Pos('*', Tail) - 2));
  if C <> nil then C.Collect(P + Pos('*', Tail) - 1, Into);
end;

function TJson.Get(const Path: string): TJson;
var
  P, Start: PChar;
  Len, I: Integer;
  C, Found: TJson;
begin
  if Pos('*', Path) > 0 then
  begin
    Result := TJson.New(jkArray);
    Collect(PChar(Path), Result);
    Exit;
  end;
  if FKind = jkObject then
  begin
    { a key with a dot in its own name wins }
    Result := Find(Path);
    if Result <> nil then Exit;
  end;
  Result := Self;
  P := PChar(Path);
  repeat
    Start := P;
    while not (P^ in [#0, '.']) do Inc(P);
    Len := P - Start;
    Found := nil;
    if Result.FKind = jkObject then
    begin
      C := Result.First;
      while C <> nil do
      begin
        if (Length(C.FKey) = Len) and (CompareByte(PChar(C.FKey)^, Start^, Len) = 0) then Found := C;
        C := C.FNext;
      end;
    end
    else if (Result.FKind = jkArray) and (Len > 0) and (Len < 9) then
    begin
      I := 0;
      while (Start < P) and (Start^ in ['0'..'9']) do
      begin
        I := I * 10 + Ord(Start^) - 48;
        Inc(Start);
      end;
      if (Start = P) and (I < Result.Count) then Found := Result.GetItem(I);
    end;
    if Found = nil then Exit(nil);
    Result := Found;
    if P^ = #0 then Exit;
    Inc(P);
  until False;
end;

{ TJsonValue }

{ field by field: Default(TJsonValue) would copy the whole record through RTTI, and this runs for every JSON value }
procedure TJsonValue.Start(AKind: TValueKind);
begin
  FKind := AKind;
  FInt := 0;
  FFloat := 0;
  FText := '';
  FObj := nil;
end;

class operator TJsonValue.:=(V: Int64): TJsonValue;
begin
  Result.Start(vkInt);
  Result.FInt := V;
end;

class operator TJsonValue.:=(const V: string): TJsonValue;
begin
  Result.Start(vkText);
  Result.FText := V;
end;

class operator TJsonValue.:=(V: Double): TJsonValue;
begin
  Result.Start(vkFloat);
  Result.FFloat := V;
end;

class operator TJsonValue.:=(V: TDateTime): TJsonValue;
begin
  Result.Start(vkDate);
  Result.FFloat := V;
end;

class operator TJsonValue.:=(V: Currency): TJsonValue;
begin
  Result.Start(vkMoney);
  Result.FInt := PInt64(@V)^;
end;

class operator TJsonValue.:=(V: Boolean): TJsonValue;
begin
  Result.Start(vkBool);
  Result.FInt := Ord(V);
end;

class operator TJsonValue.:=(V: TObject): TJsonValue;
begin
  Result.Start(vkNull);
  if V = nil then Exit;
  Result.FKind := vkObject;
  Result.FObj := V;
end;

class operator TJsonValue.:=(V: TDate): TJsonValue;
begin
  Result.Start(vkDay);
  Result.FFloat := V;
end;

class operator TJsonValue.:=(V: QWord): TJsonValue;
begin
  if V > QWord(High(Int64)) then raise EJson.Create('Number too large for JSON');
  Result := Int64(V);
end;

class operator TJsonValue.:=(const V: TNullInt): TJsonValue;
begin
  if V.IsNull then Result.Start(vkNull) else Result := V.Value;
end;

class operator TJsonValue.:=(const V: TNullInt32): TJsonValue;
begin
  if V.IsNull then Result.Start(vkNull) else Result := Int64(V.Value);
end;

class operator TJsonValue.:=(const V: TNullFloat): TJsonValue;
begin
  if V.IsNull then Result.Start(vkNull) else Result := V.Value;
  { TNullable<TDateTime> and <TDate> also end up here }
  if V.HasValue then
    if V.DataType = TypeInfo(TDateTime) then Result.FKind := vkDate
    else if V.DataType = TypeInfo(TDate) then Result.FKind := vkDay;
end;

class operator TJsonValue.:=(const V: TNullMoney): TJsonValue;
begin
  if V.IsNull then Result.Start(vkNull) else Result := V.Value;
end;

class operator TJsonValue.:=(const V: TNullText): TJsonValue;
begin
  if V.IsNull then Result.Start(vkNull) else Result := V.Value;
end;

class operator TJsonValue.:=(const V: TNullBool): TJsonValue;
begin
  if V.IsNull then Result.Start(vkNull) else Result := V.Value;
end;

class operator TJsonValue.:=(const V: TNullDateTime): TJsonValue;
begin
  if V.IsNull then Result.Start(vkNull) else Result := V.Value;
end;

class operator TJsonValue.:=(const V: TNullDate): TJsonValue;
begin
  if V.IsNull then Result.Start(vkNull) else Result := V.Value;
end;

function TJsonValue.IsMissing: Boolean;
begin
  Result := FKind = vkMissing;
end;

function JsonNull: TJsonValue;
begin
  Result.Start(vkNull);
end;

function JsonMissing: TJsonValue;
begin
  Result.Start(vkMissing);
end;

function JsonMerge(Fields: TJson): TJsonValue;
begin
  Result := Fields;
  Result.FKind := vkMerge;
end;

function TJsonValue.IsText: Boolean;
begin
  Result := FKind = vkText;
end;

function TJsonValue.IsNull: Boolean;
begin
  Result := FKind = vkNull;
end;

function TJsonValue.AsObject: TObject;
begin
  Result := FObj;
end;

function TJsonValue.AsText: string;
var
  J: TJson;
begin
  if FKind = vkText then Exit(FText);
  if FKind = vkInt then Exit(IntToStr(FInt));
  J := TJson.From(Self);
  Result := J.AsString;
end;

function Obj(const Pairs: array of TJsonValue): TJson;
var
  I: Integer;
  C: TJson;
begin
  Result := TJson.New(jkObject);
  I := 0;
  while I <= High(Pairs) do
  begin
    if Pairs[I].FKind in [vkMissing, vkMerge] then
    begin
      if Pairs[I].FKind = vkMerge then
      begin
        C := TJson(Pairs[I].FObj).First;
        while C <> nil do
        begin
          Result.Append(C.FKey, C.Clone);
          C := C.FNext;
        end;
      end;
      Inc(I);
      Continue;
    end;
    if I = High(Pairs) then raise EJson.Create('Obj expects pairs: key, value');
    if Pairs[I].FKind <> vkText then raise EJson.Create('Obj: the key must be text');
    if Pairs[I + 1].FKind <> vkMissing then Result.Append(Pairs[I].FText, TJson.From(Pairs[I + 1]));
    Inc(I, 2);
  end;
end;

function ListOf(const Items: array of TJsonValue): TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkArray);
  for I := 0 to High(Items) do
    if Items[I].FKind <> vkMissing then Result.Append('', TJson.From(Items[I]));
end;

{ TJsonAware }

function TJsonAware.WriteJson(var W: TJsonWriter; Depth: Integer): Boolean;
begin
  Result := False;
end;

function TJsonAware.JsonRule(Index: Integer): TJsonRule;
begin
  Result := jrNormal;
end;

function TJson.Find(const Name: string): TJson;
var
  C: TJson;
begin
  { repeated key: the last one wins, as in JavaScript }
  Result := nil;
  if FKind <> jkObject then Exit;
  C := First;
  while C <> nil do
  begin
    if C.FKey = Name then Result := C;
    C := C.FNext;
  end;
end;

function TJson.GetItem(I: Integer): TJson;
begin
  if (I < 0) or (I >= Count) then
    raise ERangeError.CreateFmt('Index %d out of the array bounds', [I]);
  Result := FFirst;
  while I > 0 do
  begin
    Result := Result.FNext;
    Dec(I);
  end;
end;

function TJson.AsString: string;
begin
  if FKind in [jkArray, jkObject] then Result := ObjectToJson(Self)
  else Result := FText;
end;

function TJson.AsInt: Int64;
begin
  if not TryInt(Result) then Result := 0;
end;

function TJson.AsBool: Boolean;
begin
  Result := (FText = 'true') or (FText = '1');
end;

function TJson.TryInt(out V: Int64): Boolean;
var
  Code, I: Integer;
begin
  V := 0;
  if not (FKind in [jkNumber, jkString]) or (FText = '') then Exit(False);
  for I := 1 to Length(FText) do
    if not (FText[I] in ['0'..'9']) and not ((I = 1) and (FText[I] = '-')) then Exit(False);
  Val(FText, V, Code);
  Result := Code = 0;
end;

function TJson.IsBlank: Boolean;
var
  C: Char;
begin
  for C in FText do
    if C > ' ' then Exit(False);
  Result := True;
end;

function TJson.TryFloat(out V: Double): Boolean;
begin
  if FNumberState = nsUnknown then
    if ReadFloat(FNumber) then FNumberState := nsOk
    else FNumberState := nsBad;
  Result := FNumberState = nsOk;
  if Result then V := FNumber else V := 0;
end;

function TJson.ReadFloat(out V: Double): Boolean;
const
  Pow10: array[0..15] of Double = (1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9,
    1e10, 1e11, 1e12, 1e13, 1e14, 1e15);
var
  Code, Digits, Decimals: Integer;
  E: Extended;
  M: Int64;
  P: PChar;
  Dot: Boolean;
begin
  V := 0;
  if not (FKind in [jkNumber, jkString]) or (FText = '') then Exit(False);
  { up to 15 digits: integer / power of 10 is exact and avoids Val }
  P := PChar(FText);
  if P^ = '-' then Inc(P);
  M := 0; Digits := 0; Decimals := 0; Dot := False;
  while (P^ in ['0'..'9']) or ((P^ = '.') and not Dot) do
  begin
    if P^ = '.' then Dot := True
    else
    begin
      Inc(Digits);
      if Digits > 15 then Break;
      if Dot then Inc(Decimals);
      M := M * 10 + Ord(P^) - 48;
    end;
    Inc(P);
  end;
  if (P^ = #0) and (Digits > 0) and (Dot = (Decimals > 0)) then
  begin
    V := M;
    V := V / Pow10[Decimals];
    if FText[1] = '-' then V := -V;
    Exit(True);
  end;
  try
    { reads as Extended and checks before converting: 1e999 does not fit in a Double }
    Val(FText, E, Code);
    Result := (Code = 0) and not IsNan(E) and (Abs(E) <= MaxDouble);
    if Result then V := E;
  except
    on EMathError do Result := False; { e.g. 1e999 }
  end;
end;

{ TManagedList }

function TManagedList.GetItem(I: Integer): TObject;
begin
  if (I < 0) or (I >= FCount) then
    raise ERangeError.CreateFmt('Index %d out of the list bounds', [I]);
  Result := FItems[I];
end;

procedure TManagedList.Add(Obj: TObject);
begin
  if FCount = Length(FItems) then
    SetLength(FItems, FCount * 2 + 8);
  FItems[FCount] := Obj;
  Inc(FCount);
end;

procedure TManagedList.Truncate(N: Integer);
begin
  if N < 0 then N := 0;
  if N < FCount then FCount := N;
end;

procedure TManagedList.Reverse;
var
  I: Integer;
  O: TObject;
begin
  for I := 0 to FCount div 2 - 1 do
  begin
    O := FItems[I];
    FItems[I] := FItems[FCount - 1 - I];
    FItems[FCount - 1 - I] := O;
  end;
end;

{ ---------- writing ---------- }

type
  TFieldKind = (fkInt32, fkInt64, fkText, fkDouble, fkMoney, fkDate, fkDateOnly, fkBool, fkEnum, fkClass,
    fkAnyInt, fkAnyQWord, fkAnyText, fkAnyWide, fkAnyFloat);

  TField = record
    Prefix: string; { already with quotes and colon }
    Kind: TFieldKind;
    Direct: Boolean; { reads the field directly, without a getter }
    Offset: PtrUInt;
    Info: PPropInfo;
  end;

  PShape = ^TShape;
  TShape = record
    Cls: TClass;
    Fields: array of TField;
    Next: PShape;
  end;

var
  Shapes: array[0..255] of PShape;
  ShapeLock: TRTLCriticalSection;
  Dot: TFormatSettings;

class operator TJsonWriter.Initialize(var W: TJsonWriter);
begin
  W.Len := 0;
  W.Day := 0;
end;

procedure TJsonWriter.Grow(Need: SizeInt);
begin
  SetLength(Buf, (Length(Buf) + Need) * 2 + 512);
end;

procedure TJsonWriter.Raw(P: PChar; N: SizeInt);
begin
  if Len + N > Length(Buf) then Grow(N);
  Move(P^, (PChar(Pointer(Buf)) + Len)^, N);
  Inc(Len, N);
end;

procedure TJsonWriter.Add(const S: string);
begin
  if S <> '' then Raw(Pointer(S), Length(S));
end;

procedure TJsonWriter.Ch(C: Char);
begin
  if Len >= Length(Buf) then Grow(1);
  (PChar(Pointer(Buf)) + Len)^ := C;
  Inc(Len);
end;

procedure TJsonWriter.Text(const S: string);
begin
  TextOf(PChar(S), Length(S));
end;

procedure TJsonWriter.TextOf(P: PChar; N: SizeInt);
const
  Hex: array[0..15] of Char = '0123456789abcdef';
var
  Start, Stop: PChar;
begin
  Ch('"');
  Stop := P + N;
  Start := P;
  while P < Stop do
  begin
    if not (P^ in [#0..#31, '"', '\']) then
    begin
      Inc(P);
      Continue;
    end;
    Raw(Start, P - Start);
    Ch('\');
    case P^ of
      '"', '\': Ch(P^);
      #8: Ch('b');
      #9: Ch('t');
      #10: Ch('n');
      #12: Ch('f');
      #13: Ch('r');
    else
      Add('u00');
      Ch(Hex[Ord(P^) shr 4]);
      Ch(Hex[Ord(P^) and 15]);
    end;
    Inc(P);
    Start := P;
  end;
  Raw(Start, P - Start);
  Ch('"');
end;

procedure TJsonWriter.Int(V: Int64);
var
  B: array[0..23] of Char;
  I: Integer;
  Q: QWord;
begin
  if V < 0 then Q := QWord(-(V + 1)) + 1 else Q := V;
  I := 24;
  repeat
    Dec(I);
    B[I] := Chr(48 + Q mod 10);
    Q := Q div 10;
  until Q = 0;
  if V < 0 then
  begin
    Dec(I);
    B[I] := '-';
  end;
  Raw(@B[I], 24 - I);
end;

procedure TJsonWriter.Money(V: Int64);
var
  Q: QWord;
  D: Integer;
  F: array[0..3] of Char;
begin
  if V < 0 then
  begin
    Ch('-');
    Q := QWord(-(V + 1)) + 1;
  end
  else
    Q := V;
  Int(Q div 10000);
  D := Q mod 10000;
  if D = 0 then Exit;
  F[0] := Chr(48 + D div 1000);
  F[1] := Chr(48 + D div 100 mod 10);
  F[2] := Chr(48 + D div 10 mod 10);
  F[3] := Chr(48 + D mod 10);
  D := 4;
  while F[D - 1] = '0' do Dec(D);
  Ch('.');
  Raw(@F[0], D);
end;

procedure TJsonWriter.Null;
begin
  Raw('null', 4);
end;

function TJsonWriter.Done: string;
begin
  SetLength(Buf, Len);
  Result := Buf;
end;

{ days since 1899-12-30 -> year, month and day, without the DecodeDate tables }
procedure SplitDays(Days: Integer; out Y, M, D: Integer);
var
  Was, Doe, Yoe, Doy, Mp: Integer;
begin
  Inc(Days, 693899); { since 0000-03-01 }
  Was := Days div 146097;
  Doe := Days - Was * 146097;
  Yoe := (Doe - Doe div 1460 + Doe div 36524 - Doe div 146096) div 365;
  Doy := Doe - (365 * Yoe + Yoe div 4 - Yoe div 100);
  Mp := (5 * Doy + 2) div 153;
  D := Doy - (153 * Mp + 2) div 5 + 1;
  M := Mp + 3;
  if M > 12 then Dec(M, 12);
  Y := Yoe + Was * 400;
  if M <= 2 then Inc(Y);
end;

procedure PutDate(P: PChar; Days: Integer);
var
  Y, M, D: Integer;
begin
  SplitDays(Days, Y, M, D);
  P[0] := Chr(48 + Y div 1000 mod 10); P[1] := Chr(48 + Y div 100 mod 10);
  P[2] := Chr(48 + Y div 10 mod 10); P[3] := Chr(48 + Y mod 10);
  P[4] := '-';
  P[5] := Chr(48 + M div 10); P[6] := Chr(48 + M mod 10);
  P[7] := '-';
  P[8] := Chr(48 + D div 10); P[9] := Chr(48 + D mod 10);
end;

procedure TJsonWriter.DateOnly(V: TDateTime);
var
  B: array[0..11] of Char;
begin
  if V = 0 then
  begin
    Null;
    Exit;
  end;
  B[0] := '"';
  PutDate(@B[1], Trunc(V));
  B[11] := '"';
  Raw(@B[0], 12);
end;

procedure TJsonWriter.Float(V: Double);
var
  R: Int64;
  S: string;
  Back: Double;
  Code: Integer;
begin
  if IsNan(V) or IsInfinite(V) then
  begin
    Add('null');
    Exit;
  end;
  { fast path: up to 4 decimal places (money), only when exact }
  if Abs(V) < 1e11 then
  begin
    R := Round(V * 10000);
    Back := R;
    Back := Back / 10000;
    if Back = V then
    begin
      Money(R);
      Exit;
    end;
  end;
  Back := 0;
  if Abs(V) < 1e300 then
  begin
    S := FloatToStrF(V, ffGeneral, 15, 0, Dot);
    Val(S, Back, Code);
  end;
  if Back <> V then S := FloatToStrF(V, ffGeneral, 17, 0, Dot);
  Add(S);
end;

procedure TJsonWriter.Date(V: TDateTime);
var
  Ms: Int64;
  Days, T, F, X: Integer;
  P: PChar;
begin
  if V = 0 then
  begin
    Null;
    Exit;
  end;
  { in exact milliseconds, so rounding does not shift the second }
  Days := Trunc(V);
  T := Round(Abs(V - Days) * 86400000);
  X := AppUtcOffset(V);
  if X <> 0 then Dec(T, X * 60000);
  if (T < 0) or (T >= 86400000) then
  begin
    Ms := Int64(Days) * 86400000 + T;
    Days := Ms div 86400000;
    T := Ms - Int64(Days) * 86400000;
    if T < 0 then
    begin
      Inc(T, 86400000);
      Dec(Days);
    end;
  end;
  if (Days <> Day) or (Day = 0) then
  begin
    PutDate(@DayText[0], Days);
    Day := Days;
  end;
  if Len + 29 > Length(Buf) then Grow(29);
  P := Pointer(Buf) + Len;
  Inc(Len, 29);
  P[0] := '"';
  Move(DayText[0], P[1], 10);
  F := T div 1000;
  T := T - F * 1000; { milliseconds }
  X := F div 3600;
  F := F - X * 3600;
  P[11] := 'T'; P[12] := Chr(48 + X div 10); P[13] := Chr(48 + X mod 10);
  X := F div 60;
  F := F - X * 60;
  P[14] := ':'; P[15] := Chr(48 + X div 10); P[16] := Chr(48 + X mod 10);
  P[17] := ':'; P[18] := Chr(48 + F div 10); P[19] := Chr(48 + F mod 10);
  P[20] := '.'; P[21] := '0'; P[22] := '0'; P[23] := '0';
  if T <> 0 then
  begin
    P[21] := Chr(48 + T div 100); P[22] := Chr(48 + T div 10 mod 10); P[23] := Chr(48 + T mod 10);
  end;
  P[24] := '0'; P[25] := '0'; P[26] := '0'; P[27] := 'Z'; P[28] := '"';
end;

function FormatDateChars(const Format: string; D: TDateTime): string;
var
  Y, M, Day, H, N, S, Ms: Word;
  C: Char;

  procedure Put(V, Digits: Integer);
  var
    T: string;
  begin
    Str(V, T);
    while Length(T) < Digits do T := '0' + T;
    Result := Result + T;
  end;

begin
  Result := '';
  DecodeDate(D, Y, M, Day);
  DecodeTime(D, H, N, S, Ms);
  for C in Format do
    case C of
      'd': Put(Day, 2);
      'j': Put(Day, 1);
      'm': Put(M, 2);
      'n': Put(M, 1);
      'Y': Put(Y, 4);
      'y': Put(Y mod 100, 2);
      'H': Put(H, 2);
      'i': Put(N, 2);
      's': Put(S, 2);
      'v': Put(Ms, 3);
    else
      Result := Result + C;
    end;
end;

function SnakeCase(const S: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    if S[I] in ['A'..'Z'] then
    begin
      if (I > 1) and not (S[I - 1] in ['A'..'Z', '_']) then
        Result := Result + '_';
      Result := Result + LowerCase(S[I]);
    end
    else
      Result := Result + S[I];
end;

function BuildShape(C: TClass): PShape;
var
  Props: PPropList;
  I, N: Integer;
  P: PPropInfo;
  F: ^TField;
begin
  if C.ClassInfo = nil then
    raise EJson.CreateFmt('%s has no published properties', [C.ClassName]);
  New(Result);
  try
    Result^.Cls := C;
    Result^.Next := nil;
    Props := nil;
    N := GetPropList(PTypeInfo(C.ClassInfo), Props);
    try
      SetLength(Result^.Fields, N);
      for I := 0 to N - 1 do
      begin
        P := Props^[I];
        F := @Result^.Fields[I];
          F^.Info := P;
          F^.Prefix := '"' + SnakeCase(P^.Name) + '":';
          F^.Direct := (P^.PropProcs and 3) = ptField;
          F^.Offset := PtrUInt(P^.GetProc);
          case P^.PropType^.Kind of
            tkInteger:
              if F^.Direct and (GetTypeData(P^.PropType)^.OrdType = otSLong) then F^.Kind := fkInt32
              else F^.Kind := fkAnyInt;
            tkInt64: if F^.Direct then F^.Kind := fkInt64 else F^.Kind := fkAnyInt;
            tkQWord: F^.Kind := fkAnyQWord;
            tkBool: F^.Kind := fkBool;
            tkEnumeration: F^.Kind := fkEnum;
            tkAString: if F^.Direct then F^.Kind := fkText else F^.Kind := fkAnyText;
            tkSString, tkLString: F^.Kind := fkAnyText;
            tkWString, tkUString: F^.Kind := fkAnyWide;
            tkFloat:
              if P^.PropType = TypeInfo(TDateTime) then F^.Kind := fkDate
              else if P^.PropType = TypeInfo(TDate) then F^.Kind := fkDateOnly
              else if F^.Direct and (GetTypeData(P^.PropType)^.FloatType = ftCurr) then F^.Kind := fkMoney
              else if F^.Direct and (GetTypeData(P^.PropType)^.FloatType = ftDouble) then F^.Kind := fkDouble
              else F^.Kind := fkAnyFloat;
            tkClass: F^.Kind := fkClass;
          else
            raise EJson.CreateFmt('%s.%s: type not supported in JSON', [C.ClassName, P^.Name]);
          end;
      end;
    finally
      if Props <> nil then FreeMem(Props);
    end;
  except
    Dispose(Result);
    raise;
  end;
end;

{ Lock-free read: a published layout never changes or leaves the list }
function ShapeOf(C: TClass): PShape;
var
  H: Integer;
begin
  H := (PtrUInt(C) shr 4) and 255;
  Result := Shapes[H];
  while Result <> nil do
  begin
    if Result^.Cls = C then Exit;
    Result := Result^.Next;
  end;
  EnterCriticalSection(ShapeLock);
  try
    Result := Shapes[H];
    while Result <> nil do
    begin
      if Result^.Cls = C then Exit;
      Result := Result^.Next;
    end;
    Result := BuildShape(C);
    Result^.Next := Shapes[H];
    WriteBarrier;
    Shapes[H] := Result;
  finally
    LeaveCriticalSection(ShapeLock);
  end;
end;

procedure TJsonWriter.Obj(O: TObject; Depth: Integer);
var
  I: Integer;
  S: PShape;
  L: TManagedList;
  J: TJson;
  F: ^TField;
  A: Pointer;
  Aware, First, IsTree: Boolean;
  Rule: TJsonRule;
begin
  if O = nil then
  begin
    Add('null');
    Exit;
  end;
  if Depth > MaxDepth + 1 then
    raise EJson.Create('Circular reference while generating JSON');

  IsTree := O.ClassType = TJson; { the most common case, without climbing the hierarchy }
  if not IsTree and (O is TManagedList) then
  begin
    L := TManagedList(O);
    Ch('[');
    for I := 0 to L.FCount - 1 do
    begin
      if I > 0 then Ch(',');
      Obj(L.FItems[I], Depth + 1);
    end;
    Ch(']');
    Exit;
  end;

  if IsTree or (O is TJson) then
  begin
    J := TJson(O);
    if J.FRef <> nil then
    begin
      Obj(J.FRef, Depth + 1);
      Exit;
    end;
    case J.FKind of
      jkNull: Add('null');
      jkBool, jkNumber: Add(J.FText);
      jkString: Text(J.FText);
      jkArray, jkObject:
        begin
          if J.FKind = jkArray then Ch('[') else Ch('{');
          J := J.FFirst;
          while J <> nil do
          begin
            if J <> TJson(O).FFirst then Ch(',');
            if TJson(O).FKind = jkObject then
            begin
              Text(J.FKey);
              Ch(':');
            end;
            Obj(J, Depth + 1);
            J := J.FNext;
          end;
          if TJson(O).FKind = jkArray then Ch(']') else Ch('}');
        end;
    end;
    Exit;
  end;

  Aware := O is TJsonAware;
  if Aware and TJsonAware(O).WriteJson(Self, Depth) then Exit;
  S := ShapeOf(O.ClassType);
  First := True;
  Ch('{');
  for I := 0 to High(S^.Fields) do
  begin
    F := @S^.Fields[I];
    if Aware then Rule := TJsonAware(O).JsonRule(I) else Rule := jrNormal;
    if Rule = jrSkip then Continue;
    if First then First := False else Ch(',');
    Add(F^.Prefix);
    if Rule = jrNull then
    begin
      Null;
      Continue;
    end;
    A := Pointer(O) + F^.Offset; { only valid when Direct }
    case F^.Kind of
      fkInt32: Int(PLongint(A)^);
      fkInt64: Int(PInt64(A)^);
      fkText: Text(PAnsiString(A)^);
      fkDouble: Float(PDouble(A)^);
      fkMoney: Money(PInt64(A)^);
      fkDateOnly: DateOnly(GetFloatProp(O, F^.Info));
      fkDate: Date(GetFloatProp(O, F^.Info));
      fkBool: if GetOrdProp(O, F^.Info) <> 0 then Add('true') else Add('false');
      fkEnum: Text(GetEnumProp(O, F^.Info));
      fkClass: Obj(GetObjectProp(O, F^.Info), Depth + 1);
      fkAnyInt: Int(GetInt64Prop(O, F^.Info));
      fkAnyQWord: Add(UIntToStr(QWord(GetInt64Prop(O, F^.Info))));
      fkAnyText: Text(GetStrProp(O, F^.Info));
      fkAnyWide: Text(UTF8Encode(GetUnicodeStrProp(O, F^.Info)));
      fkAnyFloat: Float(GetFloatProp(O, F^.Info));
    end;
  end;
  Ch('}');
end;

function ObjectToJson(Obj: TObject): string;
var
  W: TJsonWriter;
begin
  W.Len := 0;
  SetLength(W.Buf, 512);
  W.Obj(Obj, 0);
  SetLength(W.Buf, W.Len);
  Result := W.Buf;
end;

function JsonString(const S: string): string;
var
  W: TJsonWriter;
begin
  W.Len := 0;
  SetLength(W.Buf, Length(S) + 16);
  W.Text(S);
  SetLength(W.Buf, W.Len);
  Result := W.Buf;
end;

{ ---------- time zone ---------- }

var
  SystemOffset: Integer;

function SystemNow: TDateTime;
begin
  Result := Now;
end;

function SystemUtcOffset(Local: TDateTime): Integer;
begin
  Result := SystemOffset;
end;

procedure FreeShapes;
var
  I: Integer;
  S: PShape;
begin
  for I := 0 to High(Shapes) do
    while Shapes[I] <> nil do
    begin
      S := Shapes[I];
      Shapes[I] := S^.Next;
      Dispose(S);
    end;
end;

initialization
  InitCriticalSection(ShapeLock);
  SystemOffset := -GetLocalTimeOffset;
  AppNow := @SystemNow;
  AppUtcOffset := @SystemUtcOffset;
  Dot := DefaultFormatSettings;
  Dot.DecimalSeparator := '.';

finalization
  FreeShapes;
  DoneCriticalSection(ShapeLock);

end.
