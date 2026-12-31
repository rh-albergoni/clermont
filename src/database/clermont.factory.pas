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
    function NewModel(ClassRef: TClass): TObject; virtual; abstract;
    procedure Save(Model: TObject); virtual; abstract;
    { column name, in snake_case, without mass assignment protection }
    procedure SetAttribute(Model: TObject; const Name: string; const Value: TDbValue); virtual; abstract;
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
    procedure SetAttribute(Model: TObject; const Name: string; const Value: TDbValue); override;
    function GetKey(Model: TObject): TDbValue; override;
    function Attributes(Model: TObject): TJson; override;
    procedure Associate(Child, Parent: TObject; const Relation: string); override;
    procedure SetParent(Child, Parent: TObject; const Relation: string); override;
    function IsManyToMany(Parent: TObject; Child: TClass; const Relation: string): Boolean; override;
  end;

  { Clermont.Orm models. Without a declared relation, the naming convention applies: Child.customer_id }
  TOrmAdapter = class(TModelAdapter)
  public
    function NewModel(ClassRef: TClass): TObject; override;
    procedure Save(Model: TObject); override;
    procedure SetAttribute(Model: TObject; const Name: string; const Value: TDbValue); override;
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
    procedure StoreAll(const Objects: TObjectArray);
    procedure CreateHas(Model: TObject);
    function RandomRecycled(ClassRef: TClass): TObject;
    { value that State, Create([...]) or Sequence will give this column }
    function GivenValue(const Col: string; out Value: TDbValue): Boolean;
    procedure Inherit(Factory: TFactoryBase);
  protected
    procedure DoDefinition(Model: TObject); virtual; abstract;
    procedure AddMethod(Kind: TStepKind; const Method: TMethod);
    procedure AddPairs(const Pairs: array of TDbValue);
    procedure AddCycle(const Name: string; const Values: array of TDbValue);
    procedure AddHas(Factory: TFactoryBase; const Relation: string);
    procedure AddHasMany(FactoryMany: TFactoryManyBase; const Relation: string);
    procedure AddAttached(Factory: TFactoryBase; Many: TFactoryManyBase; const Models: array of TObject;
      const Pivot: array of TDbValue; const Relation: string);
    procedure AddFor(Factory: TFactoryBase; Model: TObject; const Relation: string);
    procedure AddRecycle(const Models: array of TObject);
    procedure AddMaking(const Method: TMethod);
    procedure AddCreating(const Method: TMethod);
    procedure SetCount(Count: Integer);
    function MakeModels(Count: Integer): TObjectArray;
    function CreateModels(Count: Integer): TObjectArray;
    function CreateQuiet(Count: Integer): TObjectArray;
    function RawModels(Count: Integer): TJson;
    procedure SetWithoutParents;
    procedure AddRecycleList(List: TManagedList);
    { For use in Definition: key of the model this factory needs as a parent. Reuses the one from ForModel or
      Recycle; otherwise creates one. Returns 0 with WithoutParents:
        Model.CustomerId := ParentId(TCustomerFactory);
        Model.SellerId := ParentId(TCustomerFactory, 'seller');   relation with another name }
    function ParentId(Factory: TFactoryClass; const Relation: string = ''): Int64;
    function ParentKey(Factory: TFactoryClass; const Relation: string = ''): TDbValue;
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
    function Has(Factory: TFactoryBase; const Relation: string = ''): TFactoryMany; overload;
    function Has(FactoryMany: TFactoryManyBase; const Relation: string = ''): TFactoryMany; overload;
    function HasAttached(Factory: TFactoryBase; const Pivot: array of TDbValue; const Relation: string = ''): TFactoryMany; overload;
    function HasAttached(FactoryMany: TFactoryManyBase; const Pivot: array of TDbValue; const Relation: string = ''): TFactoryMany; overload;
    function HasAttached(const Models: array of TObject; const Pivot: array of TDbValue; const Relation: string = ''): TFactoryMany; overload;
    function ForModel(Factory: TFactoryBase; const Relation: string = ''): TFactoryMany; overload;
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
    function Count(Number: Integer): TMany;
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
    function Has(Factory: TFactoryBase; const Relation: string = ''): TFactory; overload;
    function Has(FactoryMany: TFactoryManyBase; const Relation: string = ''): TFactory; overload;
    { many-to-many, with the pivot table columns }
    function HasAttached(Factory: TFactoryBase; const Pivot: array of TDbValue; const Relation: string = ''): TFactory; overload;
    function HasAttached(FactoryMany: TFactoryManyBase; const Pivot: array of TDbValue; const Relation: string = ''): TFactory; overload;
    function HasAttached(const Models: array of TObject; const Pivot: array of TDbValue; const Relation: string = ''): TFactory; overload;
    { the owner, created only once for all of them }
    function ForModel(Factory: TFactoryBase; const Relation: string = ''): TFactory; overload;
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
    function CreateMany(Number: Integer): TList;
    function MakeMany(Number: Integer): TList;
    { attributes, without saving }
    function Raw: TJson;
  end;

