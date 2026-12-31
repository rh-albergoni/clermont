{ Model factories:

    TCustomerFactory = class(TFactory<TCustomer>)
    public
      procedure Definition(Model: TCustomer); override;
      function Inactive: TCustomerFactory;               state: returns State(...) cast, or Self
    end;

    TCustomerFactory.New.Create                          saves one
    TCustomerFactory.New.Inactive.Count(3).Create        saves three and returns the list
    TCustomerFactory.New.Has(TOrderFactory.New.Count(2)).Create

  Needs an open scope: factories, models and lists die with it.
  The methods change the factory itself, not a copy.

  ModelAdapter is what knows the model; the default (TOrmAdapter) uses Clermont.Orm. }
unit Clermont.Factory;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, TypInfo, Clermont.Scope, Clermont.Json, Clermont.Db.Driver, Clermont.Orm, Clermont.Faker;

type
  EFactory = class(Exception);

  { What the factory needs from a model }
  TModelAdapter = class
  public
    { empty instance, with the model's events and initial values }
    function NewModel(C: TClass): TObject; virtual; abstract;
    procedure Save(Model: TObject); virtual; abstract;
    { column name, in snake_case, without mass assignment protection }
    procedure SetAttribute(Model: TObject; const Name: string; const V: TDbValue); virtual; abstract;
    function GetKey(Model: TObject): TDbValue; virtual; abstract;
    { attributes as JSON (Raw) }
    function Attributes(Model: TObject): TJson; virtual; abstract;
    { belongsTo: points Child to Parent. Relation '' = by naming convention }
    procedure Associate(Child, Parent: TObject; const Relation: string); virtual; abstract;
    { hasOne, hasMany, morphMany: points Child (not saved yet) to Parent }
    procedure SetParent(Child, Parent: TObject; const Relation: string); virtual; abstract;
    { is the relation from Parent to Child models many-to-many? }
    function IsManyToMany(Parent: TObject; Child: TClass; const Relation: string): Boolean; virtual; abstract;
    { saves the pivot table row. Pivot = name, value, name, value... }
    procedure Attach(Parent, Child: TObject; const Relation: string; const Pivot: array of TDbValue); virtual; abstract;
    { this thread only. Use MuteModelEvents, which counts nested calls }
    procedure MuteEvents(Mute: Boolean); virtual; abstract;
    procedure Unguard(On_: Boolean); virtual; abstract;
  end;

  { Resolves attributes through published properties and keys by convention: Child.CustomerId := Parent.Id }
  TRttiModelAdapter = class(TModelAdapter)
  public
    procedure SetAttribute(Model: TObject; const Name: string; const V: TDbValue); override;
    function GetKey(Model: TObject): TDbValue; override;
    function Attributes(Model: TObject): TJson; override;
    procedure Associate(Child, Parent: TObject; const Relation: string); override;
    procedure SetParent(Child, Parent: TObject; const Relation: string); override;
    function IsManyToMany(Parent: TObject; Child: TClass; const Relation: string): Boolean; override;
  end;

  { Clermont.Orm models. Without a declared relation, the naming convention applies: Child.customer_id }
  TOrmAdapter = class(TModelAdapter)
  public
    function NewModel(C: TClass): TObject; override;
    procedure Save(Model: TObject); override;
    procedure SetAttribute(Model: TObject; const Name: string; const V: TDbValue); override;
    function GetKey(Model: TObject): TDbValue; override;
    function Attributes(Model: TObject): TJson; override;
    procedure Associate(Child, Parent: TObject; const Relation: string); override;
    procedure SetParent(Child, Parent: TObject; const Relation: string); override;
    function IsManyToMany(Parent: TObject; Child: TClass; const Relation: string): Boolean; override;
    procedure Attach(Parent, Child: TObject; const Relation: string; const Pivot: array of TDbValue); override;
    procedure MuteEvents(Mute: Boolean); override;
    procedure Unguard(On_: Boolean); override;
  end;

  TFactoryBase = class;
  TFactoryClass = class of TFactoryBase;

  TObjectProc = procedure(Model: TObject) of object;
  TObjectParentProc = procedure(Model, Parent: TObject) of object;
  TObjectIndexProc = procedure(Model: TObject; Index: Integer) of object;
  TObjectArray = array of TObject;

  { factory with a count: returns lists }
  TFactoryManyBase = class(TManaged)
  protected
    FCore: TFactoryBase;
  end;

  { non-generic part; use TFactory<T> }
  TFactoryBase = class(TManaged)
  private type
    TStepKind = (skProc, skParentProc, skIndexProc, skPairs, skCycle);
    TStep = record
      Kind: TStepKind;
      Method: TMethod;
      Pairs: TDbValues; { skPairs: name, value...; skCycle: name and then one value at a time }
    end;
    THasKind = (hkGuess, hkAttached);
    THas = record
      Kind: THasKind;
      Factory: TFactoryBase;  { or }
      Models: TObjectArray;   { existing models, in HasAttached }
      Relation: string;
      Pivot: TDbValues;
    end;
    TFor = record
      Factory: TFactoryBase;
      Model: TObject;
      Relation: string;
    end;
  private
    FCount, FIndex: Integer;
    FSteps: array of TStep;
    FHas: array of THas;
    FFor: array of TFor;
    FRecycle: TObjectArray;
    FMaking, FCreating: array of TMethod;
    FWithoutParents, FInherited: Boolean;
    FParent: TObject;
    procedure StoreAll(const L: TObjectArray);
    procedure CreateHas(Model: TObject);
    function RandomRecycled(C: TClass): TObject;
    { value that State, Create([...]) or Sequence will give this column }
    function GivenValue(const Col: string; out V: TDbValue): Boolean;
    procedure Inherit(F: TFactoryBase);
  protected
    procedure DoDefinition(Model: TObject); virtual; abstract;
    procedure AddMethod(Kind: TStepKind; const M: TMethod);
    procedure AddPairs(const Pairs: array of TDbValue);
    procedure AddCycle(const Name: string; const Values: array of TDbValue);
    procedure AddHas(F: TFactoryBase; const Relation: string);
    procedure AddHasMany(M: TFactoryManyBase; const Relation: string);
    procedure AddAttached(F: TFactoryBase; Many: TFactoryManyBase; const Models: array of TObject;
      const Pivot: array of TDbValue; const Relation: string);
    procedure AddFor(F: TFactoryBase; Model: TObject; const Relation: string);
    procedure AddRecycle(const Models: array of TObject);
    procedure AddMaking(const M: TMethod);
    procedure AddCreating(const M: TMethod);
    procedure SetCount(N: Integer);
    function MakeModels(N: Integer): TObjectArray;
    function CreateModels(N: Integer): TObjectArray;
    function CreateQuiet(N: Integer): TObjectArray;
    function RawModels(N: Integer): TJson;
    procedure SetWithoutParents;
    procedure AddRecycleList(L: TManagedList);
    { For use in Definition: key of the model this factory needs as a parent. Reuses the one from ForModel or
      Recycle; otherwise creates one. Returns 0 with WithoutParents:
        Model.CustomerId := ParentId(TCustomerFactory);
        Model.SellerId := ParentId(TCustomerFactory, 'seller');   relation with another name }
    function ParentId(F: TFactoryClass; const Relation: string = ''): Int64;
    function ParentKey(F: TFactoryClass; const Relation: string = ''): TDbValue;
    { call the states and AfterMaking/AfterCreating that always apply }
    procedure Configure; virtual;
    { data generator, same as Fake }
    function Faker: TFaker;
    { owner model, when this factory runs inside a Has }
    property ParentModel: TObject read FParent;
  public
    constructor New; virtual;
    class function ModelClass: TClass; virtual; abstract;
  end;

  generic TFactoryMany<T> = class(TFactoryManyBase)
  public type
    TList = specialize TCollection<T>;
    TModelProc = procedure(Model: T) of object;
    TModelParentProc = procedure(Model: T; Parent: TObject) of object;
    TModelIndexProc = procedure(Model: T; Index: Integer) of object;
  public
    { done by TFactory.Count }
    constructor Wrap(Core: TFactoryBase);
    function State(const Pairs: array of TDbValue): TFactoryMany; overload;
    function State(Proc: TModelProc): TFactoryMany; overload;
    function StateWithParent(Proc: TModelParentProc): TFactoryMany;
    function Sequence(const Name: string; const Values: array of TDbValue): TFactoryMany; overload;
    function Sequence(Proc: TModelIndexProc): TFactoryMany; overload;
    function Trashed: TFactoryMany;
    function Has(F: TFactoryBase; const Relation: string = ''): TFactoryMany; overload;
    function Has(F: TFactoryManyBase; const Relation: string = ''): TFactoryMany; overload;
    function HasAttached(F: TFactoryBase; const Pivot: array of TDbValue; const Relation: string = ''): TFactoryMany; overload;
    function HasAttached(F: TFactoryManyBase; const Pivot: array of TDbValue; const Relation: string = ''): TFactoryMany; overload;
    function HasAttached(const Models: array of TObject; const Pivot: array of TDbValue; const Relation: string = ''): TFactoryMany; overload;
    function ForModel(F: TFactoryBase; const Relation: string = ''): TFactoryMany; overload;
    function ForModel(Model: TObject; const Relation: string = ''): TFactoryMany; overload;
    function Recycle(Model: TObject): TFactoryMany; overload;
    function Recycle(Models: TManagedList): TFactoryMany; overload;
    function WithoutParents: TFactoryMany;
    function AfterMaking(Proc: TModelProc): TFactoryMany;
    function AfterCreating(Proc: TModelProc): TFactoryMany;
    { without saving }
    function Make: TList; overload;
    function Make(const Pairs: array of TDbValue): TList; overload;
    { saves }
    function Create: TList; overload;
    function Create(const Pairs: array of TDbValue): TList; overload;
    function CreateQuietly: TList;
    { JSON list with the attributes }
    function Raw: TJson;
  end;

  generic TFactory<T> = class(TFactoryBase)
  public type
    TList = specialize TCollection<T>;
    TMany = specialize TFactoryMany<T>;
    TModelProc = procedure(Model: T) of object;
    TModelParentProc = procedure(Model: T; Parent: TObject) of object;
    TModelIndexProc = procedure(Model: T; Index: Integer) of object;
  protected
    procedure DoDefinition(Model: TObject); override;
  public
    { default values, set directly on the properties }
    procedure Definition(Model: T); virtual; abstract;
    class function ModelClass: TClass; override;
    { from here on the result is a list. Call your own states first }
    function Count(N: Integer): TMany;
    { individual attributes: State(['name', 'Anna', 'active', False]) }
    function State(const Pairs: array of TDbValue): TFactory; overload;
    { method that adjusts the model }
    function State(Proc: TModelProc): TFactory; overload;
    { same, receiving the owner model when it runs inside a Has }
    function StateWithParent(Proc: TModelParentProc): TFactory;
    { one value at a time, in rotation }
    function Sequence(const Name: string; const Values: array of TDbValue): TFactory; overload;
    function Sequence(Proc: TModelIndexProc): TFactory; overload;
    { already deleted (deleted_at set) }
    function Trashed: TFactory;
    { children, created after the model }
    function Has(F: TFactoryBase; const Relation: string = ''): TFactory; overload;
    function Has(F: TFactoryManyBase; const Relation: string = ''): TFactory; overload;
    { many-to-many, with the pivot table columns }
    function HasAttached(F: TFactoryBase; const Pivot: array of TDbValue; const Relation: string = ''): TFactory; overload;
    function HasAttached(F: TFactoryManyBase; const Pivot: array of TDbValue; const Relation: string = ''): TFactory; overload;
    function HasAttached(const Models: array of TObject; const Pivot: array of TDbValue; const Relation: string = ''): TFactory; overload;
    { the owner, created only once for all of them }
    function ForModel(F: TFactoryBase; const Relation: string = ''): TFactory; overload;
    function ForModel(Model: TObject; const Relation: string = ''): TFactory; overload;
    { reuses these models whenever a factory in this chain needs a parent of that type }
    function Recycle(Model: TObject): TFactory; overload;
    function Recycle(Models: TManagedList): TFactory; overload;
    function WithoutParents: TFactory;
    function AfterMaking(Proc: TModelProc): TFactory;
    function AfterCreating(Proc: TModelProc): TFactory;
    { one, without saving }
    function Make: T; overload;
    function Make(const Pairs: array of TDbValue): T; overload;
    { one, saved }
    function Create: T; overload;
    function Create(const Pairs: array of TDbValue): T; overload;
    function CreateQuietly: T;
    function CreateMany(N: Integer): TList;
    function MakeMany(N: Integer): TList;
    { attributes, without saving }
    function Raw: TJson;
  end;

var
  ModelAdapter: TModelAdapter = nil;

{ keeps the adapter until the program ends }
procedure SetModelAdapter(A: TModelAdapter);
{ mutes (and restores) model events on this thread. Can be nested: each True needs a False }
procedure MuteModelEvents(Mute: Boolean);

implementation

threadvar
  Muted: Integer;

procedure SetModelAdapter(A: TModelAdapter);
begin
  FreeAndNil(ModelAdapter);
  ModelAdapter := A;
end;

procedure MuteModelEvents(Mute: Boolean);
begin
  if ModelAdapter = nil then Exit;
  if Mute then
  begin
    if Muted = 0 then ModelAdapter.MuteEvents(True);
    Inc(Muted);
  end
  else
  begin
    Dec(Muted);
    if Muted = 0 then ModelAdapter.MuteEvents(False);
  end;
end;

function CopyValues(const A: array of TDbValue): TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(A));
  for I := 0 to High(A) do Result[I] := A[I];
