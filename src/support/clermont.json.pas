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
    class operator := (Value: Int64): TJsonValue;
    class operator := (const Value: string): TJsonValue;
    class operator := (Float: Double): TJsonValue;
    class operator := (Float: TDateTime): TJsonValue;
    class operator := (Amount: Currency): TJsonValue;
    class operator := (Flag: Boolean): TJsonValue;
    class operator := (Instance: TObject): TJsonValue;
    class operator := (Day: TDate): TJsonValue;
    class operator := (Value: QWord): TJsonValue;
    class operator := (const NullInt: TNullInt): TJsonValue;
    class operator := (const NullInt: TNullInt32): TJsonValue;
    class operator := (const NullFloat: TNullFloat): TJsonValue;
    class operator := (const NullMoney: TNullMoney): TJsonValue;
    class operator := (const NullText: TNullText): TJsonValue;
    class operator := (const NullBool: TNullBool): TJsonValue;
    class operator := (const DateTime: TNullDateTime): TJsonValue;
    class operator := (const NullDate: TNullDate): TJsonValue;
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
    function GetItem(Index: Integer): TJson;
    function ReadFloat(out Number: Double): Boolean;
    procedure Expand;
    function Outlives(Item: TJson): Boolean;
    function CloneHere(Item: TJson): TJson;
    function GetFirst: TJson;
    function GetCount: Integer;
    procedure Append(const Name: string; Item: TJson);
    function Locate(const Name: string; out Before: TJson): TJson;
    procedure Collect(ACursor: PChar; Into: TJson);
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
    function TryInt(out Value: Int64): Boolean;
    function TryFloat(out Number: Double): Boolean;
    { building JSON: Json := TJson.New(jkObject); Json.Add('name', TJson.New(jkString, 'x')); }
    constructor New(AKind: TJsonKind; const Text: string = '');
    procedure Add(const Name: string; Item: TJson);
    { copy of any value; an object goes in by reference }
    constructor From(const Value: TJsonValue);
    { path with dots: 'items.0.name'; 'items.*.name' returns an array. nil if it does not exist }
    function Get(const Path: string): TJson;
    { writes a key, in the same place if it already exists. In a list, Name is the position; out of range, it goes to the end }
    procedure Put(const Name: string; const Value: TJsonValue);
    { like Put, but Item itself goes into the tree, without a copy }
    procedure Attach(const Name: string; Item: TJson);
    procedure Remove(const Name: string);
    procedure Prepend(Item: TJson);
    { Detaches this node from its next sibling, so it can go into another tree. Save Next first; the source becomes invalid }
    function Detach: TJson;
    { reference to any object (model, list, resource); nil = null }
    constructor Wrap(Instance: TObject);
    { shallow copies with only the given keys, or without them }
    function Only(const Names: array of string): TJson;
    function Excluding(const Names: array of string): TJson;
    function Clone: TJson;
    { replaces the value of this node }
    procedure SetText(const Content: string);
    procedure SetNull;
    { takes over the type and children of Source, which is left empty }
    procedure Assign(Source: TJson);
    property Kind: TJsonKind read FKind;
    property Key: string read FKey;
    { raw text of the value, without a copy (AsString is for general use) }
    property Text: string read FText;
    property Count: Integer read GetCount;
    { for Item in Json do ...: items of the list, or values of the object (the name is in Item.Key). Nothing if Json is nil }
    function GetEnumerator: TEnum;
    { the same, by hand: Child := Json.First; while Child <> nil do Child := Child.Next; }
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
    class operator Initialize(var Writer: TJsonWriter);
    procedure Grow(Need: SizeInt);
    procedure Raw(ACursor: PChar; Count: SizeInt); inline;
    procedure Add(const Content: string); inline;
    procedure Ch(Character: Char); inline;
    procedure Text(const Content: string);
    procedure TextOf(ACursor: PChar; Count: SizeInt);
    procedure Int(Value: Int64);
    procedure Float(Number: Double);
    { integer with 4 decimal places (Currency) }
    procedure Money(Value: Int64);
    { ISO 8601 in UTC: 2026-12-31T06:36:00.000000Z }
    procedure Date(Moment: TDateTime);
    procedure DateOnly(Moment: TDateTime);
    procedure Null;
    procedure Obj(Instance: TObject; Depth: Integer);
    function Done: string;
  end;

  { Object that decides, field by field, what goes into the JSON. Models use this. }
  TJsonRule = (jrNormal, jrSkip, jrNull);
  TJsonAware = class(TManaged)
  public
    { Index = position of the property in GetPropList }
    function JsonRule(Index: Integer): TJsonRule; virtual;
    { writes the whole object on its own and returns True; False = use the published properties }
    function WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean; virtual;
  end;

  { List of objects from the scope. It does not own the items: the scope does. }
  TManagedList = class(TManaged)
  protected
    FItems: array of TObject;
    FCount: Integer;
    function GetItem(Index: Integer): TObject;
  public
    procedure Add(Obj: TObject);
    { keeps the first Number }
    procedure Truncate(Number: Integer);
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
function ParseJson(const Text: string): TJson;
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
function FormatDateChars(const Format: string; Moment: TDateTime): string;
function JsonString(const Text: string): string;
function SnakeCase(const Text: string): string;

implementation

const
  MaxDepth = 64;

{ ---------- reading ---------- }

type
  TParser = record
    Cursor: PChar;
    procedure Fail;
    procedure Space;
    function Hex4: Cardinal;
    function Text: string;
    function Number: string;
    procedure Word(const Term: string);
    function Value(Depth: Integer): TJson;
  end;