var
  ModelAdapter: TModelAdapter = nil;

{ keeps the adapter until the program ends }
procedure SetModelAdapter(AModelAdapter: TModelAdapter);
{ mutes (and restores) model events on this thread. Can be nested: each True needs a False }
procedure MuteModelEvents(Mute: Boolean);

implementation

threadvar
  Muted: Integer;

procedure SetModelAdapter(AModelAdapter: TModelAdapter);
begin
  FreeAndNil(ModelAdapter);
  ModelAdapter := AModelAdapter;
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

function CopyValues(const Values: array of TDbValue): TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Values));
  for I := 0 to High(Values) do Result[I] := Values[I];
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
function BaseName(ClassRef: TClass): string;
begin
  Result := ClassRef.ClassName;
  if (Length(Result) > 1) and (Result[1] = 'T') then Delete(Result, 1, 1);
  Result := SnakeCase(Result);
end;

procedure TRttiModelAdapter.SetAttribute(Model: TObject; const Name: string; const Value: TDbValue);
var
  Prop: PPropInfo;
  Cur: Currency;
begin
  Prop := PropOf(Model, Name);
  if Prop = nil then raise EFactory.Create(Model.ClassName + ' does not have the attribute ' + Name);
  case Prop^.PropType^.Kind of
    tkInteger, tkInt64, tkQWord, tkBool, tkChar: SetOrdProp(Model, Prop, Value.AsInt);
    tkEnumeration:
      if Value.Kind = dkText then SetEnumProp(Model, Prop, Value.Text) else SetOrdProp(Model, Prop, Value.AsInt);
    tkFloat:
      if GetTypeData(Prop^.PropType)^.FloatType = ftCurr then
      begin
        PInt64(@Cur)^ := 0;
        if not Value.IsNull then
          if Value.Kind = dkDecimal then PInt64(@Cur)^ := TextToMoney(PChar(Value.Text), Length(Value.Text)) else Cur := Value.AsFloat;
        SetFloatProp(Model, Prop, Cur);
      end
      else SetFloatProp(Model, Prop, Value.AsFloat);
    tkSString, tkLString, tkAString, tkWString, tkUString: SetStrProp(Model, Prop, Value.AsText);
  else
    raise EFactory.Create(Model.ClassName + '.' + Name + ': type not supported by the factory');
  end;
end;

function TRttiModelAdapter.GetKey(Model: TObject): TDbValue;
var
  Prop: PPropInfo;
begin
  Prop := GetPropInfo(Model, 'Id');
  if Prop = nil then raise EFactory.Create(Model.ClassName + ' does not have an Id property');
  if Prop^.PropType^.Kind in [tkSString, tkLString, tkAString, tkUString] then Result := GetStrProp(Model, Prop)
  else Result := GetOrdProp(Model, Prop);
end;

function TRttiModelAdapter.Attributes(Model: TObject): TJson;
begin
  Result := ParseJson(ObjectToJson(Model));
end;

procedure TRttiModelAdapter.Associate(Child, Parent: TObject; const Relation: string);
var
  Raw: string;
begin
  Raw := Relation;
  if Raw = '' then Raw := BaseName(Parent.ClassType);
  SetAttribute(Child, Raw + '_id', GetKey(Parent));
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

function AsModel(Instance: TObject): TModelBase;
begin
  if not (Instance is TModelBase) then raise EFactory.Create('The factory expects an Clermont.Orm model');
  Result := TModelBase(Instance);
end;

function TOrmAdapter.NewModel(ClassRef: TClass): TObject;
begin
  if not ClassRef.InheritsFrom(TModelBase) then raise EFactory.Create(ClassRef.ClassName + ' is not an Clermont.Orm model');
  Result := TModelClass(ClassRef).Create;