end;

function Adapter: TModelAdapter;
begin
  Result := ModelAdapter;
  if Result = nil then raise EFactory.Create('No ModelAdapter configured: the factory does not know how to save models');
end;

{ ---------- TRttiModelAdapter ---------- }

{ customer_id -> CustomerId (Pascal is case-insensitive) }
function PropOf(Model: TObject; const Name: string): PPropInfo;
begin
  Result := GetPropInfo(Model, StringReplace(Name, '_', '', [rfReplaceAll]));
end;

{ TSpecialCustomer -> special_customer }
function BaseName(C: TClass): string;
begin
  Result := C.ClassName;
  if (Length(Result) > 1) and (Result[1] = 'T') then Delete(Result, 1, 1);
  Result := SnakeCase(Result);
end;

procedure TRttiModelAdapter.SetAttribute(Model: TObject; const Name: string; const V: TDbValue);
var
  P: PPropInfo;
  Cur: Currency;
begin
  P := PropOf(Model, Name);
  if P = nil then raise EFactory.Create(Model.ClassName + ' does not have the attribute ' + Name);
  case P^.PropType^.Kind of
    tkInteger, tkInt64, tkQWord, tkBool, tkChar: SetOrdProp(Model, P, V.AsInt);
    tkEnumeration:
      if V.Kind = dkText then SetEnumProp(Model, P, V.S) else SetOrdProp(Model, P, V.AsInt);
    tkFloat:
      if GetTypeData(P^.PropType)^.FloatType = ftCurr then
      begin
        PInt64(@Cur)^ := 0;
        if not V.IsNull then
          if V.Kind = dkDecimal then PInt64(@Cur)^ := TextToMoney(PChar(V.S), Length(V.S)) else Cur := V.AsFloat;
        SetFloatProp(Model, P, Cur);
      end
      else SetFloatProp(Model, P, V.AsFloat);
    tkSString, tkLString, tkAString, tkWString, tkUString: SetStrProp(Model, P, V.AsText);
  else
    raise EFactory.Create(Model.ClassName + '.' + Name + ': type not supported by the factory');
  end;