procedure TParser.Fail;
begin
  raise EJson.Create('Invalid JSON');
end;

procedure TParser.Space;
begin
  while Cursor^ in [' ', #9, #10, #13] do Inc(Cursor);
end;

procedure TParser.Word(const Term: string);
var
  I: Integer;
begin
  for I := 1 to Length(Term) do
  begin
    if Cursor^ <> Term[I] then Fail;
    Inc(Cursor);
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
    case Cursor^ of
      '0'..'9': Inc(Result, Ord(Cursor^) - 48);
      'a'..'f': Inc(Result, Ord(Cursor^) - 87);
      'A'..'F': Inc(Result, Ord(Cursor^) - 55);
    else
      Fail;
    end;
    Inc(Cursor);
  end;
end;

function TParser.Text: string;
var
  Start, Scan: PChar;
  Code, Size: Cardinal;
begin
  Inc(Cursor);
  Start := Cursor;
  while not (Cursor^ in [#0..#31, '"', '\']) do Inc(Cursor);
  if Cursor^ = '"' then
  begin
    SetString(Result, Start, Cursor - Start);
    Inc(Cursor);
    Exit;
  end;
  { has an escape: find the end to know the maximum size }
  while Cursor^ <> '"' do
  begin
    if Cursor^ < ' ' then Fail;
    if Cursor^ = '\' then
    begin
      Inc(Cursor);
      if Cursor^ < ' ' then Fail;
    end;
    Inc(Cursor);
  end;
  Result := '';
  SetLength(Result, Cursor - Start);
  Scan := PChar(Result);
  Cursor := Start;
  while Cursor^ <> '"' do
  begin
    if Cursor^ <> '\' then
    begin
      Scan^ := Cursor^;
      Inc(Scan); Inc(Cursor);
      Continue;
    end;
    Inc(Cursor, 2);
    case (Cursor - 1)^ of
      '"', '\', '/': Scan^ := (Cursor - 1)^;
      'b': Scan^ := #8;
      't': Scan^ := #9;
      'n': Scan^ := #10;
      'f': Scan^ := #12;
      'r': Scan^ := #13;
      'u':
        begin
          Code := Hex4;
          if (Code >= $DC00) and (Code <= $DFFF) then Fail;
          if (Code >= $D800) and (Code <= $DBFF) then
          begin
            if (Cursor^ <> '\') or ((Cursor + 1)^ <> 'u') then Fail;
            Inc(Cursor, 2);
            Size := Hex4;
            if (Size < $DC00) or (Size > $DFFF) then Fail;
            Code := $10000 + (Code - $D800) shl 10 + (Size - $DC00);
          end;
          if Code < $80 then
            Scan^ := Chr(Code)
          else if Code < $800 then
          begin
            Scan^ := Chr($C0 or (Code shr 6)); Inc(Scan);
            Scan^ := Chr($80 or (Code and $3F));
          end
          else if Code < $10000 then
          begin
            Scan^ := Chr($E0 or (Code shr 12)); Inc(Scan);
            Scan^ := Chr($80 or ((Code shr 6) and $3F)); Inc(Scan);
            Scan^ := Chr($80 or (Code and $3F));
          end
          else
          begin
            Scan^ := Chr($F0 or (Code shr 18)); Inc(Scan);
            Scan^ := Chr($80 or ((Code shr 12) and $3F)); Inc(Scan);
            Scan^ := Chr($80 or ((Code shr 6) and $3F)); Inc(Scan);
            Scan^ := Chr($80 or (Code and $3F));
          end;
        end;
    else
      Fail;
    end;
    Inc(Scan);
  end;
  Inc(Cursor);
  SetLength(Result, Scan - PChar(Result));
end;

function TParser.Number: string;
var
  Start: PChar;

  procedure Digits;
  begin
    if not (Cursor^ in ['0'..'9']) then Fail;
    while Cursor^ in ['0'..'9'] do Inc(Cursor);
  end;

begin
  Start := Cursor;
  if Cursor^ = '-' then Inc(Cursor);
  if Cursor^ = '0' then Inc(Cursor) else Digits;
  if Cursor^ = '.' then
  begin
    Inc(Cursor);
    Digits;
  end;
  if Cursor^ in ['e', 'E'] then
  begin
    Inc(Cursor);
    if Cursor^ in ['+', '-'] then Inc(Cursor);
    Digits;
  end;
  SetString(Result, Start, Cursor - Start);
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
  case Cursor^ of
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
        if Cursor^ = '{' then
        begin
          Result.FKind := jkObject;
          Close := '}';
        end
        else
        begin
          Result.FKind := jkArray;
          Close := ']';
        end;
        Inc(Cursor);
        Space;
        if Cursor^ = Close then
        begin
          Inc(Cursor);
          Exit;
        end;
        repeat
          if Result.FKind = jkObject then
          begin
            Space;
            if Cursor^ <> '"' then Fail;
            Name := Text;
            Space;
            if Cursor^ <> ':' then Fail;
            Inc(Cursor);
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
          if Cursor^ = Close then Break;
          if Cursor^ <> ',' then Fail;
          Inc(Cursor);
        until False;
        Inc(Cursor);
      end;
  else
    Fail;
  end;
end;

{ without checking UTF-8: text we have just generated ourselves }
function ParseTrusted(const Text: string): TJson;
var
  Parser: TParser;
begin
  Scope; { requires an open scope }
  Parser.Cursor := PChar(Text);
  Result := Parser.Value(0);
  Parser.Space;
  if Parser.Cursor <> PChar(Text) + Length(Text) then Parser.Fail;
end;

function ParseJson(const Text: string): TJson;
begin
  if (Text <> '') and not IsValidUtf8(RawUtf8(Text)) then raise EJsonEncoding.Create('Invalid JSON: the text is not UTF-8');
  Result := ParseTrusted(Text);
end;

{ TJson }

constructor TJson.New(AKind: TJsonKind; const Text: string);
begin
  FKind := AKind;
  FText := Text;
end;

{ the text of numbers and dates, with dates still quoted }
function ScalarText(const Value: TJsonValue): string;
var
  Writer: TJsonWriter;
begin
  Writer.Len := 0;
  Writer.Buf := '';
  case Value.FKind of
    vkInt: Writer.Int(Value.FInt);
    vkFloat: Writer.Float(Value.FFloat);
    vkMoney: Writer.Money(Value.FInt);
    vkDate: Writer.Date(Value.FFloat);
    vkDay: Writer.DateOnly(Value.FFloat);
  end;
  Result := Writer.Done;
end;

constructor TJson.From(const Value: TJsonValue);
begin
  case Value.FKind of
    vkNull, vkMissing, vkMerge: FKind := jkNull;
    vkText: begin FKind := jkString; FText := Value.FText; end;
    vkBool: begin FKind := jkBool; if Value.FInt <> 0 then FText := 'true' else FText := 'false'; end;
    vkObject:
      begin
        FRef := Value.FObj;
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
    FText := ScalarText(Value);
    if FText = 'null' then
    begin
      FKind := jkNull;
      FText := '';
    end
    else if Value.FKind in [vkDate, vkDay] then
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

constructor TJson.Wrap(Instance: TObject);
var
  Value: TJsonValue;
begin
  Value := Instance;
  From(Value);
end;

procedure TJson.Expand;
var
  Source, Child: TJson;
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
    Child := Source.First;
    while Child <> nil do
    begin
      Append(Child.FKey, Child.Clone);
      Child := Child.FNext;
    end;
  finally
    SwitchScope(Before);
  end;
end;

{ was Item created in an inner scope, which closes before this tree? }
function TJson.Outlives(Item: TJson): Boolean;
var
  Scope: TScope;
begin
  Result := False;
  if (Item.OwnerScope = OwnerScope) or (Item.OwnerScope = nil) or (OwnerScope = nil) then Exit;
  Scope := Item.OwnerScope.Parent;
  while (Scope <> nil) and (Scope <> OwnerScope) do Scope := Scope.Parent;
  Result := Scope <> nil;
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
  Child: TJson;
begin
  Result := TJson.New(FKind, FText);
  if FRef <> nil then
  begin
    Result.FRef := FRef;
    Exit;
  end;
  Child := FFirst;
  while Child <> nil do
  begin
    Result.Append(Child.FKey, Child.Clone);
    Child := Child.FNext;
  end;
end;

function TJson.Locate(const Name: string; out Before: TJson): TJson;
var
  Index, Code: Integer;
  Previous, Prev: TJson;
begin
  Before := nil;
  Result := First;
  if FKind = jkArray then
  begin
    Val(Name, Index, Code);
    if (Code <> 0) or (Index < 0) then Exit(nil);
    while (Result <> nil) and (Index > 0) do
    begin
      Before := Result;
      Result := Result.FNext;
      Dec(Index);
    end;
    Exit;
  end;
  { repeated key: the last one, the same that Find reads. Replacing the first would leave what the client sent in effect }
  Previous := Result;
  Result := nil;
  Prev := nil;
  while Previous <> nil do
  begin
    if Previous.FKey = Name then
    begin
      Before := Prev;
      Result := Previous;
    end;
    Prev := Previous;
    Previous := Previous.FNext;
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

procedure TJson.Put(const Name: string; const Value: TJsonValue);
var
  Item: TJson;
begin
  Item := TJson.From(Value);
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
  Child: TJson;
begin
  Result := TJson.New(jkObject);
  Child := First;
  while Child <> nil do
  begin
    if Matches(Child.FKey, Names) then Result.Append(Child.FKey, Child.Clone);
    Child := Child.FNext;
  end;
end;

function TJson.Excluding(const Names: array of string): TJson;
var
  Child: TJson;
begin
  Result := TJson.New(jkObject);
  Child := First;
  while Child <> nil do
  begin
    if not Matches(Child.FKey, Names) then Result.Append(Child.FKey, Child.Clone);
    Child := Child.FNext;
  end;
end;

procedure TJson.SetText(const Content: string);
begin
  FRef := nil;
  FFirst := nil;
  FLast := nil;
  FCount := 0;
  FKind := jkString;
  FText := Content;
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

{ walks the path starting at ACursor; with * it collects the matches in Into }
procedure TJson.Collect(ACursor: PChar; Into: TJson);
var
  Child: TJson;
  Tail: string;
begin
  if ACursor^ = #0 then
  begin
    Into.Append('', Clone);
    Exit;
  end;
  if (ACursor^ = '*') and (ACursor[1] in ['.', #0]) then
  begin
    Inc(ACursor);
    if ACursor^ = '.' then Inc(ACursor);
    Child := First;
    while Child <> nil do
    begin
      Child.Collect(ACursor, Into);
      Child := Child.FNext;
    end;
    Exit;
  end;
  Tail := ACursor;
  { up to the next *, a plain Get is enough }
  if Pos('*', Tail) = 0 then
  begin
    Child := Get(Tail);
    if Child <> nil then Into.Append('', Child.Clone);
    Exit;
  end;
  Child := Get(Copy(Tail, 1, Pos('*', Tail) - 2));
  if Child <> nil then Child.Collect(ACursor + Pos('*', Tail) - 1, Into);
end;

function TJson.Get(const Path: string): TJson;
var
  Scan, Start: PChar;
  Len, Index: Integer;
  Child, Found: TJson;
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
  Scan := PChar(Path);
  repeat
    Start := Scan;
    while not (Scan^ in [#0, '.']) do Inc(Scan);
    Len := Scan - Start;
    Found := nil;
    if Result.FKind = jkObject then
    begin
      Child := Result.First;
      while Child <> nil do
      begin
        if (Length(Child.FKey) = Len) and (CompareByte(PChar(Child.FKey)^, Start^, Len) = 0) then Found := Child;
        Child := Child.FNext;
      end;
    end
    else if (Result.FKind = jkArray) and (Len > 0) and (Len < 9) then
    begin
      Index := 0;
      while (Start < Scan) and (Start^ in ['0'..'9']) do
      begin
        Index := Index * 10 + Ord(Start^) - 48;
        Inc(Start);
      end;
      if (Start = Scan) and (Index < Result.Count) then Found := Result.GetItem(Index);
    end;
    if Found = nil then Exit(nil);
    Result := Found;
    if Scan^ = #0 then Exit;
    Inc(Scan);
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

class operator TJsonValue.:=(Value: Int64): TJsonValue;
begin
  Result.Start(vkInt);
  Result.FInt := Value;
end;

class operator TJsonValue.:=(const Value: string): TJsonValue;
begin
  Result.Start(vkText);
  Result.FText := Value;
end;

class operator TJsonValue.:=(Float: Double): TJsonValue;
begin
  Result.Start(vkFloat);
  Result.FFloat := Float;
end;

class operator TJsonValue.:=(Float: TDateTime): TJsonValue;
begin
  Result.Start(vkDate);
  Result.FFloat := Float;
end;

class operator TJsonValue.:=(Amount: Currency): TJsonValue;
begin
  Result.Start(vkMoney);
  Result.FInt := PInt64(@Amount)^;
end;

class operator TJsonValue.:=(Flag: Boolean): TJsonValue;
begin
  Result.Start(vkBool);
  Result.FInt := Ord(Flag);
end;

class operator TJsonValue.:=(Instance: TObject): TJsonValue;
begin
  Result.Start(vkNull);
  if Instance = nil then Exit;
  Result.FKind := vkObject;
  Result.FObj := Instance;
end;

class operator TJsonValue.:=(Day: TDate): TJsonValue;
begin
  Result.Start(vkDay);
  Result.FFloat := Day;
end;

class operator TJsonValue.:=(Value: QWord): TJsonValue;
begin
  if Value > QWord(High(Int64)) then raise EJson.Create('Number too large for JSON');
  Result := Int64(Value);
end;

class operator TJsonValue.:=(const NullInt: TNullInt): TJsonValue;
begin
  if NullInt.IsNull then Result.Start(vkNull) else Result := NullInt.Value;
end;

class operator TJsonValue.:=(const NullInt: TNullInt32): TJsonValue;
begin
  if NullInt.IsNull then Result.Start(vkNull) else Result := Int64(NullInt.Value);
end;

class operator TJsonValue.:=(const NullFloat: TNullFloat): TJsonValue;
begin
  if NullFloat.IsNull then Result.Start(vkNull) else Result := NullFloat.Value;
  { TNullable<TDateTime> and <TDate> also end up here }
  if NullFloat.HasValue then
    if NullFloat.DataType = TypeInfo(TDateTime) then Result.FKind := vkDate
    else if NullFloat.DataType = TypeInfo(TDate) then Result.FKind := vkDay;
end;

class operator TJsonValue.:=(const NullMoney: TNullMoney): TJsonValue;
begin
  if NullMoney.IsNull then Result.Start(vkNull) else Result := NullMoney.Value;
end;

class operator TJsonValue.:=(const NullText: TNullText): TJsonValue;
begin
  if NullText.IsNull then Result.Start(vkNull) else Result := NullText.Value;
end;

class operator TJsonValue.:=(const NullBool: TNullBool): TJsonValue;
begin
  if NullBool.IsNull then Result.Start(vkNull) else Result := NullBool.Value;
end;

class operator TJsonValue.:=(const DateTime: TNullDateTime): TJsonValue;
begin
  if DateTime.IsNull then Result.Start(vkNull) else Result := DateTime.Value;
end;

class operator TJsonValue.:=(const NullDate: TNullDate): TJsonValue;
begin
  if NullDate.IsNull then Result.Start(vkNull) else Result := NullDate.Value;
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
  From: TJson;
begin
  if FKind = vkText then Exit(FText);
  if FKind = vkInt then Exit(IntToStr(FInt));
  From := TJson.From(Self);
  Result := From.AsString;
end;

function Obj(const Pairs: array of TJsonValue): TJson;
var
  Index: Integer;
  Child: TJson;
begin
  Result := TJson.New(jkObject);
  Index := 0;
  while Index <= High(Pairs) do
  begin
    if Pairs[Index].FKind in [vkMissing, vkMerge] then
    begin
      if Pairs[Index].FKind = vkMerge then
      begin
        Child := TJson(Pairs[Index].FObj).First;
        while Child <> nil do
        begin
          Result.Append(Child.FKey, Child.Clone);
          Child := Child.FNext;
        end;
      end;
      Inc(Index);
      Continue;
    end;
    if Index = High(Pairs) then raise EJson.Create('Obj expects pairs: key, value');
    if Pairs[Index].FKind <> vkText then raise EJson.Create('Obj: the key must be text');
    if Pairs[Index + 1].FKind <> vkMissing then Result.Append(Pairs[Index].FText, TJson.From(Pairs[Index + 1]));
    Inc(Index, 2);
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

function TJsonAware.WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean;
begin
  Result := False;
end;

function TJsonAware.JsonRule(Index: Integer): TJsonRule;
begin
  Result := jrNormal;
end;

function TJson.Find(const Name: string): TJson;
var
  Child: TJson;
begin
  { repeated key: the last one wins, as in JavaScript }
  Result := nil;
  if FKind <> jkObject then Exit;
  Child := First;
  while Child <> nil do
  begin
    if Child.FKey = Name then Result := Child;
    Child := Child.FNext;
  end;
end;

function TJson.GetItem(Index: Integer): TJson;
begin
  if (Index < 0) or (Index >= Count) then
    raise ERangeError.CreateFmt('Index %d out of the array bounds', [Index]);
  Result := FFirst;
  while Index > 0 do
  begin
    Result := Result.FNext;
    Dec(Index);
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

function TJson.TryInt(out Value: Int64): Boolean;
var
  Code, I: Integer;
begin
  Value := 0;
  if not (FKind in [jkNumber, jkString]) or (FText = '') then Exit(False);
  for I := 1 to Length(FText) do
    if not (FText[I] in ['0'..'9']) and not ((I = 1) and (FText[I] = '-')) then Exit(False);
  Val(FText, Value, Code);
  Result := Code = 0;
end;

function TJson.IsBlank: Boolean;
var
  Character: Char;
begin
  for Character in FText do
    if Character > ' ' then Exit(False);
  Result := True;
end;

function TJson.TryFloat(out Number: Double): Boolean;
begin
  if FNumberState = nsUnknown then
    if ReadFloat(FNumber) then FNumberState := nsOk
    else FNumberState := nsBad;
  Result := FNumberState = nsOk;
  if Result then Number := FNumber else Number := 0;
end;

function TJson.ReadFloat(out Number: Double): Boolean;
const
  Pow10: array[0..15] of Double = (1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9,
    1e10, 1e11, 1e12, 1e13, 1e14, 1e15);
var
  Code, Digits, Decimals: Integer;
  Amount: Extended;
  Total: Int64;
  Scan: PChar;
  Dot: Boolean;
begin
  Number := 0;
  if not (FKind in [jkNumber, jkString]) or (FText = '') then Exit(False);
  { up to 15 digits: integer / power of 10 is exact and avoids Val }
  Scan := PChar(FText);
  if Scan^ = '-' then Inc(Scan);
  Total := 0; Digits := 0; Decimals := 0; Dot := False;
  while (Scan^ in ['0'..'9']) or ((Scan^ = '.') and not Dot) do
  begin
    if Scan^ = '.' then Dot := True
    else
    begin
      Inc(Digits);
      if Digits > 15 then Break;
      if Dot then Inc(Decimals);
      Total := Total * 10 + Ord(Scan^) - 48;
    end;
    Inc(Scan);
  end;
  if (Scan^ = #0) and (Digits > 0) and (Dot = (Decimals > 0)) then
  begin
    Number := Total;
    Number := Number / Pow10[Decimals];
    if FText[1] = '-' then Number := -Number;
    Exit(True);
  end;
  try
    { reads as Extended and checks before converting: 1e999 does not fit in a Double }
    Val(FText, Amount, Code);
    Result := (Code = 0) and not IsNan(Amount) and (Abs(Amount) <= MaxDouble);
    if Result then Number := Amount;
  except
    on EMathError do Result := False; { e.g. 1e999 }
  end;
end;

{ TManagedList }

function TManagedList.GetItem(Index: Integer): TObject;
begin
  if (Index < 0) or (Index >= FCount) then
    raise ERangeError.CreateFmt('Index %d out of the list bounds', [Index]);
  Result := FItems[Index];
end;

procedure TManagedList.Add(Obj: TObject);
begin
  if FCount = Length(FItems) then
    SetLength(FItems, FCount * 2 + 8);
  FItems[FCount] := Obj;
  Inc(FCount);
end;

procedure TManagedList.Truncate(Number: Integer);
begin
  if Number < 0 then Number := 0;
  if Number < FCount then FCount := Number;
end;

procedure TManagedList.Reverse;
var
  I: Integer;
  Instance: TObject;
begin
  for I := 0 to FCount div 2 - 1 do
  begin
    Instance := FItems[I];
    FItems[I] := FItems[FCount - 1 - I];
    FItems[FCount - 1 - I] := Instance;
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

class operator TJsonWriter.Initialize(var Writer: TJsonWriter);
begin
  Writer.Len := 0;
  Writer.Day := 0;
end;

procedure TJsonWriter.Grow(Need: SizeInt);
begin
  SetLength(Buf, (Length(Buf) + Need) * 2 + 512);
end;

procedure TJsonWriter.Raw(ACursor: PChar; Count: SizeInt);
begin
  if Len + Count > Length(Buf) then Grow(Count);
  Move(ACursor^, (PChar(Pointer(Buf)) + Len)^, Count);
  Inc(Len, Count);
end;

procedure TJsonWriter.Add(const Content: string);
begin
  if Content <> '' then Raw(Pointer(Content), Length(Content));
end;

procedure TJsonWriter.Ch(Character: Char);
begin
  if Len >= Length(Buf) then Grow(1);
  (PChar(Pointer(Buf)) + Len)^ := Character;
  Inc(Len);
end;

procedure TJsonWriter.Text(const Content: string);
begin
  TextOf(PChar(Content), Length(Content));
end;

procedure TJsonWriter.TextOf(ACursor: PChar; Count: SizeInt);
const
  Hex: array[0..15] of Char = '0123456789abcdef';
var
  Start, Stop: PChar;
begin
  Ch('"');
  Stop := ACursor + Count;
  Start := ACursor;
  while ACursor < Stop do
  begin
    if not (ACursor^ in [#0..#31, '"', '\']) then
    begin
      Inc(ACursor);
      Continue;
    end;
    Raw(Start, ACursor - Start);
    Ch('\');
    case ACursor^ of
      '"', '\': Ch(ACursor^);
      #8: Ch('b');
      #9: Ch('t');
      #10: Ch('n');
      #12: Ch('f');
      #13: Ch('r');
    else
      Add('u00');
      Ch(Hex[Ord(ACursor^) shr 4]);
      Ch(Hex[Ord(ACursor^) and 15]);
    end;
    Inc(ACursor);
    Start := ACursor;
  end;
  Raw(Start, ACursor - Start);
  Ch('"');
end;

procedure TJsonWriter.Int(Value: Int64);
var
  Buffer: array[0..23] of Char;
  Index: Integer;
  Count: QWord;
begin
  if Value < 0 then Count := QWord(-(Value + 1)) + 1 else Count := Value;
  Index := 24;
  repeat
    Dec(Index);
    Buffer[Index] := Chr(48 + Count mod 10);
    Count := Count div 10;
  until Count = 0;
  if Value < 0 then
  begin
    Dec(Index);
    Buffer[Index] := '-';
  end;
  Raw(@Buffer[Index], 24 - Index);
end;

procedure TJsonWriter.Money(Value: Int64);
var
  Count: QWord;
  Days: Integer;
  Buffer: array[0..3] of Char;
begin
  if Value < 0 then
  begin
    Ch('-');
    Count := QWord(-(Value + 1)) + 1;
  end
  else
    Count := Value;
  Int(Count div 10000);
  Days := Count mod 10000;
  if Days = 0 then Exit;
  Buffer[0] := Chr(48 + Days div 1000);
  Buffer[1] := Chr(48 + Days div 100 mod 10);
  Buffer[2] := Chr(48 + Days div 10 mod 10);
  Buffer[3] := Chr(48 + Days mod 10);
  Days := 4;
  while Buffer[Days - 1] = '0' do Dec(Days);
  Ch('.');
  Raw(@Buffer[0], Days);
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
procedure SplitDays(Days: Integer; out Year, Month, Day: Integer);
var
  Era, Doe, Yoe, Doy, Mp: Integer;
begin
  Inc(Days, 693899); { since 0000-03-01 }
  Era := Days div 146097;
  Doe := Days - Era * 146097;
  Yoe := (Doe - Doe div 1460 + Doe div 36524 - Doe div 146096) div 365;
  Doy := Doe - (365 * Yoe + Yoe div 4 - Yoe div 100);
  Mp := (5 * Doy + 2) div 153;
  Day := Doy - (153 * Mp + 2) div 5 + 1;
  Month := Mp + 3;
  if Month > 12 then Dec(Month, 12);
  Year := Yoe + Era * 400;
  if Month <= 2 then Inc(Year);
end;

procedure PutDate(ACursor: PChar; Days: Integer);
var
  Year, Month, Day: Integer;
begin
  SplitDays(Days, Year, Month, Day);
  ACursor[0] := Chr(48 + Year div 1000 mod 10); ACursor[1] := Chr(48 + Year div 100 mod 10);
  ACursor[2] := Chr(48 + Year div 10 mod 10); ACursor[3] := Chr(48 + Year mod 10);
  ACursor[4] := '-';
  ACursor[5] := Chr(48 + Month div 10); ACursor[6] := Chr(48 + Month mod 10);
  ACursor[7] := '-';
  ACursor[8] := Chr(48 + Day div 10); ACursor[9] := Chr(48 + Day mod 10);
end;

procedure TJsonWriter.DateOnly(Moment: TDateTime);
var
  Buffer: array[0..11] of Char;
begin
  if Moment = 0 then
  begin
    Null;
    Exit;
  end;
  Buffer[0] := '"';
  PutDate(@Buffer[1], Trunc(Moment));
  Buffer[11] := '"';
  Raw(@Buffer[0], 12);
end;

procedure TJsonWriter.Float(Number: Double);
var
  Rounded: Int64;
  Content: string;
  Back: Double;
  Code: Integer;
begin
  if IsNan(Number) or IsInfinite(Number) then
  begin
    Add('null');
    Exit;
  end;
  { fast path: up to 4 decimal places (money), only when exact }
  if Abs(Number) < 1e11 then
  begin
    Rounded := Round(Number * 10000);
    Back := Rounded;
    Back := Back / 10000;
    if Back = Number then
    begin
      Money(Rounded);
      Exit;
    end;
  end;
  Back := 0;
  if Abs(Number) < 1e300 then
  begin
    Content := FloatToStrF(Number, ffGeneral, 15, 0, Dot);
    Val(Content, Back, Code);
  end;
  if Back <> Number then Content := FloatToStrF(Number, ffGeneral, 17, 0, Dot);
  Add(Content);
end;

procedure TJsonWriter.Date(Moment: TDateTime);
var
  Ms: Int64;
  Days, Rounded, Flags, First: Integer;
  Scan: PChar;
begin
  if Moment = 0 then
  begin
    Null;
    Exit;
  end;
  { in exact milliseconds, so rounding does not shift the second }
  Days := Trunc(Moment);
  Rounded := Round(Abs(Moment - Days) * 86400000);
  First := AppUtcOffset(Moment);
  if First <> 0 then Dec(Rounded, First * 60000);
  if (Rounded < 0) or (Rounded >= 86400000) then
  begin
    Ms := Int64(Days) * 86400000 + Rounded;
    Days := Ms div 86400000;
    Rounded := Ms - Int64(Days) * 86400000;
    if Rounded < 0 then
    begin
      Inc(Rounded, 86400000);
      Dec(Days);
    end;
  end;
  if (Days <> Day) or (Day = 0) then
  begin
    PutDate(@DayText[0], Days);
    Day := Days;
  end;
  if Len + 29 > Length(Buf) then Grow(29);
  Scan := Pointer(Buf) + Len;
  Inc(Len, 29);
  Scan[0] := '"';
  Move(DayText[0], Scan[1], 10);
  Flags := Rounded div 1000;
  Rounded := Rounded - Flags * 1000; { milliseconds }
  First := Flags div 3600;
  Flags := Flags - First * 3600;
  Scan[11] := 'T'; Scan[12] := Chr(48 + First div 10); Scan[13] := Chr(48 + First mod 10);
  First := Flags div 60;
  Flags := Flags - First * 60;
  Scan[14] := ':'; Scan[15] := Chr(48 + First div 10); Scan[16] := Chr(48 + First mod 10);
  Scan[17] := ':'; Scan[18] := Chr(48 + Flags div 10); Scan[19] := Chr(48 + Flags mod 10);
  Scan[20] := '.'; Scan[21] := '0'; Scan[22] := '0'; Scan[23] := '0';
  if Rounded <> 0 then
  begin
    Scan[21] := Chr(48 + Rounded div 100); Scan[22] := Chr(48 + Rounded div 10 mod 10); Scan[23] := Chr(48 + Rounded mod 10);
  end;
  Scan[24] := '0'; Scan[25] := '0'; Scan[26] := '0'; Scan[27] := 'Z'; Scan[28] := '"';
end;

function FormatDateChars(const Format: string; Moment: TDateTime): string;
var
  Year, Month, Day, Hour, Minute, Second, Ms: Word;
  Character: Char;

  procedure Put(Value, Digits: Integer);
  var
    Text: string;
  begin
    Str(Value, Text);
    while Length(Text) < Digits do Text := '0' + Text;
    Result := Result + Text;
  end;

begin
  Result := '';
  DecodeDate(Moment, Year, Month, Day);
  DecodeTime(Moment, Hour, Minute, Second, Ms);
  for Character in Format do
    case Character of
      'd': Put(Day, 2);
      'j': Put(Day, 1);
      'm': Put(Month, 2);
      'n': Put(Month, 1);
      'Y': Put(Year, 4);
      'y': Put(Year mod 100, 2);
      'H': Put(Hour, 2);
      'i': Put(Minute, 2);
      's': Put(Second, 2);
      'v': Put(Ms, 3);
    else
      Result := Result + Character;
    end;
end;

function SnakeCase(const Text: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(Text) do
    if Text[I] in ['A'..'Z'] then
    begin
      if (I > 1) and not (Text[I - 1] in ['A'..'Z', '_']) then
        Result := Result + '_';
      Result := Result + LowerCase(Text[I]);
    end
    else
      Result := Result + Text[I];
end;

function BuildShape(ClassRef: TClass): PShape;
var
  Props: PPropList;
  I, Count: Integer;
  Prop: PPropInfo;
  Fields: ^TField;
begin
  if ClassRef.ClassInfo = nil then
    raise EJson.CreateFmt('%s has no published properties', [ClassRef.ClassName]);
  New(Result);
  try
    Result^.Cls := ClassRef;
    Result^.Next := nil;
    Props := nil;
    Count := GetPropList(PTypeInfo(ClassRef.ClassInfo), Props);
    try
      SetLength(Result^.Fields, Count);
      for I := 0 to Count - 1 do
      begin
        Prop := Props^[I];
        Fields := @Result^.Fields[I];
          Fields^.Info := Prop;
          Fields^.Prefix := '"' + SnakeCase(Prop^.Name) + '":';
          Fields^.Direct := (Prop^.PropProcs and 3) = ptField;
          Fields^.Offset := PtrUInt(Prop^.GetProc);
          case Prop^.PropType^.Kind of
            tkInteger:
              if Fields^.Direct and (GetTypeData(Prop^.PropType)^.OrdType = otSLong) then Fields^.Kind := fkInt32
              else Fields^.Kind := fkAnyInt;
            tkInt64: if Fields^.Direct then Fields^.Kind := fkInt64 else Fields^.Kind := fkAnyInt;
            tkQWord: Fields^.Kind := fkAnyQWord;
            tkBool: Fields^.Kind := fkBool;
            tkEnumeration: Fields^.Kind := fkEnum;
            tkAString: if Fields^.Direct then Fields^.Kind := fkText else Fields^.Kind := fkAnyText;
            tkSString, tkLString: Fields^.Kind := fkAnyText;
            tkWString, tkUString: Fields^.Kind := fkAnyWide;
            tkFloat:
              if Prop^.PropType = TypeInfo(TDateTime) then Fields^.Kind := fkDate
              else if Prop^.PropType = TypeInfo(TDate) then Fields^.Kind := fkDateOnly
              else if Fields^.Direct and (GetTypeData(Prop^.PropType)^.FloatType = ftCurr) then Fields^.Kind := fkMoney
              else if Fields^.Direct and (GetTypeData(Prop^.PropType)^.FloatType = ftDouble) then Fields^.Kind := fkDouble
              else Fields^.Kind := fkAnyFloat;
            tkClass: Fields^.Kind := fkClass;
          else
            raise EJson.CreateFmt('%s.%s: type not supported in JSON', [ClassRef.ClassName, Prop^.Name]);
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
function ShapeOf(ClassRef: TClass): PShape;
var
  Hash: Integer;
begin
  Hash := (PtrUInt(ClassRef) shr 4) and 255;
  Result := Shapes[Hash];
  while Result <> nil do
  begin
    if Result^.Cls = ClassRef then Exit;
    Result := Result^.Next;
  end;
  EnterCriticalSection(ShapeLock);
  try
    Result := Shapes[Hash];
    while Result <> nil do
    begin
      if Result^.Cls = ClassRef then Exit;
      Result := Result^.Next;
    end;
    Result := BuildShape(ClassRef);
    Result^.Next := Shapes[Hash];
    WriteBarrier;
    Shapes[Hash] := Result;
  finally
    LeaveCriticalSection(ShapeLock);
  end;
end;

procedure TJsonWriter.Obj(Instance: TObject; Depth: Integer);
var
  I: Integer;
  Shape: PShape;
  List: TManagedList;
  Json: TJson;
  Fields: ^TField;
  Address: Pointer;
  Aware, First, IsTree: Boolean;
  Rule: TJsonRule;
begin
  if Instance = nil then
  begin
    Add('null');
    Exit;
  end;
  if Depth > MaxDepth + 1 then
    raise EJson.Create('Circular reference while generating JSON');

  IsTree := Instance.ClassType = TJson; { the most common case, without climbing the hierarchy }
  if not IsTree and (Instance is TManagedList) then
  begin
    List := TManagedList(Instance);
    Ch('[');
    for I := 0 to List.FCount - 1 do
    begin
      if I > 0 then Ch(',');
      Obj(List.FItems[I], Depth + 1);
    end;
    Ch(']');
    Exit;
  end;

  if IsTree or (Instance is TJson) then
  begin
    Json := TJson(Instance);
    if Json.FRef <> nil then
    begin
      Obj(Json.FRef, Depth + 1);
      Exit;
    end;
    case Json.FKind of
      jkNull: Add('null');
      jkBool, jkNumber: Add(Json.FText);
      jkString: Text(Json.FText);
      jkArray, jkObject:
        begin
          if Json.FKind = jkArray then Ch('[') else Ch('{');
          Json := Json.FFirst;
          while Json <> nil do
          begin
            if Json <> TJson(Instance).FFirst then Ch(',');
            if TJson(Instance).FKind = jkObject then
            begin
              Text(Json.FKey);
              Ch(':');
            end;
            Obj(Json, Depth + 1);
            Json := Json.FNext;
          end;
          if TJson(Instance).FKind = jkArray then Ch(']') else Ch('}');
        end;
    end;
    Exit;
  end;

  Aware := Instance is TJsonAware;
  if Aware and TJsonAware(Instance).WriteJson(Self, Depth) then Exit;
  Shape := ShapeOf(Instance.ClassType);
  First := True;
  Ch('{');
  for I := 0 to High(Shape^.Fields) do
  begin
    Fields := @Shape^.Fields[I];
    if Aware then Rule := TJsonAware(Instance).JsonRule(I) else Rule := jrNormal;
    if Rule = jrSkip then Continue;
    if First then First := False else Ch(',');
    Add(Fields^.Prefix);
    if Rule = jrNull then
    begin
      Null;
      Continue;
    end;
    Address := Pointer(Instance) + Fields^.Offset; { only valid when Direct }
    case Fields^.Kind of
      fkInt32: Int(PLongint(Address)^);
      fkInt64: Int(PInt64(Address)^);
      fkText: Text(PAnsiString(Address)^);
      fkDouble: Float(PDouble(Address)^);
      fkMoney: Money(PInt64(Address)^);
      fkDateOnly: DateOnly(GetFloatProp(Instance, Fields^.Info));
      fkDate: Date(GetFloatProp(Instance, Fields^.Info));
      fkBool: if GetOrdProp(Instance, Fields^.Info) <> 0 then Add('true') else Add('false');
      fkEnum: Text(GetEnumProp(Instance, Fields^.Info));
      fkClass: Obj(GetObjectProp(Instance, Fields^.Info), Depth + 1);
      fkAnyInt: Int(GetInt64Prop(Instance, Fields^.Info));
      fkAnyQWord: Add(UIntToStr(QWord(GetInt64Prop(Instance, Fields^.Info))));
      fkAnyText: Text(GetStrProp(Instance, Fields^.Info));
      fkAnyWide: Text(UTF8Encode(GetUnicodeStrProp(Instance, Fields^.Info)));
      fkAnyFloat: Float(GetFloatProp(Instance, Fields^.Info));
    end;
  end;
  Ch('}');
end;

function ObjectToJson(Obj: TObject): string;
var
  Writer: TJsonWriter;
begin
  Writer.Len := 0;
  SetLength(Writer.Buf, 512);
  Writer.Obj(Obj, 0);
  SetLength(Writer.Buf, Writer.Len);
  Result := Writer.Buf;
end;

function JsonString(const Text: string): string;
var
  Writer: TJsonWriter;
begin
  Writer.Len := 0;
  SetLength(Writer.Buf, Length(Text) + 16);
  Writer.Text(Text);
  SetLength(Writer.Buf, Writer.Len);
  Result := Writer.Buf;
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
  Shape: PShape;
begin
  for I := 0 to High(Shapes) do
    while Shapes[I] <> nil do
    begin
      Shape := Shapes[I];
      Shapes[I] := Shape^.Next;
      Dispose(Shape);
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