end;

procedure TOrmAdapter.Save(Model: TObject);
begin
  if not AsModel(Model).Save then raise EFactory.Create(Model.ClassName + ': an event canceled the save');
end;

procedure TOrmAdapter.SetAttribute(Model: TObject; const Name: string; const Value: TDbValue);
var
  Instance: TModelBase;
begin
  Instance := AsModel(Model);
  { Trashed uses deleted_at; the model may give the column another name }
  if (Name = 'deleted_at') and Instance.Info.UsesSoftDeletes then Instance.SetAttribute(Instance.Info.DeletedAtColumn, Value)
  else if Instance.Info.PropOf(Name) < 0 then raise EFactory.Create(Instance.ClassName + ' does not have the attribute ' + Name)
  else Instance.SetAttribute(Name, Value);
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
  OwnerRelation: string;
begin
  OwnerRelation := AsModel(Child).OwnerRelation(Parent.ClassType, Relation);
  if OwnerRelation <> '' then AsModel(Child).Associate(OwnerRelation, AsModel(Parent))
  else if Relation <> '' then SetAttribute(Child, Relation + '_id', GetKey(Parent))
  else SetAttribute(Child, BaseName(Parent.ClassType) + '_id', GetKey(Parent));
end;

procedure TOrmAdapter.SetParent(Child, Parent: TObject; const Relation: string);
var
  ChildRelation: string;
begin
  ChildRelation := AsModel(Parent).ChildRelation(Child.ClassType, Relation);
  if ChildRelation <> '' then AsModel(Parent).Adopt(ChildRelation, AsModel(Child)) else Associate(Child, Parent, '');
end;

function TOrmAdapter.IsManyToMany(Parent: TObject; Child: TClass; const Relation: string): Boolean;
begin
  Result := AsModel(Parent).IsManyToMany(AsModel(Parent).ChildRelation(Child, Relation));
end;

procedure TOrmAdapter.Attach(Parent, Child: TObject; const Relation: string; const Pivot: array of TDbValue);
var
  ChildRelation: string;
begin
  ChildRelation := AsModel(Parent).ChildRelation(Child.ClassType, Relation);
  if not AsModel(Parent).IsManyToMany(ChildRelation) then
    raise EFactory.Create(Parent.ClassName + ' does not have a many-to-many relation with ' + Child.ClassName);
  AsModel(Parent).RelationQuery(ChildRelation).Attach(GetKey(Child), Pivot);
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

procedure TFactoryBase.AddMethod(Kind: TStepKind; const Method: TMethod);
begin
  SetLength(FSteps, Length(FSteps) + 1);
  FSteps[High(FSteps)].Kind := Kind;
  FSteps[High(FSteps)].Method := Method;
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

procedure TFactoryBase.AddHas(Factory: TFactoryBase; const Relation: string);
begin
  SetLength(FHas, Length(FHas) + 1);
  FHas[High(FHas)].Kind := hkGuess;
  FHas[High(FHas)].Factory := Factory;
  FHas[High(FHas)].Relation := Relation;
end;

procedure TFactoryBase.AddHasMany(FactoryMany: TFactoryManyBase; const Relation: string);
begin
  AddHas(FactoryMany.FCore, Relation);
end;

procedure TFactoryBase.AddAttached(Factory: TFactoryBase; Many: TFactoryManyBase; const Models: array of TObject;
  const Pivot: array of TDbValue; const Relation: string);
var
  I: Integer;
begin
  if Odd(Length(Pivot)) then raise EFactory.Create('Pass pairs for the pivot table: name, value, name, value');
  if Many <> nil then Factory := Many.FCore;
  AddHas(Factory, Relation);
  FHas[High(FHas)].Kind := hkAttached;
  FHas[High(FHas)].Pivot := CopyValues(Pivot);
  SetLength(FHas[High(FHas)].Models, Length(Models));
  for I := 0 to High(Models) do FHas[High(FHas)].Models[I] := Models[I];
end;

procedure TFactoryBase.AddFor(Factory: TFactoryBase; Model: TObject; const Relation: string);
begin
  SetLength(FFor, Length(FFor) + 1);
  FFor[High(FFor)].Factory := Factory;
  FFor[High(FFor)].Model := Model;
  FFor[High(FFor)].Relation := Relation;
end;

procedure TFactoryBase.AddRecycle(const Models: array of TObject);
var
  I, Size: Integer;