end;

function TRttiModelAdapter.GetKey(Model: TObject): TDbValue;
var
  P: PPropInfo;
begin
  P := GetPropInfo(Model, 'Id');
  if P = nil then raise EFactory.Create(Model.ClassName + ' does not have an Id property');
  if P^.PropType^.Kind in [tkSString, tkLString, tkAString, tkUString] then Result := GetStrProp(Model, P)
  else Result := GetOrdProp(Model, P);
end;

function TRttiModelAdapter.Attributes(Model: TObject): TJson;
begin
  Result := ParseJson(ObjectToJson(Model));
end;

procedure TRttiModelAdapter.Associate(Child, Parent: TObject; const Relation: string);
var
  R: string;
begin
  R := Relation;
  if R = '' then R := BaseName(Parent.ClassType);
  SetAttribute(Child, R + '_id', GetKey(Parent));
end;

procedure TRttiModelAdapter.SetParent(Child, Parent: TObject; const Relation: string);
begin
  SetAttribute(Child, BaseName(Parent.ClassType) + '_id', GetKey(Parent));
end;

function TRttiModelAdapter.IsManyToMany(Parent: TObject; Child: TClass; const Relation: string): Boolean;
begin
  Result := False;
end;

{ ---------- TOrmAdapter ---------- }

