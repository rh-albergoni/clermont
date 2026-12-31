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
{ for tests: does the object stored in Source have these values? DataMatches(S, ['InvoiceId', 5, 'Customer', Customer]) }
function DataMatches(const Source: string; const Values: array of TJsonValue): Boolean;
{ raises ESerializer now if the class has something that cannot be stored }
procedure CheckType(C: TClass);
{ interfaces and classes like these are left to the container }
function IsDependency(C: TClass): Boolean;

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

function IsDependency(C: TClass): Boolean;
begin
  Result := C.InheritsFrom(TInjectable) or Container.Bound(C);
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

function KindOf(T: PTypeInfo; const Where: string): TKind;
begin
  case T^.Kind of
    tkInteger, tkInt64: Result := skInt;
    tkQWord: Result := skQWord;
    tkBool: Result := skBool;
    tkAString: Result := skText;
    tkEnumeration: Result := skEnum;
    tkFloat:
      if (T = TypeInfo(TDateTime)) or (T = TypeInfo(TDate)) or (T = TypeInfo(TTime)) then Result := skDate
      else if GetTypeData(T)^.FloatType = ftCurr then Result := skMoney
      else Result := skFloat;
  else
    raise ESerializer.CreateFmt('%s: type %s cannot be sent to the queue', [Where, T^.Name]);
  end;
end;

function BuildShape(C: TClass): PShape;
var
  Props: PPropList;
  I, N, K: Integer;
  P: PPropInfo;
  F: TField;
  Where: string;
begin
  New(Result);
  try
    Result^.Cls := C;
    Result^.Next := nil;
    Props := nil;
    N := 0;
    if C.ClassInfo <> nil then N := GetPropList(PTypeInfo(C.ClassInfo), Props);
    try
      K := 0;
      SetLength(Result^.Fields, N);
      for I := 0 to N - 1 do
      begin
        P := Props^[I];
        { a constant stored value lives in StoredProc itself }
        if (P^.SetProc = nil) or (P^.GetProc = nil) or (P^.PropType^.Kind in [tkInterface, tkInterfaceRaw]) or
          ((((P^.PropProcs shr 4) and 3) = ptConst) and (P^.StoredProc = nil)) then Continue;
        F := Default(TField);
        F.Info := P;
        F.Name := P^.Name;
        Where := C.ClassName + '.' + P^.Name;
        case P^.PropType^.Kind of
          tkClass:
            begin
              F.Cls := GetTypeData(P^.PropType)^.ClassType;
              if IsDependency(F.Cls) then Continue;
              if F.Cls.InheritsFrom(TJson) then F.Kind := skJson
              else if F.Cls.InheritsFrom(TBindable) then F.Kind := skModel
              else if F.Cls.InheritsFrom(TManagedList) then F.Kind := skList
              else if F.Cls.InheritsFrom(TManaged) then F.Kind := skObject
              else
                raise ESerializer.CreateFmt('%s: %s is neither data (inherit from TManaged) nor a dependency (App.Bind or TInjectable)',
                  [Where, F.Cls.ClassName]);
            end;
          tkSet: F.Kind := skSet;
          tkDynArray:
            begin
              F.Kind := skArray;
              F.Item := GetTypeData(P^.PropType)^.ElType2;
              if F.Item = nil then raise ESerializer.CreateFmt('%s: list without type information', [Where]);
              F.ItemKind := KindOf(F.Item, Where);
            end;
        else
          F.Kind := KindOf(P^.PropType, Where);
        end;
        Result^.Fields[K] := F;
        Inc(K);
      end;
      SetLength(Result^.Fields, K);
    finally
      if Props <> nil then FreeMem(Props);
    end;
  except
    Dispose(Result);
    raise;
  end;
end;

{ lock-free read: a published layout never changes or leaves the list }
function ShapeOf(C: TClass): PShape;
var
  H: Integer;

  function Search: PShape;
  begin
    Result := Shapes[H];
    while (Result <> nil) and (Result^.Cls <> C) do Result := Result^.Next;
  end;

begin
  H := (PtrUInt(C) shr 4) and High(Shapes);
  Result := Search;
  if Result <> nil then Exit;
  EnterCriticalSection(Lock);
  try
    Result := Search;
    if Result <> nil then Exit;
    Result := BuildShape(C);
    Result^.Next := Shapes[H];
    WriteBarrier;
    Shapes[H] := Result;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure CheckType(C: TClass);
begin
  ShapeOf(C);
end;

{ ---------- writing ---------- }

procedure WriteText(var W: TJsonWriter; const S, Where: string);
var
  I: Integer;
