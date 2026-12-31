{ Object <-> JSON through published properties, to store jobs, events and notifications and rebuild them later.
  Rule: a property that is an interface, a class registered in the container or a descendant of TInjectable (service,
  repository) is a DEPENDENCY: it is not written, the container fills it in. Everything else with read and write is DATA:
    numbers, text, dates, money, boolean, enum, set, dynamic array of these types, TJson,
    model (key only; reloaded from the database), list of models or objects, and plain object with published properties.
  "stored False" leaves the property out. }
unit Clermont.Serializer;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Classes, TypInfo, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container;

type
  ESerializer = class(Exception);
  { the referenced model no longer exists }
  EModelMissing = class(ESerializer);

  TModelKeyFunc = function(Model: TBindable): string;
  { nil = does not exist }
  TModelFindFunc = function(Cls: TBindableClass; const Key: string): TBindable;
  { reads several at once, in any order }
  TModelLoadProc = procedure(Cls: TBindableClass; const Keys: TStringArray; List: TManagedList);

var
  { Filled in by Clermont.Database with the ORM: primary key and find by key, including soft deleted rows and
    without global scopes. nil = GetRouteKey and ResolveSoftDeletableRouteBinding }
  ModelKeyHook: TModelKeyFunc = nil;
  ModelFindHook: TModelFindFunc = nil;
  ModelLoadHook: TModelLoadProc = nil;
  ModelTypeHook: function(Cls: TClass): string = nil;
  { creates the empty collection of a property }
  ModelListHook: function(Cls: TClass): TManagedList = nil;

{ Name -> class, to rebuild objects in another process. Set at boot (initialization or provider); read-only after that }
procedure RegisterTypes(const List: array of TClass);
{ nil if not registered }
function LookupType(const Name: string): TClass;
{ raises ESerializer if not registered }
function FindType(const Name: string): TClass;

function ModelKey(Model: TBindable): string;
{ name stored in *_type columns: the MorphMap alias, or the class name }
function ModelTypeName(Cls: TClass): string;
{ raises EModelMissing }
function FindModel(Cls: TBindableClass; const Key: string): TBindable;

{ {"InvoiceId":5,"Customer":{"$key":"7"}} }
function SerializeObject(Obj: TObject): string;
{ fills an existing object; whatever is missing from the JSON stays as is. Needs a scope }
procedure RestoreObject(Obj: TObject; Source: TJson); overload;
procedure RestoreObject(Obj: TObject; const Source: string); overload;
{ for tests: does the object stored in Source have these values? DataMatches(Source, ['InvoiceId', 5, 'Customer', Customer]) }
function DataMatches(const Source: string; const Values: array of TJsonValue): Boolean;
{ raises ESerializer now if the class has something that cannot be stored }
procedure CheckType(ClassRef: TClass);
{ interfaces and classes like these are left to the container }
function IsDependency(ClassRef: TClass): Boolean;

implementation

uses
  Clermont.Support;

type
  TKind = (skInt, skQWord, skBool, skText, skDate, skMoney, skFloat, skEnum, skSet, skArray, skJson, skModel, skList, skObject);
  TField = record
    Info: PPropInfo;
    Name: string;
    Kind: TKind;
    Item: PTypeInfo; { skArray }
    ItemKind: TKind;
    Cls: TClass;
  end;
  PShape = ^TShape;
  TShape = record
    Cls: TClass;
    Fields: array of TField;
    Next: PShape;
  end;
  TManagedClass = class of TManaged;
  TListClass = class of TManagedList;

const
  MaxDepth = 32;

var
  Lock: TRTLCriticalSection;
  Shapes: array[0..127] of PShape;
  Types: TStringList;
  Dot: TFormatSettings;

{ ---------- registration ---------- }

procedure RegisterTypes(const List: array of TClass);
var
  I, At: Integer;
begin
  EnterCriticalSection(Lock);
  try
    for I := 0 to High(List) do
      if not Types.Find(List[I].ClassName, At) then
        Types.AddObject(List[I].ClassName, TObject(Pointer(List[I])))
      else if Pointer(Types.Objects[At]) <> Pointer(List[I]) then
        raise ESerializer.CreateFmt('Two classes named %s (%s and %s): the name identifies the class in the queue',
          [List[I].ClassName, TClass(Pointer(Types.Objects[At])).UnitName, List[I].UnitName]);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function LookupType(const Name: string): TClass;