function AsModel(O: TObject): TModelBase;
begin
  if not (O is TModelBase) then raise EFactory.Create('The factory expects an Clermont.Orm model');
  Result := TModelBase(O);
end;

function TOrmAdapter.NewModel(C: TClass): TObject;
begin
  if not C.InheritsFrom(TModelBase) then raise EFactory.Create(C.ClassName + ' is not an Clermont.Orm model');
  Result := TModelClass(C).Create;
end;

procedure TOrmAdapter.Save(Model: TObject);
begin
  if not AsModel(Model).Save then raise EFactory.Create(Model.ClassName + ': an event canceled the save');
end;

procedure TOrmAdapter.SetAttribute(Model: TObject; const Name: string; const V: TDbValue);
var
  M: TModelBase;
begin
  M := AsModel(Model);
  { Trashed uses deleted_at; the model may give the column another name }
  if (Name = 'deleted_at') and M.Info.UsesSoftDeletes then M.SetAttribute(M.Info.DeletedAtColumn, V)
  else if M.Info.PropOf(Name) < 0 then raise EFactory.Create(M.ClassName + ' does not have the attribute ' + Name)
  else M.SetAttribute(Name, V);
end;

function TOrmAdapter.GetKey(Model: TObject): TDbValue;
begin
  Result := AsModel(Model).KeyValue;
end;

function TOrmAdapter.Attributes(Model: TObject): TJson;
begin
  Result := AsModel(Model).RawAttributes;
end;

procedure TOrmAdapter.Associate(Child, Parent: TObject; const Relation: string);
var
  R: string;
begin
  R := AsModel(Child).OwnerRelation(Parent.ClassType, Relation);
  if R <> '' then AsModel(Child).Associate(R, AsModel(Parent))
  else if Relation <> '' then SetAttribute(Child, Relation + '_id', GetKey(Parent))
  else SetAttribute(Child, BaseName(Parent.ClassType) + '_id', GetKey(Parent));
end;

procedure TOrmAdapter.SetParent(Child, Parent: TObject; const Relation: string);
var
  R: string;
begin
  R := AsModel(Parent).ChildRelation(Child.ClassType, Relation);
  if R <> '' then AsModel(Parent).Adopt(R, AsModel(Child)) else Associate(Child, Parent, '');
end;

function TOrmAdapter.IsManyToMany(Parent: TObject; Child: TClass; const Relation: string): Boolean;
begin
  Result := AsModel(Parent).IsManyToMany(AsModel(Parent).ChildRelation(Child, Relation));
end;

procedure TOrmAdapter.Attach(Parent, Child: TObject; const Relation: string; const Pivot: array of TDbValue);
var
  R: string;
begin
  R := AsModel(Parent).ChildRelation(Child.ClassType, Relation);
  if not AsModel(Parent).IsManyToMany(R) then
    raise EFactory.Create(Parent.ClassName + ' does not have a many-to-many relation with ' + Child.ClassName);
  AsModel(Parent).RelationQuery(R).Attach(GetKey(Child), Pivot);
end;

procedure TOrmAdapter.MuteEvents(Mute: Boolean);
begin
  SuspendEvents(Mute);
end;

procedure TOrmAdapter.Unguard(On_: Boolean);
begin
  UnguardModels(On_);
end;

{ ---------- TFactoryBase ---------- }

constructor TFactoryBase.New;
begin
  Scope; { requires a scope: it is what frees everything }
  inherited Create;
  FCount := 1;
  Configure;
end;

