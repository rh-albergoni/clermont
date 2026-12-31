{ JSON assertions: functions used by TTestResponse and the fluent JSON (TAssertableJson). }
unit Clermont.Testing.Json;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Testing.Core;

type
  TAssertableJson = class;
  TJsonAssertions = procedure(Json: TAssertableJson);
  TJsonAssertionsMethod = procedure(Json: TAssertableJson) of object;

  { A method of the test itself:
      Response.AssertJson(OneCustomer);
      procedure TCustomerTest.OneCustomer(Json: TAssertableJson);
      begin
        Json.Where('id', 1).WhereType('name', 'string').Missing('password').Etc;
      end;
    Without Etc, a field nobody checked fails the test. }
  TAssertableJson = class(TManaged)
  private
    FNode: TJson;
    FPath: string;
    FSeen: TStringArray;
    FEtc: Boolean;
    function Where_(const Key: string): string;
    procedure Touch(const Key: string);
    function Need(const Key: string): TJson;
    function Child(const Key: string): TAssertableJson;
    function NeedList: TJson;
    procedure Scoped(Json: TAssertableJson; const Proc: TJsonAssertions; const Method: TJsonAssertionsMethod);
    function DoHas(const Key: string; Count: Integer; const Proc: TJsonAssertions; const Method: TJsonAssertionsMethod): TAssertableJson;
    function DoFirst(const Proc: TJsonAssertions; const Method: TJsonAssertionsMethod): TAssertableJson;
    function DoEach(const Proc: TJsonAssertions; const Method: TJsonAssertionsMethod): TAssertableJson;
  public
    { Path: only for the messages }
    constructor Create(Node: TJson; const Path: string = '');
    { exists (even if null) }
    function Has(const Key: string): TAssertableJson; overload;
    { list with N items }
    function Has(const Key: string; Count: Integer): TAssertableJson; overload;
    { this level itself has N items }
    function Has(Count: Integer): TAssertableJson; overload;
    { N items, and Proc checks the first one }
    function Has(const Key: string; Count: Integer; Proc: TJsonAssertions): TAssertableJson; overload;
    function Has(const Key: string; Count: Integer; Proc: TJsonAssertionsMethod): TAssertableJson; overload;
    { enters the object Key }
    function Has(const Key: string; Proc: TJsonAssertions): TAssertableJson; overload;
    function Has(const Key: string; Proc: TJsonAssertionsMethod): TAssertableJson; overload;
    function HasAll(const Keys: array of string): TAssertableJson;
    function HasAny(const Keys: array of string): TAssertableJson;
    function Missing(const Key: string): TAssertableJson;
    function MissingAll(const Keys: array of string): TAssertableJson;
    function Count(const Key: string; Number: Integer): TAssertableJson;
    { equal value, including the type: 1 is not '1' }
    function Where(const Key: string; const Value: TJsonValue): TAssertableJson;
    function WhereNot(const Key: string; const Value: TJsonValue): TAssertableJson;
    { WhereAll(['id', 1, 'name', 'Anna']) }
    function WhereAll(const Pairs: array of TJsonValue): TAssertableJson;
    { string, integer, double, boolean, array, object, null; several with '|' or in a list }
    function WhereType(const Key, Types: string): TAssertableJson; overload;
    function WhereType(const Key: string; const Types: array of string): TAssertableJson; overload;
    { WhereAllType(['id', 'integer', 'email', 'string|null']) }
    function WhereAllType(const Pairs: array of string): TAssertableJson;
    { the list in Key contains Value }
    function WhereContains(const Key: string; const Value: TJsonValue): TAssertableJson;
    { first item of the list }
    function First(Proc: TJsonAssertions): TAssertableJson; overload;
    function First(Proc: TJsonAssertionsMethod): TAssertableJson; overload;
    { all items of the list }
    function Each(Proc: TJsonAssertions): TAssertableJson; overload;
    function Each(Proc: TJsonAssertionsMethod): TAssertableJson; overload;
    { accepts fields that were not checked }
    function Etc: TAssertableJson;
    { fails if a field was left unchecked. Called automatically at the end of each Proc }
    procedure Interacted;
    function Dump: TAssertableJson;
    property Node: TJson read FNode;
  end;

