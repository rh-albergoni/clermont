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
    procedure Scoped(C: TAssertableJson; const Proc: TJsonAssertions; const Method: TJsonAssertionsMethod);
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
    function Count(const Key: string; N: Integer): TAssertableJson;
    { equal value, including the type: 1 is not '1' }
    function Where(const Key: string; const V: TJsonValue): TAssertableJson;
    function WhereNot(const Key: string; const V: TJsonValue): TAssertableJson;
    { WhereAll(['id', 1, 'name', 'Anna']) }
    function WhereAll(const Pairs: array of TJsonValue): TAssertableJson;
    { string, integer, double, boolean, array, object, null; several with '|' or in a list }
    function WhereType(const Key, Types: string): TAssertableJson; overload;
    function WhereType(const Key: string; const Types: array of string): TAssertableJson; overload;
    { WhereAllType(['id', 'integer', 'email', 'string|null']) }
    function WhereAllType(const Pairs: array of string): TAssertableJson;
    { the list in Key contains V }
    function WhereContains(const Key: string; const V: TJsonValue): TAssertableJson;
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
function ValueToJson(const V: TJsonValue): TJson;
function PairsToTree(const Pairs: array of TJsonValue): TJson;
{ 'integer', 'string'... }
function JsonTypeOf(J: TJson): string;
{ node at 'a.0.b'; '' = the root; nil if it does not exist }
function JsonAt(Root: TJson; const Path: string): TJson;
{ is there something at this path? Accepts * }
function JsonHasPath(Root: TJson; const Path: string): Boolean;
{ Fails if any path is missing. 'data.*.{id,name}' checks id and name in every item }
procedure CheckJsonStructure(Root: TJson; const Paths: array of string);
{ the key: value pair appears in some object, at any level }
function JsonHasPair(Root: TJson; const Key: string; V: TJson): Boolean;

implementation

function PairsToTree(const Pairs: array of TJsonValue): TJson;
begin
  Result := PlainJson(Obj(Pairs));
end;

function ValueToJson(const V: TJsonValue): TJson;
begin
  Result := PairsToTree(['v', V]).First;
end;

function IsInteger(J: TJson): Boolean;
begin
  Result := (Pos('.', J.Text) = 0) and (Pos('e', LowerCase(J.Text)) = 0);
end;

function JsonTypeOf(J: TJson): string;
begin
  case J.Kind of
    jkNull: Result := 'null';
    jkBool: Result := 'boolean';
    jkString: Result := 'string';
    jkArray: Result := 'array';
    jkObject: Result := 'object';
  else
    if IsInteger(J) then Result := 'integer' else Result := 'double';
  end;
end;

function JsonAt(Root: TJson; const Path: string): TJson;
begin
  if Path = '' then Result := Root else Result := Root.Get(Path);
end;

function JsonHasPath(Root: TJson; const Path: string): Boolean;
var
  J: TJson;
begin
  J := JsonAt(Root, Path);
  Result := (J <> nil) and ((Pos('*', Path) = 0) or (J.Count > 0));
end;

procedure CheckPath(Node: TJson; const Rest, Trail: string);
var
  P: Integer;
  Key, Next: string;
  C: TJson;
  I: Integer;