procedure TFactoryBase.Configure;
begin
end;

function TFactoryBase.Faker: TFaker;
begin
  Result := Fake;
end;

procedure TFactoryBase.AddMethod(Kind: TStepKind; const M: TMethod);
begin
  SetLength(FSteps, Length(FSteps) + 1);
  FSteps[High(FSteps)].Kind := Kind;
  FSteps[High(FSteps)].Method := M;
end;

procedure TFactoryBase.AddPairs(const Pairs: array of TDbValue);
begin
  if Length(Pairs) = 0 then Exit;
  if Odd(Length(Pairs)) then raise EFactory.Create('Provide pairs: name, value, name, value');
  SetLength(FSteps, Length(FSteps) + 1);
  FSteps[High(FSteps)].Kind := skPairs;
  FSteps[High(FSteps)].Pairs := CopyValues(Pairs);
end;

procedure TFactoryBase.AddCycle(const Name: string; const Values: array of TDbValue);
var
  I: Integer;
begin
  if Length(Values) = 0 then raise EFactory.Create('Sequence without values');
  SetLength(FSteps, Length(FSteps) + 1);
  FSteps[High(FSteps)].Kind := skCycle;
  SetLength(FSteps[High(FSteps)].Pairs, Length(Values) + 1);
  FSteps[High(FSteps)].Pairs[0] := Name;
  for I := 0 to High(Values) do FSteps[High(FSteps)].Pairs[I + 1] := Values[I];
end;

procedure TFactoryBase.AddHas(F: TFactoryBase; const Relation: string);
begin
  SetLength(FHas, Length(FHas) + 1);
  FHas[High(FHas)].Kind := hkGuess;
  FHas[High(FHas)].Factory := F;
  FHas[High(FHas)].Relation := Relation;
end;

procedure TFactoryBase.AddHasMany(M: TFactoryManyBase; const Relation: string);
begin
  AddHas(M.FCore, Relation);
end;

procedure TFactoryBase.AddAttached(F: TFactoryBase; Many: TFactoryManyBase; const Models: array of TObject;
  const Pivot: array of TDbValue; const Relation: string);
var
  I: Integer;
begin
  if Odd(Length(Pivot)) then raise EFactory.Create('Pass pairs for the pivot table: name, value, name, value');
  if Many <> nil then F := Many.FCore;
  AddHas(F, Relation);
  FHas[High(FHas)].Kind := hkAttached;
  FHas[High(FHas)].Pivot := CopyValues(Pivot);
  SetLength(FHas[High(FHas)].Models, Length(Models));
  for I := 0 to High(Models) do FHas[High(FHas)].Models[I] := Models[I];
end;

procedure TFactoryBase.AddFor(F: TFactoryBase; Model: TObject; const Relation: string);
begin
  SetLength(FFor, Length(FFor) + 1);
  FFor[High(FFor)].Factory := F;
  FFor[High(FFor)].Model := Model;
  FFor[High(FFor)].Relation := Relation;
end;

procedure TFactoryBase.AddRecycle(const Models: array of TObject);
var
  I, N: Integer;
begin
  N := Length(FRecycle);
  SetLength(FRecycle, N + Length(Models));
  for I := 0 to High(Models) do FRecycle[N + I] := Models[I];
end;

procedure TFactoryBase.AddMaking(const M: TMethod);
begin
  SetLength(FMaking, Length(FMaking) + 1);
  FMaking[High(FMaking)] := M;
end;

procedure TFactoryBase.AddCreating(const M: TMethod);
begin
  SetLength(FCreating, Length(FCreating) + 1);
  FCreating[High(FCreating)] := M;
end;

procedure TFactoryBase.SetCount(N: Integer);
begin
  if N < 0 then raise EFactory.Create('Count does not accept a negative number');
  FCount := N;
end;

{ Factories called by this one reuse the same Recycle models. Only once: the same factory serves several owners }
procedure TFactoryBase.Inherit(F: TFactoryBase);
begin
  if F.FInherited then Exit;
  F.FInherited := True;
  F.AddRecycle(FRecycle);
end;

function TFactoryBase.RandomRecycled(C: TClass): TObject;
var
  I, N: Integer;
begin
  Result := nil;
  N := 0;
  for I := 0 to High(FRecycle) do
    if FRecycle[I].ClassType = C then Inc(N);
  if N = 0 then Exit;
  N := Fake.NumberBetween(1, N);
  for I := 0 to High(FRecycle) do
    if FRecycle[I].ClassType = C then
    begin
      Dec(N);
      if N = 0 then Exit(FRecycle[I]);
    end;
end;

function TFactoryBase.GivenValue(const Col: string; out V: TDbValue): Boolean;
var
  K, P: Integer;
  Pairs: TDbValues;
begin
  Result := False;
  { the last one wins, in the same order MakeModels applies them }
  for K := High(FSteps) downto 0 do
  begin
    Pairs := FSteps[K].Pairs;
    case FSteps[K].Kind of
      skPairs:
        for P := Length(Pairs) div 2 - 1 downto 0 do
          if SameText(SnakeCase(Pairs[P * 2].AsText), Col) then
          begin
            V := Pairs[P * 2 + 1];
            Exit(True);
          end;
      skCycle:
        if SameText(SnakeCase(Pairs[0].AsText), Col) then
        begin
          V := Pairs[1 + FIndex mod (Length(Pairs) - 1)];
          Exit(True);
        end;
    end;
  end;