begin
  for I := 1 to Length(S) do
    if S[I] >= #128 then
    begin
      if ValidUtf8(S) <> S then
        raise ESerializer.CreateFmt('%s has bytes that are not UTF-8 text: encode it as base64', [Where]);
      Break;
    end;
  W.Text(S);
end;

procedure WriteDate(var W: TJsonWriter; V: TDateTime);
begin
  if V = 0 then W.Null else W.Text(FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss"."zzz', V, Dot));
end;

procedure WriteOrd(var W: TJsonWriter; T: PTypeInfo; P: Pointer);
begin
  case GetTypeData(T)^.OrdType of
    otSByte: W.Int(PShortInt(P)^);
    otUByte: W.Int(PByte(P)^);
    otSWord: W.Int(PSmallInt(P)^);
    otUWord: W.Int(PWord(P)^);
    otULong: W.Int(PLongWord(P)^);
  else
    W.Int(PLongInt(P)^);
  end;
end;

procedure WriteArray(var W: TJsonWriter; const F: TField; Data: Pointer; const Where: string);
var
  I: Integer;
  P: Pointer;
  Step: SizeInt;
begin
  Step := GetTypeData(F.Info^.PropType)^.ElSize;
  W.Ch('[');
  for I := 0 to DynArraySize(Data) - 1 do
  begin
    if I > 0 then W.Ch(',');
    P := Data + I * Step;
    case F.ItemKind of
      skInt: if F.Item^.Kind = tkInt64 then W.Int(PInt64(P)^) else WriteOrd(W, F.Item, P);
      skQWord: W.Add(UIntToStr(PQWord(P)^));
      skBool: if PByte(P)^ <> 0 then W.Add('true') else W.Add('false');
      skText: WriteText(W, PAnsiString(P)^, Where);
      skDate: WriteDate(W, PDateTime(P)^);
      skMoney: W.Money(PInt64(P)^);
      skFloat:
        case GetTypeData(F.Item)^.FloatType of
          ftSingle: W.Float(PSingle(P)^);
          ftDouble: W.Float(PDouble(P)^);
        else
          raise ESerializer.CreateFmt('%s: use Double', [Where]);
        end;
    else
      raise ESerializer.CreateFmt('%s: a list of %s cannot be sent to the queue', [Where, F.Item^.Name]);
    end;
  end;
  W.Ch(']');
end;

procedure WriteObj(var W: TJsonWriter; Obj: TObject; Depth: Integer; Declared: TClass); forward;

{ the class is only written when it differs from the declared one, and then it must be registered to be rebuilt }
procedure WriteClassName(var W: TJsonWriter; Obj: TObject; Declared: TClass);
begin
  if Obj.ClassType = Declared then Exit;
  if LookupType(Obj.ClassName) <> Obj.ClassType then FindType(Obj.ClassName + ' (use RegisterTypes)');
  W.Add('"$class":');
  W.Text(Obj.ClassName);
  W.Ch(',');
end;

procedure WriteModel(var W: TJsonWriter; Model: TBindable; Declared: TClass);
begin
  W.Ch('{');
  WriteClassName(W, Model, Declared);
  W.Add('"$key":');
  W.Text(ModelKey(Model));
  W.Ch('}');
end;

procedure WriteObj(var W: TJsonWriter; Obj: TObject; Depth: Integer; Declared: TClass);
var
  S: PShape;
  F: ^TField;
  I, J: Integer;
  O: TObject;
  Where: string;
  List: TManagedList;
begin
  if Depth > MaxDepth then raise ESerializer.Create('Circular reference in ' + Obj.ClassName);
  S := ShapeOf(Obj.ClassType);
  W.Ch('{');
  WriteClassName(W, Obj, Declared);
  if (W.Len > 0) and (W.Buf[W.Len] = ',') then Dec(W.Len);
  for I := 0 to High(S^.Fields) do
  begin
    F := @S^.Fields[I];
    if W.Buf[W.Len] <> '{' then W.Ch(',');
    W.Text(F^.Name);
    W.Ch(':');
    Where := '';
    if F^.Kind in [skText, skArray] then Where := Obj.ClassName + '.' + F^.Name;
    case F^.Kind of
      skInt: W.Int(GetInt64Prop(Obj, F^.Info));
      skQWord: W.Add(UIntToStr(QWord(GetInt64Prop(Obj, F^.Info))));
      skBool: if GetOrdProp(Obj, F^.Info) <> 0 then W.Add('true') else W.Add('false');
      skText: WriteText(W, GetStrProp(Obj, F^.Info), Where);
      skDate: WriteDate(W, GetFloatProp(Obj, F^.Info));
      skMoney: W.Add(CurrToStr(GetFloatProp(Obj, F^.Info), Dot));
      skFloat: W.Float(GetFloatProp(Obj, F^.Info));
      skEnum: W.Text(GetEnumProp(Obj, F^.Info));
      skSet: W.Text(GetSetProp(Obj, F^.Info, False));
      skArray: WriteArray(W, F^, GetDynArrayProp(Obj, F^.Info), Where);
    else
      O := GetObjectProp(Obj, F^.Info);
      if O = nil then W.Null
      else
        case F^.Kind of
          skJson: W.Obj(O, 0);
          skModel: WriteModel(W, TBindable(O), F^.Cls);
          skList:
            begin
              List := TManagedList(O);
              W.Ch('[');
              for J := 0 to List.Count - 1 do
              begin
                if J > 0 then W.Ch(',');
                if List[J] is TBindable then WriteModel(W, TBindable(List[J]), nil)
                else WriteObj(W, List[J], Depth + 1, nil);
              end;
              W.Ch(']');
            end;
        else
          WriteObj(W, O, Depth + 1, F^.Cls);
        end;
    end;
  end;
  W.Ch('}');
end;

function SerializeObject(Obj: TObject): string;
var
  W: TJsonWriter;
begin
  W.Len := 0;
  W.Buf := '';
  SetLength(W.Buf, 256);
  WriteObj(W, Obj, 0, Obj.ClassType);
  Result := W.Done;
end;

{ ---------- reading ---------- }

function ReadInt(J: TJson; const Where: string): Int64;
begin
  if not J.TryInt(Result) then raise ESerializer.CreateFmt('%s: invalid number', [Where]);
end;

function ReadFloat(J: TJson; const Where: string): Double;
begin
  if not J.TryFloat(Result) then raise ESerializer.CreateFmt('%s: invalid number', [Where]);
end;

function ReadMoney(J: TJson; const Where: string): Currency;
begin
  if not TryStrToCurr(J.AsString, Result, Dot) then raise ESerializer.CreateFmt('%s: invalid value', [Where]);
end;

function ReadDate(J: TJson; const Where: string): TDateTime;
var
  S: string;

  function N(At, Len: Integer): Word;
  begin
    Result := StrToIntDef(Copy(S, At, Len), 9999);
  end;

var
  D, T: TDateTime;
begin
  if J.Kind = jkNull then Exit(0);
  S := J.AsString;
  if not TryEncodeDate(N(1, 4), N(6, 2), N(9, 2), D) or not TryEncodeTime(N(12, 2), N(15, 2), N(18, 2), N(21, 3), T) then
    raise ESerializer.CreateFmt('%s: invalid date', [Where]);
  Result := ComposeDateTime(D, T);
end;

procedure ReadArray(Obj: TObject; const F: TField; J: TJson; const Where: string);
var
  Data, P: Pointer;
  Len: SizeInt;
  Step: SizeInt;
  C: TJson;
  V: Int64;
begin
  Data := nil;
  Len := J.Count;
  Step := GetTypeData(F.Info^.PropType)^.ElSize;
  DynArraySetLength(Data, F.Info^.PropType, 1, @Len);
  try
    P := Data;
    C := J.First;
    while C <> nil do
    begin
      case F.ItemKind of
        skInt:
          begin
            V := ReadInt(C, Where);
            case Step of
              1: PByte(P)^ := Byte(V);
              2: PWord(P)^ := Word(V);
              4: PLongWord(P)^ := LongWord(V);
            else
              PInt64(P)^ := V;
            end;
          end;
        skQWord: PQWord(P)^ := StrToQWord(C.AsString);
        skBool: PByte(P)^ := Ord(C.AsBool);
        skText: PAnsiString(P)^ := C.AsString;
        skDate: PDateTime(P)^ := ReadDate(C, Where);
        skMoney: PCurrency(P)^ := ReadMoney(C, Where);
        skFloat: if Step = 4 then PSingle(P)^ := ReadFloat(C, Where) else PDouble(P)^ := ReadFloat(C, Where);
      end;
      Inc(P, Step);
      C := C.Next;
    end;
    SetDynArrayProp(Obj, F.Info, Data);
  finally
    DynArrayClear(Data, F.Info^.PropType);
  end;
end;

function ReadObj(J: TJson; Declared: TClass): TObject;
var
  C: TClass;
  N: TJson;
begin
  if J.Kind = jkNull then Exit(nil);
  C := Declared;
  N := J.Find('$class');
  if N <> nil then C := FindType(N.AsString);
  if C = nil then raise ESerializer.Create('List item without a class');
  if (Declared <> nil) and not C.InheritsFrom(Declared) then
    raise ESerializer.CreateFmt('%s does not inherit from %s', [C.ClassName, Declared.ClassName]);
  N := J.Find('$key');
  if C.InheritsFrom(TBindable) and (N <> nil) then Exit(FindModel(TBindableClass(C), N.AsString));
  Result := TManagedClass(C).Create;
  RestoreObject(Result, J);
end;

{ Models of the same class are loaded in a single query, in the order they were stored. Those that no longer exist are left out }
procedure ReadList(J: TJson; List: TManagedList);
var
  C, K, N: TJson;
  Cls: TBindableClass;
  Keys: TStringArray;
  Found: TManagedList;
  Index: TStringList;
  I, At: Integer;
  Same: Boolean;
begin
  C := J.First;
  Cls := nil;
  Same := C <> nil;
  Keys := nil;
  while (C <> nil) and Same do
  begin
    K := nil;
    N := nil;
    if C.Kind = jkObject then
    begin
      K := C.Find('$key');
      N := C.Find('$class');
    end;
    Same := (K <> nil) and (N <> nil) and FindType(N.AsString).InheritsFrom(TBindable);
    if not Same then Break;
    if Cls = nil then Cls := TBindableClass(FindType(N.AsString));
    Same := FindType(N.AsString) = TClass(Cls);
    SetLength(Keys, Length(Keys) + 1);
    Keys[High(Keys)] := K.AsString;
    C := C.Next;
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
  C := J.First;
  while C <> nil do
  begin
    try
      List.Add(ReadObj(C, nil));
    except
      on EModelMissing do ;
    end;
    C := C.Next;
  end;
end;

procedure RestoreObject(Obj: TObject; Source: TJson);
var
  S: PShape;
  F: ^TField;
  I: Integer;
  J: TJson;
  Where: string;
  List: TManagedList;
begin
  Scope;
  S := ShapeOf(Obj.ClassType);
  for I := 0 to High(S^.Fields) do
  begin
    F := @S^.Fields[I];
    J := Source.Find(F^.Name);
    if J = nil then Continue;
    Where := F^.Name;
    case F^.Kind of
      skInt: SetInt64Prop(Obj, F^.Info, ReadInt(J, Where));
      skQWord: SetInt64Prop(Obj, F^.Info, Int64(StrToQWord(J.AsString)));
      skBool: SetOrdProp(Obj, F^.Info, Ord(J.AsBool));
      skText: SetStrProp(Obj, F^.Info, J.AsString);
      skDate: SetFloatProp(Obj, F^.Info, ReadDate(J, Where));
      skMoney: SetFloatProp(Obj, F^.Info, ReadMoney(J, Where));
      skFloat: SetFloatProp(Obj, F^.Info, ReadFloat(J, Where));
      skEnum: SetEnumProp(Obj, F^.Info, J.AsString);
      skSet: SetSetProp(Obj, F^.Info, J.AsString);
      skArray: ReadArray(Obj, F^, J, Where);
      skJson: if J.Kind = jkNull then SetObjectProp(Obj, F^.Info, nil) else SetObjectProp(Obj, F^.Info, J);
      skModel, skObject: SetObjectProp(Obj, F^.Info, ReadObj(J, F^.Cls));
      skList:
        if J.Kind = jkNull then SetObjectProp(Obj, F^.Info, nil)
        else
        begin
          if ModelListHook <> nil then List := ModelListHook(F^.Cls) else List := TListClass(F^.Cls).Create;
          ReadList(J, List);
          SetObjectProp(Obj, F^.Info, List);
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
  Data, V: TJson;
  K: Integer;
  Want: string;
begin
  Result := False;
  if Odd(Length(Values)) then raise ESerializer.Create('Expected values go in pairs: name, value');
  Data := ParseJson(Source);
  K := 0;
  while K < High(Values) do
  begin
    V := Data.Find(Values[K].AsText);
    if (Values[K + 1].AsObject <> nil) and (Values[K + 1].AsObject is TBindable) then
    begin
      Want := ModelKey(TBindable(Values[K + 1].AsObject));
      if (V <> nil) and (V.Kind = jkObject) then V := V.Find('$key');
    end
    else Want := TJson.From(Values[K + 1]).AsString;
    if (V = nil) or (V.AsString <> Want) then Exit;
    Inc(K, 2);
  end;
  Result := True;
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