var
  At: Integer;
begin
  Result := nil;
  if Types.Find(Name, At) then Result := TClass(Pointer(Types.Objects[At]));
end;

function FindType(const Name: string): TClass;
begin
  Result := LookupType(Name);
  if Result = nil then
    raise ESerializer.CreateFmt('Class %s is not registered: use RegisterJob, RegisterEvent or RegisterTypes at boot', [Name]);
end;

function IsDependency(ClassRef: TClass): Boolean;
begin
  Result := ClassRef.InheritsFrom(TInjectable) or Container.Bound(ClassRef);
end;

{ ---------- models ---------- }

function ModelKey(Model: TBindable): string;
begin
  if ModelKeyHook <> nil then Result := ModelKeyHook(Model) else Result := Model.GetRouteKey;
  if (Result = '') or (Result = '0') then
    raise ESerializer.CreateFmt('%s has not been saved yet: without a key it cannot be sent to the queue', [Model.ClassName]);
end;

function ModelTypeName(Cls: TClass): string;
begin
  if ModelTypeHook <> nil then Result := ModelTypeHook(Cls) else Result := Cls.ClassName;
end;

function FindModel(Cls: TBindableClass; const Key: string): TBindable;
begin
  if ModelFindHook <> nil then Result := ModelFindHook(Cls, Key)
  else Result := Cls.ResolveSoftDeletableRouteBinding(Key, '');
  if Result = nil then raise EModelMissing.CreateFmt('%s %s no longer exists', [Cls.ClassName, Key]);
end;

{ ---------- class layout ---------- }

function KindOf(Info: PTypeInfo; const Where: string): TKind;
begin
  case Info^.Kind of
    tkInteger, tkInt64: Result := skInt;
    tkQWord: Result := skQWord;
    tkBool: Result := skBool;
    tkAString: Result := skText;
    tkEnumeration: Result := skEnum;
    tkFloat:
      if (Info = TypeInfo(TDateTime)) or (Info = TypeInfo(TDate)) or (Info = TypeInfo(TTime)) then Result := skDate
      else if GetTypeData(Info)^.FloatType = ftCurr then Result := skMoney
      else Result := skFloat;
  else
    raise ESerializer.CreateFmt('%s: type %s cannot be sent to the queue', [Where, Info^.Name]);
  end;
end;

function BuildShape(ClassRef: TClass): PShape;
var
  Props: PPropList;
  I, Count, Index: Integer;
  Prop: PPropInfo;
  Field: TField;
  Where: string;
begin
  New(Result);
  try
    Result^.Cls := ClassRef;
    Result^.Next := nil;
    Props := nil;
    Count := 0;
    if ClassRef.ClassInfo <> nil then Count := GetPropList(PTypeInfo(ClassRef.ClassInfo), Props);
    try
      Index := 0;
      SetLength(Result^.Fields, Count);
      for I := 0 to Count - 1 do
      begin
        Prop := Props^[I];
        { a constant stored value lives in StoredProc itself }
        if (Prop^.SetProc = nil) or (Prop^.GetProc = nil) or (Prop^.PropType^.Kind in [tkInterface, tkInterfaceRaw]) or
          ((((Prop^.PropProcs shr 4) and 3) = ptConst) and (Prop^.StoredProc = nil)) then Continue;
        Field := Default(TField);
        Field.Info := Prop;
        Field.Name := Prop^.Name;
        Where := ClassRef.ClassName + '.' + Prop^.Name;
        case Prop^.PropType^.Kind of
          tkClass:
            begin
              Field.Cls := GetTypeData(Prop^.PropType)^.ClassType;
              if IsDependency(Field.Cls) then Continue;
              if Field.Cls.InheritsFrom(TJson) then Field.Kind := skJson
              else if Field.Cls.InheritsFrom(TBindable) then Field.Kind := skModel
              else if Field.Cls.InheritsFrom(TManagedList) then Field.Kind := skList
              else if Field.Cls.InheritsFrom(TManaged) then Field.Kind := skObject
              else
                raise ESerializer.CreateFmt('%s: %s is neither data (inherit from TManaged) nor a dependency (App.Bind or TInjectable)',
                  [Where, Field.Cls.ClassName]);
            end;
          tkSet: Field.Kind := skSet;
          tkDynArray:
            begin
              Field.Kind := skArray;
              Field.Item := GetTypeData(Prop^.PropType)^.ElType2;
              if Field.Item = nil then raise ESerializer.CreateFmt('%s: list without type information', [Where]);
              Field.ItemKind := KindOf(Field.Item, Where);
            end;
        else
          Field.Kind := KindOf(Prop^.PropType, Where);
        end;
        Result^.Fields[Index] := Field;
        Inc(Index);
      end;
      SetLength(Result^.Fields, Index);
    finally
      if Props <> nil then FreeMem(Props);
    end;
  except
    Dispose(Result);
    raise;
  end;