end;

function TFactoryBase.ParentKey(F: TFactoryClass; const Relation: string): TDbValue;
var
  I: Integer;
  Usual, Wanted, Given: string;
  M: TObject;
  Child: TFactoryBase;
begin
  if FWithoutParents then Exit(DbNull);
  Usual := BaseName(F.ModelClass);
  Wanted := Relation;
  if Wanted = '' then Wanted := Usual;
  { Create(['customer_id', 5]): does not create an owner nobody will use }
  if GivenValue(SnakeCase(Wanted) + '_id', Result) then Exit;
  { whoever creates through Has already knows the owner }
  if (FParent <> nil) and (FParent.ClassType = F.ModelClass) and SameText(Wanted, Usual) then Exit(Adapter.GetKey(FParent));
  for I := 0 to High(FFor) do
  begin
    if (FFor[I].Model = nil) or (FFor[I].Model.ClassType <> F.ModelClass) then Continue;
    Given := FFor[I].Relation;
    if Given = '' then Given := Usual;
    if SameText(Given, Wanted) then Exit(Adapter.GetKey(FFor[I].Model));
  end;
  M := RandomRecycled(F.ModelClass);
  if M <> nil then Exit(Adapter.GetKey(M));
  Child := F.New;
  Inherit(Child);
  Result := Adapter.GetKey(Child.CreateModels(1)[0]);
end;

function TFactoryBase.ParentId(F: TFactoryClass; const Relation: string): Int64;
begin
  Result := ParentKey(F, Relation).AsInt;
end;

function TFactoryBase.MakeModels(N: Integer): TObjectArray;
var
  I, K, P: Integer;
  M: TObject;
  S: TStep;
begin
  Result := nil;
  SetLength(Result, N);
  if N = 0 then Exit;
  { there is a single owner, created before the first model }
  for K := 0 to High(FFor) do
    if FFor[K].Model = nil then
    begin
      FFor[K].Model := RandomRecycled(FFor[K].Factory.ModelClass);
      if FFor[K].Model <> nil then Continue;
      Inherit(FFor[K].Factory);
      FFor[K].Model := FFor[K].Factory.CreateModels(1)[0];
    end;
  for I := 0 to N - 1 do
  begin
    M := Adapter.NewModel(ModelClass);
    Result[I] := M;
    DoDefinition(M);
    for K := 0 to High(FFor) do Adapter.Associate(M, FFor[K].Model, FFor[K].Relation);
    for K := 0 to High(FSteps) do
    begin
      S := FSteps[K];
      case S.Kind of
        skProc: TObjectProc(S.Method)(M);
        skParentProc: TObjectParentProc(S.Method)(M, FParent);
        skIndexProc: TObjectIndexProc(S.Method)(M, FIndex);
        skPairs:
          begin
            P := 0;
            while P < Length(S.Pairs) do
            begin
              Adapter.SetAttribute(M, S.Pairs[P].AsText, S.Pairs[P + 1]);
              Inc(P, 2);
            end;
          end;
        skCycle: Adapter.SetAttribute(M, S.Pairs[0].AsText, S.Pairs[1 + FIndex mod (Length(S.Pairs) - 1)]);
      end;
    end;
    Inc(FIndex);
  end;
  for I := 0 to N - 1 do
    for K := 0 to High(FMaking) do TObjectProc(FMaking[K])(Result[I]);
end;

procedure TFactoryBase.StoreAll(const L: TObjectArray);
var
  I, K: Integer;
begin
  for I := 0 to High(L) do
  begin
    Adapter.Save(L[I]);
    CreateHas(L[I]);
  end;
  for I := 0 to High(L) do
    for K := 0 to High(FCreating) do TObjectProc(FCreating[K])(L[I]);
end;

procedure TFactoryBase.CreateHas(Model: TObject);
var
  I, K: Integer;
  F: TFactoryBase;
  L: TObjectArray;
begin
  for I := 0 to High(FHas) do
  begin
    F := FHas[I].Factory;
    if F = nil then
    begin
      for K := 0 to High(FHas[I].Models) do
        Adapter.Attach(Model, FHas[I].Models[K], FHas[I].Relation, FHas[I].Pivot);
      Continue;
    end;
    Inherit(F);
    F.FParent := Model;
    try
      if (FHas[I].Kind = hkAttached) or Adapter.IsManyToMany(Model, F.ModelClass, FHas[I].Relation) then
      begin
        L := F.CreateModels(F.FCount);
        for K := 0 to High(L) do Adapter.Attach(Model, L[K], FHas[I].Relation, FHas[I].Pivot);
      end
      else
      begin
        L := F.MakeModels(F.FCount);
        for K := 0 to High(L) do Adapter.SetParent(L[K], Model, FHas[I].Relation);
        F.StoreAll(L);
      end;
    finally
      F.FParent := nil;
    end;
  end;
end;

function TFactoryBase.CreateModels(N: Integer): TObjectArray;
begin
  Result := MakeModels(N);
  StoreAll(Result);