begin
  Size := Length(FRecycle);
  SetLength(FRecycle, Size + Length(Models));
  for I := 0 to High(Models) do FRecycle[Size + I] := Models[I];
end;

procedure TFactoryBase.AddMaking(const Method: TMethod);
begin
  SetLength(FMaking, Length(FMaking) + 1);
  FMaking[High(FMaking)] := Method;
end;

procedure TFactoryBase.AddCreating(const Method: TMethod);
begin
  SetLength(FCreating, Length(FCreating) + 1);
  FCreating[High(FCreating)] := Method;
end;

procedure TFactoryBase.SetCount(Count: Integer);
begin
  if Count < 0 then raise EFactory.Create('Count does not accept a negative number');
  FCount := Count;
end;

{ Factories called by this one reuse the same Recycle models. Only once: the same factory serves several owners }
procedure TFactoryBase.Inherit(Factory: TFactoryBase);
begin
  if Factory.FInherited then Exit;
  Factory.FInherited := True;
  Factory.AddRecycle(FRecycle);
end;

function TFactoryBase.RandomRecycled(ClassRef: TClass): TObject;
var
  I, Count: Integer;
begin
  Result := nil;
  Count := 0;
  for I := 0 to High(FRecycle) do
    if FRecycle[I].ClassType = ClassRef then Inc(Count);
  if Count = 0 then Exit;
  Count := Fake.NumberBetween(1, Count);
  for I := 0 to High(FRecycle) do
    if FRecycle[I].ClassType = ClassRef then
    begin
      Dec(Count);
      if Count = 0 then Exit(FRecycle[I]);
    end;
end;

function TFactoryBase.GivenValue(const Col: string; out Value: TDbValue): Boolean;
var
  K, Position: Integer;
  Pairs: TDbValues;
begin
  Result := False;
  { the last one wins, in the same order MakeModels applies them }
  for K := High(FSteps) downto 0 do
  begin
    Pairs := FSteps[K].Pairs;
    case FSteps[K].Kind of
      skPairs:
        for Position := Length(Pairs) div 2 - 1 downto 0 do
          if SameText(SnakeCase(Pairs[Position * 2].AsText), Col) then
          begin
            Value := Pairs[Position * 2 + 1];
            Exit(True);
          end;
      skCycle:
        if SameText(SnakeCase(Pairs[0].AsText), Col) then
        begin
          Value := Pairs[1 + FIndex mod (Length(Pairs) - 1)];
          Exit(True);
        end;
    end;
  end;
end;

function TFactoryBase.ParentKey(Factory: TFactoryClass; const Relation: string): TDbValue;
var
  I: Integer;
  Usual, Wanted, Given: string;
  Instance: TObject;
  Child: TFactoryBase;
begin
  if FWithoutParents then Exit(DbNull);
  Usual := BaseName(Factory.ModelClass);
  Wanted := Relation;
  if Wanted = '' then Wanted := Usual;
  { Create(['customer_id', 5]): does not create an owner nobody will use }
  if GivenValue(SnakeCase(Wanted) + '_id', Result) then Exit;
  { whoever creates through Has already knows the owner }
  if (FParent <> nil) and (FParent.ClassType = Factory.ModelClass) and SameText(Wanted, Usual) then Exit(Adapter.GetKey(FParent));
  for I := 0 to High(FFor) do
  begin
    if (FFor[I].Model = nil) or (FFor[I].Model.ClassType <> Factory.ModelClass) then Continue;
    Given := FFor[I].Relation;
    if Given = '' then Given := Usual;
    if SameText(Given, Wanted) then Exit(Adapter.GetKey(FFor[I].Model));
  end;
  Instance := RandomRecycled(Factory.ModelClass);
  if Instance <> nil then Exit(Adapter.GetKey(Instance));
  Child := Factory.New;
  Inherit(Child);
  Result := Adapter.GetKey(Child.CreateModels(1)[0]);
end;

function TFactoryBase.ParentId(Factory: TFactoryClass; const Relation: string): Int64;
begin
  Result := ParentKey(Factory, Relation).AsInt;
end;

function TFactoryBase.MakeModels(Count: Integer): TObjectArray;
var
  I, K, Position: Integer;
  Model: TObject;
  Step: TStep;