{ plain value -> JSON node, with references already resolved }
function ValueToJson(const Value: TJsonValue): TJson;
function PairsToTree(const Pairs: array of TJsonValue): TJson;
{ 'integer', 'string'... }
function JsonTypeOf(Json: TJson): string;
{ node at 'a.0.b'; '' = the root; nil if it does not exist }
function JsonAt(Root: TJson; const Path: string): TJson;
{ is there something at this path? Accepts * }
function JsonHasPath(Root: TJson; const Path: string): Boolean;
{ Fails if any path is missing. 'data.*.{id,name}' checks id and name in every item }
procedure CheckJsonStructure(Root: TJson; const Paths: array of string);
{ the key: value pair appears in some object, at any level }
function JsonHasPair(Root: TJson; const Key: string; Value: TJson): Boolean;

implementation

function PairsToTree(const Pairs: array of TJsonValue): TJson;
begin
  Result := PlainJson(Obj(Pairs));
end;

function ValueToJson(const Value: TJsonValue): TJson;
begin
  Result := PairsToTree(['v', Value]).First;
end;

function IsInteger(Json: TJson): Boolean;
begin
  Result := (Pos('.', Json.Text) = 0) and (Pos('e', LowerCase(Json.Text)) = 0);
end;

function JsonTypeOf(Json: TJson): string;
begin
  case Json.Kind of
    jkNull: Result := 'null';
    jkBool: Result := 'boolean';
    jkString: Result := 'string';
    jkArray: Result := 'array';
    jkObject: Result := 'object';
  else
    if IsInteger(Json) then Result := 'integer' else Result := 'double';
  end;
end;

function JsonAt(Root: TJson; const Path: string): TJson;
begin
  if Path = '' then Result := Root else Result := Root.Get(Path);
end;

function JsonHasPath(Root: TJson; const Path: string): Boolean;
var
  Json: TJson;
begin
  Json := JsonAt(Root, Path);
  Result := (Json <> nil) and ((Pos('*', Path) = 0) or (Json.Count > 0));
end;

procedure CheckPath(Node: TJson; const Rest, Trail: string);
var
  Position: Integer;
  Key, Next: string;
  Child: TJson;
  Index: Integer;