end;

function TFactoryBase.CreateQuiet(N: Integer): TObjectArray;
begin
  MuteModelEvents(True);
  try
    Result := CreateModels(N);
  finally
    MuteModelEvents(False);
  end;
end;

function TFactoryBase.RawModels(N: Integer): TJson;
var
  M: TObject;
begin
  Result := TJson.New(jkArray);
  for M in MakeModels(N) do Result.Add('', Adapter.Attributes(M));
end;

procedure TFactoryBase.SetWithoutParents;
begin
  FWithoutParents := True;
end;

procedure TFactoryBase.AddRecycleList(L: TManagedList);
var
  I: Integer;
begin
  for I := 0 to L.Count - 1 do AddRecycle([L[I]]);
end;

{ ---------- generic parts: just forward to TFactoryBase ---------- }

constructor TFactoryMany.Wrap(Core: TFactoryBase);
begin
  inherited Create;
  FCore := Core;
end;

function TFactoryMany.State(const Pairs: array of TDbValue): TFactoryMany;
begin
  FCore.AddPairs(Pairs);
  Result := Self;
end;

function TFactoryMany.State(Proc: TModelProc): TFactoryMany;
begin
  FCore.AddMethod(skProc, TMethod(Proc));
  Result := Self;
end;

function TFactoryMany.StateWithParent(Proc: TModelParentProc): TFactoryMany;
begin
  FCore.AddMethod(skParentProc, TMethod(Proc));
  Result := Self;
end;

function TFactoryMany.Sequence(const Name: string; const Values: array of TDbValue): TFactoryMany;
begin
  FCore.AddCycle(Name, Values);
  Result := Self;
end;

function TFactoryMany.Sequence(Proc: TModelIndexProc): TFactoryMany;
begin
  FCore.AddMethod(skIndexProc, TMethod(Proc));
  Result := Self;
end;

function TFactoryMany.Trashed: TFactoryMany;
begin
  FCore.AddPairs(['deleted_at', Now - 1]);
  Result := Self;
end;

function TFactoryMany.Has(F: TFactoryBase; const Relation: string): TFactoryMany;
begin
  FCore.AddHas(F, Relation);
  Result := Self;
end;

function TFactoryMany.Has(F: TFactoryManyBase; const Relation: string): TFactoryMany;
begin
  FCore.AddHasMany(F, Relation);
  Result := Self;
end;

function TFactoryMany.HasAttached(F: TFactoryBase; const Pivot: array of TDbValue; const Relation: string): TFactoryMany;
begin
  FCore.AddAttached(F, nil, [], Pivot, Relation);
  Result := Self;
end;

function TFactoryMany.HasAttached(F: TFactoryManyBase; const Pivot: array of TDbValue; const Relation: string): TFactoryMany;
begin
  FCore.AddAttached(nil, F, [], Pivot, Relation);
  Result := Self;
end;

function TFactoryMany.HasAttached(const Models: array of TObject; const Pivot: array of TDbValue; const Relation: string): TFactoryMany;
begin
  FCore.AddAttached(nil, nil, Models, Pivot, Relation);
  Result := Self;
end;

function TFactoryMany.ForModel(F: TFactoryBase; const Relation: string): TFactoryMany;
begin
  FCore.AddFor(F, nil, Relation);
  Result := Self;
end;

function TFactoryMany.ForModel(Model: TObject; const Relation: string): TFactoryMany;
begin
  FCore.AddFor(nil, Model, Relation);
  Result := Self;
end;

function TFactoryMany.Recycle(Model: TObject): TFactoryMany;
begin
  FCore.AddRecycle([Model]);
  Result := Self;
end;

function TFactoryMany.Recycle(Models: TManagedList): TFactoryMany;
begin
  FCore.AddRecycleList(Models);
  Result := Self;
end;

function TFactoryMany.WithoutParents: TFactoryMany;
begin
  FCore.SetWithoutParents;
  Result := Self;
end;

function TFactoryMany.AfterMaking(Proc: TModelProc): TFactoryMany;
begin
  FCore.AddMaking(TMethod(Proc));
  Result := Self;
end;

function TFactoryMany.AfterCreating(Proc: TModelProc): TFactoryMany;
begin
  FCore.AddCreating(TMethod(Proc));
  Result := Self;
end;

function TFactoryMany.Make: TList;
var
  A: TObjectArray;
  I: Integer;
begin
  Result := TList.Create;
  A := FCore.MakeModels(FCore.FCount);
  for I := 0 to High(A) do Result.Add(A[I]);
end;

function TFactoryMany.Make(const Pairs: array of TDbValue): TList;
var
  A: TObjectArray;
  I: Integer;
begin
  FCore.AddPairs(Pairs);
  Result := TList.Create;
  A := FCore.MakeModels(FCore.FCount);
  for I := 0 to High(A) do Result.Add(A[I]);
end;

function TFactoryMany.Create: TList;
var
  A: TObjectArray;
  I: Integer;
begin
  Result := TList.Create;
  A := FCore.CreateModels(FCore.FCount);
  for I := 0 to High(A) do Result.Add(A[I]);
end;