begin
  Result := nil;
  SetLength(Result, Count);
  if Count = 0 then Exit;
  { there is a single owner, created before the first model }
  for K := 0 to High(FFor) do
    if FFor[K].Model = nil then
    begin
      FFor[K].Model := RandomRecycled(FFor[K].Factory.ModelClass);
      if FFor[K].Model <> nil then Continue;
      Inherit(FFor[K].Factory);
      FFor[K].Model := FFor[K].Factory.CreateModels(1)[0];
    end;
  for I := 0 to Count - 1 do
  begin
    Model := Adapter.NewModel(ModelClass);
    Result[I] := Model;
    DoDefinition(Model);
    for K := 0 to High(FFor) do Adapter.Associate(Model, FFor[K].Model, FFor[K].Relation);
    for K := 0 to High(FSteps) do
    begin
      Step := FSteps[K];
      case Step.Kind of
        skProc: TObjectProc(Step.Method)(Model);
        skParentProc: TObjectParentProc(Step.Method)(Model, FParent);
        skIndexProc: TObjectIndexProc(Step.Method)(Model, FIndex);
        skPairs:
          begin
            Position := 0;
            while Position < Length(Step.Pairs) do
            begin
              Adapter.SetAttribute(Model, Step.Pairs[Position].AsText, Step.Pairs[Position + 1]);
              Inc(Position, 2);
            end;
          end;
        skCycle: Adapter.SetAttribute(Model, Step.Pairs[0].AsText, Step.Pairs[1 + FIndex mod (Length(Step.Pairs) - 1)]);
      end;
    end;
    Inc(FIndex);
  end;
  for I := 0 to Count - 1 do
    for K := 0 to High(FMaking) do TObjectProc(FMaking[K])(Result[I]);
end;

procedure TFactoryBase.StoreAll(const Objects: TObjectArray);
var
  I, K: Integer;
begin
  for I := 0 to High(Objects) do
  begin
    Adapter.Save(Objects[I]);
    CreateHas(Objects[I]);
  end;
  for I := 0 to High(Objects) do
    for K := 0 to High(FCreating) do TObjectProc(FCreating[K])(Objects[I]);
end;

procedure TFactoryBase.CreateHas(Model: TObject);
var
  I, K: Integer;
  Factory: TFactoryBase;
  Objects: TObjectArray;
begin
  for I := 0 to High(FHas) do
  begin
    Factory := FHas[I].Factory;
    if Factory = nil then
    begin
      for K := 0 to High(FHas[I].Models) do
        Adapter.Attach(Model, FHas[I].Models[K], FHas[I].Relation, FHas[I].Pivot);
      Continue;
    end;
    Inherit(Factory);
    Factory.FParent := Model;
    try
      if (FHas[I].Kind = hkAttached) or Adapter.IsManyToMany(Model, Factory.ModelClass, FHas[I].Relation) then
      begin
        Objects := Factory.CreateModels(Factory.FCount);
        for K := 0 to High(Objects) do Adapter.Attach(Model, Objects[K], FHas[I].Relation, FHas[I].Pivot);
      end
      else
      begin
        Objects := Factory.MakeModels(Factory.FCount);
        for K := 0 to High(Objects) do Adapter.SetParent(Objects[K], Model, FHas[I].Relation);
        Factory.StoreAll(Objects);
      end;
    finally
      Factory.FParent := nil;
    end;
  end;
end;

function TFactoryBase.CreateModels(Count: Integer): TObjectArray;
begin
  Result := MakeModels(Count);
  StoreAll(Result);
end;

function TFactoryBase.CreateQuiet(Count: Integer): TObjectArray;
begin
  MuteModelEvents(True);
  try
    Result := CreateModels(Count);
  finally
    MuteModelEvents(False);
  end;
end;

function TFactoryBase.RawModels(Count: Integer): TJson;
var
  Instance: TObject;
begin
  Result := TJson.New(jkArray);
  for Instance in MakeModels(Count) do Result.Add('', Adapter.Attributes(Instance));
end;

procedure TFactoryBase.SetWithoutParents;
begin
  FWithoutParents := True;
end;

procedure TFactoryBase.AddRecycleList(List: TManagedList);
var
  I: Integer;
begin
  for I := 0 to List.Count - 1 do AddRecycle([List[I]]);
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

function TFactoryMany.Has(Factory: TFactoryBase; const Relation: string): TFactoryMany;
begin
  FCore.AddHas(Factory, Relation);
  Result := Self;
end;