begin
  if Rest = '' then Exit;
  Position := Pos('.', Rest);
  if Position = 0 then Position := Length(Rest) + 1;
  Key := Copy(Rest, 1, Position - 1);
  Next := Copy(Rest, Position + 1, MaxInt);
  if Key = '*' then
  begin
    if not (Node.Kind in [jkArray, jkObject]) then
      AssertionFailed('The structure expected a list at "' + Trail + '", but found ' + JsonTypeOf(Node) + '.');
    Child := Node.First;
    Index := 0;
    while Child <> nil do
    begin
      if Node.Kind = jkObject then CheckPath(Child, Next, Trail + '.' + Child.Key) else CheckPath(Child, Next, Trail + '.' + IntToStr(Index));
      Inc(Index);
      Child := Child.Next;
    end;
    Exit;
  end;
  Child := nil;
  if Node.Kind in [jkArray, jkObject] then Child := Node.Get(Key);
  if Child = nil then
    AssertionFailed('Missing "' + Copy(Trail + '.' + Key, 2, MaxInt) + '" in the JSON:'#10 + Shorten(PrettyJson(Node), 1500));
  CheckPath(Child, Next, Trail + '.' + Key);
end;

procedure CheckJsonStructure(Root: TJson; const Paths: array of string);

  { 'a.{b,c.{d,e}}' -> one path per alternative }
  procedure Expand(const Text: string);
  var
    Position, I, Start, Depth: Integer;
  begin
    Position := Pos('{', Text);
    if Position = 0 then
    begin
      CheckPath(Root, Text, '');
      Exit;
    end;
    Depth := 0;
    Start := Position + 1;
    for I := Position to Length(Text) do
      case Text[I] of
        '{': Inc(Depth);
        ',', '}':
          begin
            if Text[I] = '}' then Dec(Depth);
            if ((Text[I] = ',') and (Depth = 1)) or (Depth = 0) then
            begin
              Expand(Copy(Text, 1, Position - 1) + Trim(Copy(Text, Start, I - Start)));
              Start := I + 1;
              if Depth = 0 then
              begin
                if I < Length(Text) then raise EConvertError.Create('Invalid structure: nothing can come after } in ' + Text);
                Exit;
              end;
            end;
          end;
      end;
    raise EConvertError.Create('Invalid structure: missing } in ' + Text);
  end;

var
  I: Integer;
begin
  CountAssertion;
  for I := 0 to High(Paths) do Expand(Paths[I]);
end;

function JsonHasPair(Root: TJson; const Key: string; Value: TJson): Boolean;
var
  Child: TJson;
begin
  Child := Root.First;
  while Child <> nil do
  begin
    if (Root.Kind = jkObject) and (Child.Key = Key) and JsonEquals(Value, Child) then Exit(True);
    if (Child.Kind in [jkArray, jkObject]) and JsonHasPair(Child, Key, Value) then Exit(True);
    Child := Child.Next;
  end;
  Result := False;
end;

{ ---------- TAssertableJson ---------- }

constructor TAssertableJson.Create(Node: TJson; const Path: string);
begin
  FNode := Node;
  FPath := Path;
end;

function TAssertableJson.Where_(const Key: string): string;
begin
  if FPath = '' then Result := Key
  else if Key = '' then Result := FPath
  else Result := FPath + '.' + Key;
  if Result = '' then Result := '(root)';
end;

procedure TAssertableJson.Touch(const Key: string);
var
  Position: Integer;
begin
  Position := Pos('.', Key);
  if Position = 0 then Position := Length(Key) + 1;
  SetLength(FSeen, Length(FSeen) + 1);
  FSeen[High(FSeen)] := Copy(Key, 1, Position - 1);
  { key with a dot in its own name }
  if (Position <= Length(Key)) and (FNode.Kind = jkObject) and (FNode.Find(Key) <> nil) then FSeen[High(FSeen)] := Key;
end;

function TAssertableJson.Need(const Key: string): TJson;
begin
  Touch(Key);
  Result := JsonAt(FNode, Key);
  Check(Result <> nil, 'Missing "' + Where_(Key) + '" in the JSON:'#10 + Shorten(PrettyJson(FNode), 1500));
end;

function TAssertableJson.Child(const Key: string): TAssertableJson;
begin
  Result := TAssertableJson.Create(Need(Key), Where_(Key));
end;

procedure TAssertableJson.Scoped(Json: TAssertableJson; const Proc: TJsonAssertions; const Method: TJsonAssertionsMethod);
begin
  if Assigned(Proc) then Proc(Json) else Method(Json);
  Json.Interacted;
end;

function TAssertableJson.Has(const Key: string): TAssertableJson;
begin
  Need(Key);
  Result := Self;
end;

function TAssertableJson.Count(const Key: string; Number: Integer): TAssertableJson;
var
  Json: TJson;
begin
  Json := Need(Key);
  Check((Json.Kind in [jkArray, jkObject]) and (Json.Count = Number),
    '"' + Where_(Key) + '" should have ' + IntToStr(Number) + ' item(s), but has ' + IntToStr(Json.Count) + '.');
  Result := Self;
end;

function TAssertableJson.Has(const Key: string; Count: Integer): TAssertableJson;
begin
  Result := Self.Count(Key, Count);
end;

function TAssertableJson.Has(Count: Integer): TAssertableJson;
begin
  Check((FNode.Kind in [jkArray, jkObject]) and (FNode.Count = Count),
    '"' + Where_('') + '" should have ' + IntToStr(Count) + ' item(s), but has ' + IntToStr(FNode.Count) + '.');
  Result := Self;
end;

function TAssertableJson.DoHas(const Key: string; Count: Integer; const Proc: TJsonAssertions;
  const Method: TJsonAssertionsMethod): TAssertableJson;
var
  Json: TAssertableJson;
begin
  if Count >= 0 then Has(Key, Count);
  Json := Child(Key);
  if Count >= 0 then Json.DoFirst(Proc, Method) else Scoped(Json, Proc, Method);
  Result := Self;
end;

function TAssertableJson.Has(const Key: string; Count: Integer; Proc: TJsonAssertions): TAssertableJson;
begin
  Result := DoHas(Key, Count, Proc, nil);
end;

function TAssertableJson.Has(const Key: string; Count: Integer; Proc: TJsonAssertionsMethod): TAssertableJson;
begin
  Result := DoHas(Key, Count, nil, Proc);
end;

function TAssertableJson.Has(const Key: string; Proc: TJsonAssertions): TAssertableJson;
begin
  Result := DoHas(Key, -1, Proc, nil);
end;

function TAssertableJson.Has(const Key: string; Proc: TJsonAssertionsMethod): TAssertableJson;
begin
  Result := DoHas(Key, -1, nil, Proc);
end;

function TAssertableJson.HasAll(const Keys: array of string): TAssertableJson;
var
  I: Integer;
begin
  for I := 0 to High(Keys) do Need(Keys[I]);
  Result := Self;
end;

function TAssertableJson.HasAny(const Keys: array of string): TAssertableJson;
var
  I: Integer;
  Found: Boolean;
  All: string;
begin
  Found := False;
  All := '';
  for I := 0 to High(Keys) do
  begin
    Touch(Keys[I]);
    Found := Found or (JsonAt(FNode, Keys[I]) <> nil);
    if I > 0 then All := All + ', ';
    All := All + Keys[I];
  end;
  Check(Found, '"' + Where_('') + '" does not have any of these fields: ' + All + '.');
  Result := Self;
end;

function TAssertableJson.Missing(const Key: string): TAssertableJson;
begin
  Touch(Key);
  Check(JsonAt(FNode, Key) = nil, '"' + Where_(Key) + '" should not be in the JSON.');
  Result := Self;
end;

function TAssertableJson.MissingAll(const Keys: array of string): TAssertableJson;
var
  I: Integer;
begin
  for I := 0 to High(Keys) do Missing(Keys[I]);
  Result := Self;
end;

function TAssertableJson.Where(const Key: string; const Value: TJsonValue): TAssertableJson;
var
  Json, Document: TJson;
begin
  Json := Need(Key);
  Document := ValueToJson(Value);
  Check(JsonEquals(Document, Json), '"' + Where_(Key) + '" has a different value.'#10 + LineDiff(PrettyJson(Document, True), PrettyJson(Json, True)));
  Result := Self;
end;

function TAssertableJson.WhereNot(const Key: string; const Value: TJsonValue): TAssertableJson;
var
  Json: TJson;
begin
  Json := Need(Key);
  Check(not JsonEquals(ValueToJson(Value), Json), '"' + Where_(Key) + '" should not be ' + PrettyJson(Json) + '.');
  Result := Self;
end;

function TAssertableJson.WhereAll(const Pairs: array of TJsonValue): TAssertableJson;
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EConvertError.Create('WhereAll expects pairs: field, value');
  for I := 0 to Length(Pairs) div 2 - 1 do Where(Pairs[I * 2].AsText, Pairs[I * 2 + 1]);
  Result := Self;
end;

function TAssertableJson.WhereType(const Key, Types: string): TAssertableJson;
var
  Json: TJson;
  Text: string;
begin
  Json := Need(Key);
  Text := JsonTypeOf(Json);
  Check(Pos('|' + Text + '|', '|' + StringReplace(Types, ' ', '', [rfReplaceAll]) + '|') > 0,
    '"' + Where_(Key) + '" should be ' + Types + ', but is ' + Text + '.');
  Result := Self;
end;

function TAssertableJson.WhereType(const Key: string; const Types: array of string): TAssertableJson;
var
  I: Integer;
  Text: string;
begin
  Text := '';
  for I := 0 to High(Types) do
  begin
    if I > 0 then Text := Text + '|';
    Text := Text + Types[I];
  end;
  Result := WhereType(Key, Text);
end;

function TAssertableJson.WhereAllType(const Pairs: array of string): TAssertableJson;
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EConvertError.Create('WhereAllType expects pairs: field, type');
  for I := 0 to Length(Pairs) div 2 - 1 do WhereType(Pairs[I * 2], Pairs[I * 2 + 1]);
  Result := Self;
end;

function TAssertableJson.WhereContains(const Key: string; const Value: TJsonValue): TAssertableJson;
var
  Json, Document, Source: TJson;
begin
  Json := Need(Key);
  Document := ValueToJson(Value);
  Result := Self;
  Source := Json.First;
  while Source <> nil do
  begin
    if JsonEquals(Document, Source) then Exit;
    Source := Source.Next;
  end;
  AssertionFailed('"' + Where_(Key) + '" does not contain ' + PrettyJson(Document) + ':'#10 + Shorten(PrettyJson(Json), 1500));
end;

function TAssertableJson.NeedList: TJson;
begin
  Check((FNode.Kind in [jkArray, jkObject]) and (FNode.Count > 0), '"' + Where_('') + '" should have at least one item.');
  Result := FNode.First;
end;

function KeyOf(Parent, Item: TJson; Index: Integer): string;
begin
  if Parent.Kind = jkObject then Result := Item.Key else Result := IntToStr(Index);
end;

function TAssertableJson.DoFirst(const Proc: TJsonAssertions; const Method: TJsonAssertionsMethod): TAssertableJson;
var
  List: TJson;
begin
  List := NeedList;
  Touch(KeyOf(FNode, List, 0));
  Scoped(TAssertableJson.Create(List, Where_(KeyOf(FNode, List, 0))), Proc, Method);
  Result := Self;
end;

function TAssertableJson.DoEach(const Proc: TJsonAssertions; const Method: TJsonAssertionsMethod): TAssertableJson;
var
  List: TJson;
  Index: Integer;
begin
  List := NeedList;
  Index := 0;
  while List <> nil do
  begin
    Touch(KeyOf(FNode, List, Index));
    Scoped(TAssertableJson.Create(List, Where_(KeyOf(FNode, List, Index))), Proc, Method);
    Inc(Index);
    List := List.Next;
  end;
  Result := Self;
end;

function TAssertableJson.First(Proc: TJsonAssertions): TAssertableJson;
begin
  Result := DoFirst(Proc, nil);
end;

function TAssertableJson.First(Proc: TJsonAssertionsMethod): TAssertableJson;
begin
  Result := DoFirst(nil, Proc);
end;

function TAssertableJson.Each(Proc: TJsonAssertions): TAssertableJson;
begin
  Result := DoEach(Proc, nil);
end;

function TAssertableJson.Each(Proc: TJsonAssertionsMethod): TAssertableJson;
begin
  Result := DoEach(nil, Proc);
end;

function TAssertableJson.Etc: TAssertableJson;
begin
  FEtc := True;
  Result := Self;
end;

procedure TAssertableJson.Interacted;
var
  Json: TJson;
  Item, Left: string;
  Seen: Boolean;
begin
  if FEtc or (FNode.Kind <> jkObject) then Exit;
  Left := '';
  Json := FNode.First;
  while Json <> nil do
  begin
    Seen := False;
    for Item in FSeen do Seen := Seen or (Item = Json.Key);
    if not Seen then
    begin
      if Left <> '' then Left := Left + ', ';
      Left := Left + Json.Key;
    end;
    Json := Json.Next;
  end;
  Check(Left = '', 'Unexpected fields in "' + Where_('') + '": ' + Left + '. Check each one or call Etc.');
end;

function TAssertableJson.Dump: TAssertableJson;
begin
  WriteLn(PrettyJson(FNode));
  Flush(Output);
  Result := Self;
end;

end.