function TFactoryMany.Create(const Pairs: array of TDbValue): TList;
var
  A: TObjectArray;
  I: Integer;
begin
  FCore.AddPairs(Pairs);
  Result := TList.Create;
  A := FCore.CreateModels(FCore.FCount);
  for I := 0 to High(A) do Result.Add(A[I]);
end;

function TFactoryMany.CreateQuietly: TList;
var
  A: TObjectArray;
  I: Integer;
begin
  Result := TList.Create;
  A := FCore.CreateQuiet(FCore.FCount);
  for I := 0 to High(A) do Result.Add(A[I]);
end;

function TFactoryMany.Raw: TJson;
begin
  Result := FCore.RawModels(FCore.FCount);
end;

procedure TFactory.DoDefinition(Model: TObject);
begin
  Definition(T(Model));
end;

class function TFactory.ModelClass: TClass;
begin
  Result := TClass(Pointer(T));
end;

function TFactory.Count(N: Integer): TMany;
begin
  SetCount(N);
  Result := TMany.Wrap(Self);
end;

function TFactory.State(const Pairs: array of TDbValue): TFactory;
begin
  AddPairs(Pairs);
  Result := Self;
end;

function TFactory.State(Proc: TModelProc): TFactory;
begin
  AddMethod(skProc, TMethod(Proc));
  Result := Self;
end;

function TFactory.StateWithParent(Proc: TModelParentProc): TFactory;
begin
  AddMethod(skParentProc, TMethod(Proc));
  Result := Self;
end;

function TFactory.Sequence(const Name: string; const Values: array of TDbValue): TFactory;
begin
  AddCycle(Name, Values);
  Result := Self;
end;

function TFactory.Sequence(Proc: TModelIndexProc): TFactory;
begin
  AddMethod(skIndexProc, TMethod(Proc));
  Result := Self;
end;

function TFactory.Trashed: TFactory;
begin
  AddPairs(['deleted_at', Now - 1]);
  Result := Self;
end;

function TFactory.Has(F: TFactoryBase; const Relation: string): TFactory;
begin
  AddHas(F, Relation);
  Result := Self;
end;

function TFactory.Has(F: TFactoryManyBase; const Relation: string): TFactory;
begin
  AddHasMany(F, Relation);
  Result := Self;
end;

function TFactory.HasAttached(F: TFactoryBase; const Pivot: array of TDbValue; const Relation: string): TFactory;
begin
  AddAttached(F, nil, [], Pivot, Relation);
  Result := Self;
end;

function TFactory.HasAttached(F: TFactoryManyBase; const Pivot: array of TDbValue; const Relation: string): TFactory;
begin
  AddAttached(nil, F, [], Pivot, Relation);
  Result := Self;
end;

function TFactory.HasAttached(const Models: array of TObject; const Pivot: array of TDbValue; const Relation: string): TFactory;
begin
  AddAttached(nil, nil, Models, Pivot, Relation);
  Result := Self;
end;

function TFactory.ForModel(F: TFactoryBase; const Relation: string): TFactory;
begin
  AddFor(F, nil, Relation);
  Result := Self;
end;

function TFactory.ForModel(Model: TObject; const Relation: string): TFactory;
begin
  AddFor(nil, Model, Relation);
  Result := Self;
end;

function TFactory.Recycle(Model: TObject): TFactory;
begin
  AddRecycle([Model]);
  Result := Self;
end;

function TFactory.Recycle(Models: TManagedList): TFactory;
begin
  AddRecycleList(Models);
  Result := Self;
end;

function TFactory.WithoutParents: TFactory;
begin
  SetWithoutParents;
  Result := Self;
end;

function TFactory.AfterMaking(Proc: TModelProc): TFactory;
begin
  AddMaking(TMethod(Proc));
  Result := Self;
end;

function TFactory.AfterCreating(Proc: TModelProc): TFactory;
begin
  AddCreating(TMethod(Proc));
  Result := Self;
end;

function TFactory.Make: T;
begin
  Result := T(MakeModels(1)[0]);
end;

function TFactory.Make(const Pairs: array of TDbValue): T;
begin
  AddPairs(Pairs);
  Result := T(MakeModels(1)[0]);
end;

function TFactory.Create: T;
begin
  Result := T(CreateModels(1)[0]);
end;

function TFactory.Create(const Pairs: array of TDbValue): T;
begin
  AddPairs(Pairs);
  Result := T(CreateModels(1)[0]);
end;

function TFactory.CreateQuietly: T;
begin
  Result := T(CreateQuiet(1)[0]);
end;

function TFactory.CreateMany(N: Integer): TList;
var
  A: TObjectArray;
  I: Integer;
begin
  Result := TList.Create;
  A := CreateModels(N);
  for I := 0 to High(A) do Result.Add(A[I]);
end;

function TFactory.MakeMany(N: Integer): TList;
var
  A: TObjectArray;
  I: Integer;
begin
  Result := TList.Create;
  A := MakeModels(N);
  for I := 0 to High(A) do Result.Add(A[I]);
end;

function TFactory.Raw: TJson;
begin
  Result := RawModels(1).First;
end;

initialization
  SetModelAdapter(TOrmAdapter.Create);

finalization
  FreeAndNil(ModelAdapter);

end.