function TFactoryMany.Has(FactoryMany: TFactoryManyBase; const Relation: string): TFactoryMany;
begin
  FCore.AddHasMany(FactoryMany, Relation);
  Result := Self;
end;

function TFactoryMany.HasAttached(Factory: TFactoryBase; const Pivot: array of TDbValue; const Relation: string): TFactoryMany;
begin
  FCore.AddAttached(Factory, nil, [], Pivot, Relation);
  Result := Self;
end;

function TFactoryMany.HasAttached(FactoryMany: TFactoryManyBase; const Pivot: array of TDbValue; const Relation: string): TFactoryMany;
begin
  FCore.AddAttached(nil, FactoryMany, [], Pivot, Relation);
  Result := Self;
end;

function TFactoryMany.HasAttached(const Models: array of TObject; const Pivot: array of TDbValue; const Relation: string): TFactoryMany;
begin
  FCore.AddAttached(nil, nil, Models, Pivot, Relation);
  Result := Self;
end;

function TFactoryMany.ForModel(Factory: TFactoryBase; const Relation: string): TFactoryMany;
begin
  FCore.AddFor(Factory, nil, Relation);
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
  Objects: TObjectArray;
  I: Integer;
begin
  Result := TList.Create;
  Objects := FCore.MakeModels(FCore.FCount);
  for I := 0 to High(Objects) do Result.Add(Objects[I]);
end;

function TFactoryMany.Make(const Pairs: array of TDbValue): TList;
var
  Objects: TObjectArray;
  I: Integer;
begin
  FCore.AddPairs(Pairs);
  Result := TList.Create;
  Objects := FCore.MakeModels(FCore.FCount);
  for I := 0 to High(Objects) do Result.Add(Objects[I]);
end;

function TFactoryMany.Create: TList;
var
  Objects: TObjectArray;
  I: Integer;
begin
  Result := TList.Create;
  Objects := FCore.CreateModels(FCore.FCount);
  for I := 0 to High(Objects) do Result.Add(Objects[I]);
end;

function TFactoryMany.Create(const Pairs: array of TDbValue): TList;
var
  Objects: TObjectArray;
  I: Integer;
begin
  FCore.AddPairs(Pairs);
  Result := TList.Create;
  Objects := FCore.CreateModels(FCore.FCount);
  for I := 0 to High(Objects) do Result.Add(Objects[I]);
end;

function TFactoryMany.CreateQuietly: TList;
var
  Objects: TObjectArray;
  I: Integer;
begin
  Result := TList.Create;
  Objects := FCore.CreateQuiet(FCore.FCount);
  for I := 0 to High(Objects) do Result.Add(Objects[I]);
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

function TFactory.Count(Number: Integer): TMany;
begin
  SetCount(Number);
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

function TFactory.Has(Factory: TFactoryBase; const Relation: string): TFactory;
begin
  AddHas(Factory, Relation);
  Result := Self;
end;

function TFactory.Has(FactoryMany: TFactoryManyBase; const Relation: string): TFactory;
begin
  AddHasMany(FactoryMany, Relation);
  Result := Self;
end;

function TFactory.HasAttached(Factory: TFactoryBase; const Pivot: array of TDbValue; const Relation: string): TFactory;
begin
  AddAttached(Factory, nil, [], Pivot, Relation);
  Result := Self;
end;

function TFactory.HasAttached(FactoryMany: TFactoryManyBase; const Pivot: array of TDbValue; const Relation: string): TFactory;
begin
  AddAttached(nil, FactoryMany, [], Pivot, Relation);
  Result := Self;
end;

function TFactory.HasAttached(const Models: array of TObject; const Pivot: array of TDbValue; const Relation: string): TFactory;
begin
  AddAttached(nil, nil, Models, Pivot, Relation);
  Result := Self;
end;

function TFactory.ForModel(Factory: TFactoryBase; const Relation: string): TFactory;
begin
  AddFor(Factory, nil, Relation);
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

function TFactory.CreateMany(Number: Integer): TList;
var
  Objects: TObjectArray;
  I: Integer;
begin
  Result := TList.Create;
  Objects := CreateModels(Number);
  for I := 0 to High(Objects) do Result.Add(Objects[I]);
end;

function TFactory.MakeMany(Number: Integer): TList;
var
  Objects: TObjectArray;
  I: Integer;
begin
  Result := TList.Create;
  Objects := MakeModels(Number);
  for I := 0 to High(Objects) do Result.Add(Objects[I]);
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