end;

{ lock-free read: a published layout never changes or leaves the list }
function ShapeOf(ClassRef: TClass): PShape;
var
  Last: Integer;

  function Search: PShape;
  begin
    Result := Shapes[Last];
    while (Result <> nil) and (Result^.Cls <> ClassRef) do Result := Result^.Next;
  end;

begin
  Last := (PtrUInt(ClassRef) shr 4) and High(Shapes);
  Result := Search;
  if Result <> nil then Exit;
  EnterCriticalSection(Lock);
  try
    Result := Search;
    if Result <> nil then Exit;
    Result := BuildShape(ClassRef);
    Result^.Next := Shapes[Last];
    WriteBarrier;
    Shapes[Last] := Result;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure CheckType(ClassRef: TClass);
begin
  ShapeOf(ClassRef);
end;

{ ---------- writing ---------- }

procedure WriteText(var Writer: TJsonWriter; const Text, Where: string);
var
  I: Integer;
begin
  for I := 1 to Length(Text) do
    if Text[I] >= #128 then
    begin
      if ValidUtf8(Text) <> Text then
        raise ESerializer.CreateFmt('%s has bytes that are not UTF-8 text: encode it as base64', [Where]);
      Break;
    end;
  Writer.Text(Text);
end;

procedure WriteDate(var Writer: TJsonWriter; Moment: TDateTime);
begin
  if Moment = 0 then Writer.Null else Writer.Text(FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss"."zzz', Moment, Dot));
end;

procedure WriteOrd(var Writer: TJsonWriter; Info: PTypeInfo; Address: Pointer);
begin
  case GetTypeData(Info)^.OrdType of
    otSByte: Writer.Int(PShortInt(Address)^);
    otUByte: Writer.Int(PByte(Address)^);
    otSWord: Writer.Int(PSmallInt(Address)^);
    otUWord: Writer.Int(PWord(Address)^);
    otULong: Writer.Int(PLongWord(Address)^);
  else
    Writer.Int(PLongInt(Address)^);
  end;
end;

procedure WriteArray(var Writer: TJsonWriter; const Field: TField; Data: Pointer; const Where: string);
var
  I: Integer;
  Address: Pointer;
  Step: SizeInt;
begin
  Step := GetTypeData(Field.Info^.PropType)^.ElSize;
  Writer.Ch('[');
  for I := 0 to DynArraySize(Data) - 1 do
  begin
    if I > 0 then Writer.Ch(',');
    Address := Data + I * Step;
    case Field.ItemKind of
      skInt: if Field.Item^.Kind = tkInt64 then Writer.Int(PInt64(Address)^) else WriteOrd(Writer, Field.Item, Address);
      skQWord: Writer.Add(UIntToStr(PQWord(Address)^));
      skBool: if PByte(Address)^ <> 0 then Writer.Add('true') else Writer.Add('false');
      skText: WriteText(Writer, PAnsiString(Address)^, Where);
      skDate: WriteDate(Writer, PDateTime(Address)^);
      skMoney: Writer.Money(PInt64(Address)^);
      skFloat:
        case GetTypeData(Field.Item)^.FloatType of
          ftSingle: Writer.Float(PSingle(Address)^);
          ftDouble: Writer.Float(PDouble(Address)^);
        else
          raise ESerializer.CreateFmt('%s: use Double', [Where]);
        end;
    else
      raise ESerializer.CreateFmt('%s: a list of %s cannot be sent to the queue', [Where, Field.Item^.Name]);
    end;
  end;
  Writer.Ch(']');
end;

procedure WriteObj(var Writer: TJsonWriter; Obj: TObject; Depth: Integer; Declared: TClass); forward;

{ the class is only written when it differs from the declared one, and then it must be registered to be rebuilt }
procedure WriteClassName(var Writer: TJsonWriter; Obj: TObject; Declared: TClass);
begin
  if Obj.ClassType = Declared then Exit;
  if LookupType(Obj.ClassName) <> Obj.ClassType then FindType(Obj.ClassName + ' (use RegisterTypes)');
  Writer.Add('"$class":');
  Writer.Text(Obj.ClassName);
  Writer.Ch(',');
end;

procedure WriteModel(var Writer: TJsonWriter; Model: TBindable; Declared: TClass);
begin
  Writer.Ch('{');
  WriteClassName(Writer, Model, Declared);
  Writer.Add('"$key":');
  Writer.Text(ModelKey(Model));
  Writer.Ch('}');
end;

procedure WriteObj(var Writer: TJsonWriter; Obj: TObject; Depth: Integer; Declared: TClass);
var
  Shape: PShape;
  Fields: ^TField;
  I, J: Integer;
  Instance: TObject;
  Where: string;
  List: TManagedList;
begin
  if Depth > MaxDepth then raise ESerializer.Create('Circular reference in ' + Obj.ClassName);
  Shape := ShapeOf(Obj.ClassType);
  Writer.Ch('{');
  WriteClassName(Writer, Obj, Declared);
  if (Writer.Len > 0) and (Writer.Buf[Writer.Len] = ',') then Dec(Writer.Len);
  for I := 0 to High(Shape^.Fields) do
  begin
    Fields := @Shape^.Fields[I];
    if Writer.Buf[Writer.Len] <> '{' then Writer.Ch(',');
    Writer.Text(Fields^.Name);
    Writer.Ch(':');
    Where := '';
    if Fields^.Kind in [skText, skArray] then Where := Obj.ClassName + '.' + Fields^.Name;
    case Fields^.Kind of
      skInt: Writer.Int(GetInt64Prop(Obj, Fields^.Info));
      skQWord: Writer.Add(UIntToStr(QWord(GetInt64Prop(Obj, Fields^.Info))));
      skBool: if GetOrdProp(Obj, Fields^.Info) <> 0 then Writer.Add('true') else Writer.Add('false');
      skText: WriteText(Writer, GetStrProp(Obj, Fields^.Info), Where);
      skDate: WriteDate(Writer, GetFloatProp(Obj, Fields^.Info));
      skMoney: Writer.Add(CurrToStr(GetFloatProp(Obj, Fields^.Info), Dot));
      skFloat: Writer.Float(GetFloatProp(Obj, Fields^.Info));
      skEnum: Writer.Text(GetEnumProp(Obj, Fields^.Info));
      skSet: Writer.Text(GetSetProp(Obj, Fields^.Info, False));
      skArray: WriteArray(Writer, Fields^, GetDynArrayProp(Obj, Fields^.Info), Where);
    else
      Instance := GetObjectProp(Obj, Fields^.Info);
      if Instance = nil then Writer.Null
      else
        case Fields^.Kind of
          skJson: Writer.Obj(Instance, 0);
          skModel: WriteModel(Writer, TBindable(Instance), Fields^.Cls);
          skList:
            begin
              List := TManagedList(Instance);
              Writer.Ch('[');
              for J := 0 to List.Count - 1 do
              begin
                if J > 0 then Writer.Ch(',');
                if List[J] is TBindable then WriteModel(Writer, TBindable(List[J]), nil)
                else WriteObj(Writer, List[J], Depth + 1, nil);
              end;
              Writer.Ch(']');
            end;
        else
          WriteObj(Writer, Instance, Depth + 1, Fields^.Cls);
        end;
    end;
  end;
  Writer.Ch('}');
end;

function SerializeObject(Obj: TObject): string;
var
  Writer: TJsonWriter;
begin
  Writer.Len := 0;
  Writer.Buf := '';
  SetLength(Writer.Buf, 256);
  WriteObj(Writer, Obj, 0, Obj.ClassType);
  Result := Writer.Done;
end;

{ ---------- reading ---------- }

function ReadInt(Json: TJson; const Where: string): Int64;
begin
  if not Json.TryInt(Result) then raise ESerializer.CreateFmt('%s: invalid number', [Where]);
end;

function ReadFloat(Json: TJson; const Where: string): Double;
begin
  if not Json.TryFloat(Result) then raise ESerializer.CreateFmt('%s: invalid number', [Where]);
end;

function ReadMoney(Json: TJson; const Where: string): Currency;
begin
  if not TryStrToCurr(Json.AsString, Result, Dot) then raise ESerializer.CreateFmt('%s: invalid value', [Where]);
end;

function ReadDate(Json: TJson; const Where: string): TDateTime;
var
  Text: string;

  function NumberAt(At, Len: Integer): Word;
  begin
    Result := StrToIntDef(Copy(Text, At, Len), 9999);
  end;

var
  Moment, Instant: TDateTime;
begin
  if Json.Kind = jkNull then Exit(0);
  Text := Json.AsString;
  if not TryEncodeDate(NumberAt(1, 4), NumberAt(6, 2), NumberAt(9, 2), Moment) or not TryEncodeTime(NumberAt(12, 2), NumberAt(15, 2), NumberAt(18, 2), NumberAt(21, 3), Instant) then
    raise ESerializer.CreateFmt('%s: invalid date', [Where]);
  Result := ComposeDateTime(Moment, Instant);
end;

procedure ReadArray(Obj: TObject; const Field: TField; Json: TJson; const Where: string);
var
  Data, Address: Pointer;
  Len: SizeInt;
  Step: SizeInt;
  Child: TJson;
  Value: Int64;
begin
  Data := nil;
  Len := Json.Count;
  Step := GetTypeData(Field.Info^.PropType)^.ElSize;
  DynArraySetLength(Data, Field.Info^.PropType, 1, @Len);
  try
    Address := Data;
    Child := Json.First;
    while Child <> nil do
    begin
      case Field.ItemKind of
        skInt:
          begin
            Value := ReadInt(Child, Where);
            case Step of
              1: PByte(Address)^ := Byte(Value);
              2: PWord(Address)^ := Word(Value);
              4: PLongWord(Address)^ := LongWord(Value);
            else
              PInt64(Address)^ := Value;
            end;
          end;
        skQWord: PQWord(Address)^ := StrToQWord(Child.AsString);
        skBool: PByte(Address)^ := Ord(Child.AsBool);
        skText: PAnsiString(Address)^ := Child.AsString;
        skDate: PDateTime(Address)^ := ReadDate(Child, Where);
        skMoney: PCurrency(Address)^ := ReadMoney(Child, Where);
        skFloat: if Step = 4 then PSingle(Address)^ := ReadFloat(Child, Where) else PDouble(Address)^ := ReadFloat(Child, Where);
      end;
      Inc(Address, Step);
      Child := Child.Next;
    end;
    SetDynArrayProp(Obj, Field.Info, Data);
  finally
    DynArrayClear(Data, Field.Info^.PropType);
  end;
end;

function ReadObj(Json: TJson; Declared: TClass): TObject;
var
  ClassRef: TClass;
  Node: TJson;
begin
  if Json.Kind = jkNull then Exit(nil);
  ClassRef := Declared;
  Node := Json.Find('$class');
  if Node <> nil then ClassRef := FindType(Node.AsString);
  if ClassRef = nil then raise ESerializer.Create('List item without a class');
  if (Declared <> nil) and not ClassRef.InheritsFrom(Declared) then
    raise ESerializer.CreateFmt('%s does not inherit from %s', [ClassRef.ClassName, Declared.ClassName]);
  Node := Json.Find('$key');
  if ClassRef.InheritsFrom(TBindable) and (Node <> nil) then Exit(FindModel(TBindableClass(ClassRef), Node.AsString));
  Result := TManagedClass(ClassRef).Create;
  RestoreObject(Result, Json);
end;

{ Models of the same class are loaded in a single query, in the order they were stored. Those that no longer exist are left out }
procedure ReadList(Json: TJson; List: TManagedList);
var
  Child, Node, Document: TJson;
  Cls: TBindableClass;
  Keys: TStringArray;
  Found: TManagedList;
  Index: TStringList;
  I, At: Integer;
  Same: Boolean;
begin
  Child := Json.First;
  Cls := nil;
  Same := Child <> nil;
  Keys := nil;
  while (Child <> nil) and Same do
  begin
    Node := nil;
    Document := nil;
    if Child.Kind = jkObject then
    begin
      Node := Child.Find('$key');
      Document := Child.Find('$class');
    end;
    Same := (Node <> nil) and (Document <> nil) and FindType(Document.AsString).InheritsFrom(TBindable);
    if not Same then Break;
    if Cls = nil then Cls := TBindableClass(FindType(Document.AsString));
    Same := FindType(Document.AsString) = TClass(Cls);
    SetLength(Keys, Length(Keys) + 1);
    Keys[High(Keys)] := Node.AsString;
    Child := Child.Next;
  end;
  if Same and (ModelLoadHook <> nil) then
  begin
    Found := TManagedList.Create;
    ModelLoadHook(Cls, Keys, Found);
    Index := TStringList.Create;
    try
      Index.UseLocale := False;
      Index.CaseSensitive := True;
      Index.Sorted := True;
      for I := 0 to Found.Count - 1 do Index.AddObject(ModelKey(TBindable(Found[I])), Found[I]);
      for I := 0 to High(Keys) do
        if Index.Find(Keys[I], At) then List.Add(Index.Objects[At]);
    finally
      Index.Free;
    end;
    Exit;
  end;
  Child := Json.First;
  while Child <> nil do
  begin
    try
      List.Add(ReadObj(Child, nil));
    except
      on EModelMissing do ;
    end;
    Child := Child.Next;
  end;
end;

procedure RestoreObject(Obj: TObject; Source: TJson);
var
  Shape: PShape;
  Fields: ^TField;
  I: Integer;
  Json: TJson;
  Where: string;
  List: TManagedList;
begin
  Scope;
  Shape := ShapeOf(Obj.ClassType);
  for I := 0 to High(Shape^.Fields) do
  begin
    Fields := @Shape^.Fields[I];
    Json := Source.Find(Fields^.Name);
    if Json = nil then Continue;
    Where := Fields^.Name;
    case Fields^.Kind of
      skInt: SetInt64Prop(Obj, Fields^.Info, ReadInt(Json, Where));
      skQWord: SetInt64Prop(Obj, Fields^.Info, Int64(StrToQWord(Json.AsString)));
      skBool: SetOrdProp(Obj, Fields^.Info, Ord(Json.AsBool));
      skText: SetStrProp(Obj, Fields^.Info, Json.AsString);
      skDate: SetFloatProp(Obj, Fields^.Info, ReadDate(Json, Where));
      skMoney: SetFloatProp(Obj, Fields^.Info, ReadMoney(Json, Where));
      skFloat: SetFloatProp(Obj, Fields^.Info, ReadFloat(Json, Where));
      skEnum: SetEnumProp(Obj, Fields^.Info, Json.AsString);
      skSet: SetSetProp(Obj, Fields^.Info, Json.AsString);
      skArray: ReadArray(Obj, Fields^, Json, Where);
      skJson: if Json.Kind = jkNull then SetObjectProp(Obj, Fields^.Info, nil) else SetObjectProp(Obj, Fields^.Info, Json);
      skModel, skObject: SetObjectProp(Obj, Fields^.Info, ReadObj(Json, Fields^.Cls));
      skList:
        if Json.Kind = jkNull then SetObjectProp(Obj, Fields^.Info, nil)
        else
        begin
          if ModelListHook <> nil then List := ModelListHook(Fields^.Cls) else List := TListClass(Fields^.Cls).Create;
          ReadList(Json, List);
          SetObjectProp(Obj, Fields^.Info, List);
        end;
    end;
  end;
end;

procedure RestoreObject(Obj: TObject; const Source: string);
begin
  RestoreObject(Obj, ParseJson(Source));
end;

function DataMatches(const Source: string; const Values: array of TJsonValue): Boolean;
var
  Data, Value: TJson;
  Index: Integer;
  Want: string;
begin
  Result := False;
  if Odd(Length(Values)) then raise ESerializer.Create('Expected values go in pairs: name, value');
  Data := ParseJson(Source);
  Index := 0;
  while Index < High(Values) do
  begin
    Value := Data.Find(Values[Index].AsText);
    if (Values[Index + 1].AsObject <> nil) and (Values[Index + 1].AsObject is TBindable) then
    begin
      Want := ModelKey(TBindable(Values[Index + 1].AsObject));
      if (Value <> nil) and (Value.Kind = jkObject) then Value := Value.Find('$key');
    end
    else Want := TJson.From(Values[Index + 1]).AsString;
    if (Value = nil) or (Value.AsString <> Want) then Exit;
    Inc(Index, 2);
  end;
  Result := True;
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
  InitCriticalSection(Lock);
  Types := TStringList.Create;
  Types.UseLocale := False;
  Types.CaseSensitive := True;
  Types.Sorted := True;
  Dot := DefaultFormatSettings;
  Dot.DecimalSeparator := '.';

finalization
  FreeShapes;
  Types.Free;
  DoneCriticalSection(Lock);

end.