begin
  if Rest = '' then Exit;
  P := Pos('.', Rest);
  if P = 0 then P := Length(Rest) + 1;
  Key := Copy(Rest, 1, P - 1);
  Next := Copy(Rest, P + 1, MaxInt);
  if Key = '*' then
  begin
    if not (Node.Kind in [jkArray, jkObject]) then
      AssertionFailed('The structure expected a list at "' + Trail + '", but found ' + JsonTypeOf(Node) + '.');
    C := Node.First;
    I := 0;
    while C <> nil do
    begin
      if Node.Kind = jkObject then CheckPath(C, Next, Trail + '.' + C.Key) else CheckPath(C, Next, Trail + '.' + IntToStr(I));
      Inc(I);
      C := C.Next;
    end;
    Exit;
  end;
  C := nil;
  if Node.Kind in [jkArray, jkObject] then C := Node.Get(Key);
  if C = nil then
    AssertionFailed('Missing "' + Copy(Trail + '.' + Key, 2, MaxInt) + '" in the JSON:'#10 + Shorten(PrettyJson(Node), 1500));
  CheckPath(C, Next, Trail + '.' + Key);
end;

procedure CheckJsonStructure(Root: TJson; const Paths: array of string);

  { 'a.{b,c.{d,e}}' -> one path per alternative }
  procedure Expand(const S: string);
  var
    A, I, Start, Depth: Integer;
  begin
    A := Pos('{', S);
    if A = 0 then
    begin
      CheckPath(Root, S, '');
      Exit;
    end;
    Depth := 0;
    Start := A + 1;
    for I := A to Length(S) do
      case S[I] of
        '{': Inc(Depth);
        ',', '}':
          begin
            if S[I] = '}' then Dec(Depth);
            if ((S[I] = ',') and (Depth = 1)) or (Depth = 0) then
            begin
              Expand(Copy(S, 1, A - 1) + Trim(Copy(S, Start, I - Start)));
              Start := I + 1;
              if Depth = 0 then
              begin
                if I < Length(S) then raise EConvertError.Create('Invalid structure: nothing can come after } in ' + S);
                Exit;
              end;
            end;
          end;
      end;
    raise EConvertError.Create('Invalid structure: missing } in ' + S);
  end;

var
  I: Integer;
begin
  CountAssertion;
  for I := 0 to High(Paths) do Expand(Paths[I]);
end;

function JsonHasPair(Root: TJson; const Key: string; V: TJson): Boolean;
var
  C: TJson;
begin
  C := Root.First;
  while C <> nil do
  begin
    if (Root.Kind = jkObject) and (C.Key = Key) and JsonEquals(V, C) then Exit(True);
    if (C.Kind in [jkArray, jkObject]) and JsonHasPair(C, Key, V) then Exit(True);
    C := C.Next;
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
  P: Integer;
begin
  P := Pos('.', Key);
  if P = 0 then P := Length(Key) + 1;
  SetLength(FSeen, Length(FSeen) + 1);
  FSeen[High(FSeen)] := Copy(Key, 1, P - 1);
  { key with a dot in its own name }
  if (P <= Length(Key)) and (FNode.Kind = jkObject) and (FNode.Find(Key) <> nil) then FSeen[High(FSeen)] := Key;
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

procedure TAssertableJson.Scoped(C: TAssertableJson; const Proc: TJsonAssertions; const Method: TJsonAssertionsMethod);
begin
  if Assigned(Proc) then Proc(C) else Method(C);
  C.Interacted;
end;

function TAssertableJson.Has(const Key: string): TAssertableJson;
begin
  Need(Key);
  Result := Self;
end;

function TAssertableJson.Count(const Key: string; N: Integer): TAssertableJson;
var
  J: TJson;
begin
  J := Need(Key);
  Check((J.Kind in [jkArray, jkObject]) and (J.Count = N),
    '"' + Where_(Key) + '" should have ' + IntToStr(N) + ' item(s), but has ' + IntToStr(J.Count) + '.');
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
  C: TAssertableJson;
begin
  if Count >= 0 then Has(Key, Count);
  C := Child(Key);
  if Count >= 0 then C.DoFirst(Proc, Method) else Scoped(C, Proc, Method);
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

function TAssertableJson.Where(const Key: string; const V: TJsonValue): TAssertableJson;
var
  J, E: TJson;
begin
  J := Need(Key);
  E := ValueToJson(V);
  Check(JsonEquals(E, J), '"' + Where_(Key) + '" has a different value.'#10 + LineDiff(PrettyJson(E, True), PrettyJson(J, True)));
  Result := Self;
end;

function TAssertableJson.WhereNot(const Key: string; const V: TJsonValue): TAssertableJson;
var
  J: TJson;
begin
  J := Need(Key);
  Check(not JsonEquals(ValueToJson(V), J), '"' + Where_(Key) + '" should not be ' + PrettyJson(J) + '.');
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
  J: TJson;
  T: string;
begin
  J := Need(Key);
  T := JsonTypeOf(J);
  Check(Pos('|' + T + '|', '|' + StringReplace(Types, ' ', '', [rfReplaceAll]) + '|') > 0,
    '"' + Where_(Key) + '" should be ' + Types + ', but is ' + T + '.');
  Result := Self;
end;

function TAssertableJson.WhereType(const Key: string; const Types: array of string): TAssertableJson;
var
  I: Integer;
  S: string;
begin
  S := '';
  for I := 0 to High(Types) do
  begin
    if I > 0 then S := S + '|';
    S := S + Types[I];
  end;
  Result := WhereType(Key, S);
end;

function TAssertableJson.WhereAllType(const Pairs: array of string): TAssertableJson;
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EConvertError.Create('WhereAllType expects pairs: field, type');
  for I := 0 to Length(Pairs) div 2 - 1 do WhereType(Pairs[I * 2], Pairs[I * 2 + 1]);
  Result := Self;
end;

function TAssertableJson.WhereContains(const Key: string; const V: TJsonValue): TAssertableJson;
var
  J, E, C: TJson;
begin
  J := Need(Key);
  E := ValueToJson(V);
  Result := Self;
  C := J.First;
  while C <> nil do
  begin
    if JsonEquals(E, C) then Exit;
    C := C.Next;
  end;
  AssertionFailed('"' + Where_(Key) + '" does not contain ' + PrettyJson(E) + ':'#10 + Shorten(PrettyJson(J), 1500));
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
  J: TJson;
begin
  J := NeedList;
  Touch(KeyOf(FNode, J, 0));
  Scoped(TAssertableJson.Create(J, Where_(KeyOf(FNode, J, 0))), Proc, Method);
  Result := Self;
end;

function TAssertableJson.DoEach(const Proc: TJsonAssertions; const Method: TJsonAssertionsMethod): TAssertableJson;
var
  J: TJson;
  I: Integer;
begin
  J := NeedList;
  I := 0;
  while J <> nil do
  begin
    Touch(KeyOf(FNode, J, I));
    Scoped(TAssertableJson.Create(J, Where_(KeyOf(FNode, J, I))), Proc, Method);
    Inc(I);
    J := J.Next;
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
  C: TJson;
  S, Left: string;
  Seen: Boolean;
begin
  if FEtc or (FNode.Kind <> jkObject) then Exit;
  Left := '';
  C := FNode.First;
  while C <> nil do
  begin
    Seen := False;
    for S in FSeen do Seen := Seen or (S = C.Key);
    if not Seen then
    begin
      if Left <> '' then Left := Left + ', ';
      Left := Left + C.Key;
    end;
    C := C.Next;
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
