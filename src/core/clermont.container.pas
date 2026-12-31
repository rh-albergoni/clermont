{ Service container: binds an interface or abstract class to an implementation and fills in the
  published class/interface properties. The plan of each class is built once (at boot). }
unit Clermont.Container;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, TypInfo, Clermont.Scope;

type
  EContainer = class(Exception);

  { Base of everything the container creates on its own: services, repositories, controllers, middleware.
    It can implement interfaces: reference counting does nothing, the scope is what frees it. }
  TInjectable = class(TManaged, IUnknown)
  protected
    function QueryInterface(constref IID: TGUID; out Obj): LongInt; {$ifdef windows}stdcall{$else}cdecl{$endif};
    function _AddRef: LongInt; {$ifdef windows}stdcall{$else}cdecl{$endif};
    function _Release: LongInt; {$ifdef windows}stdcall{$else}cdecl{$endif};
  public
    { dependencies are not here yet; use Injected }
    constructor Create; virtual;
    { called after the published properties have been filled in }
    procedure Injected; virtual;
    { True: a property of a class unknown to the container is object data (jobs, events), not an error }
    class function HoldsData: Boolean; virtual;
  end;
  TInjectableClass = class of TInjectable;
  TService = TInjectable;

  TFactory = function: TObject;
  TLifetime = (ltTransient, ltScoped, ltSingleton);

  PInjectPlan = ^TInjectPlan;

  { bindings at a given moment, so tests can undo what they replaced }
  TContainerState = record
    Bindings: array of record
      Abstract, Concrete: TClass;
      Factory: TFactory;
      Lifetime: TLifetime;
      Instance: TObject;
      Plan: PInjectPlan;
    end;
    Owned: Integer;
  end;

  TBinding = class
  private
    FAbstract, FConcrete: TClass;
    FGuid: TGUID;
    FIsInterface: Boolean;
    FFactory: TFactory;
    FLifetime: TLifetime;
    FInstance: TObject;
    FIndex: Integer;
    FPlan: PInjectPlan;
    function Title: string;
  end;

  TInjectItem = record
    Info: PPropInfo;
    IsInterface: Boolean;
    Offset: PtrInt; { >= 0: writes straight to the field }
    Binding: TBinding;
    Cls: TClass;
    Plan: PInjectPlan;
  end;
  TInjectPlan = record
    Cls: TClass;
    Items: array of TInjectItem;
    Next: PInjectPlan;
  end;

  TContainer = class
  private
    FBindings: array of TBinding;
    FPlans: PInjectPlan;
    FLock: TRTLCriticalSection;
    FOwned: TFPList;
    { created for a singleton that is not ready yet }
    FPending: TFPList;
    procedure OwnNew(Obj: TObject);
    procedure DropPending(Mark: Integer);
    function Add(Abstract, Concrete: TClass; Factory: TFactory; Life: TLifetime): TBinding;
    function Save(Old: TBinding; Abstract, Concrete: TClass; Factory: TFactory; Life: TLifetime): TBinding;
    function ConcretePlan(Binding: TBinding): PInjectPlan;
    function AddIntf(const Guid: TGUID; Concrete: TClass; Factory: TFactory; Life: TLifetime): TBinding;
    function FindClass(ClassRef: TClass): TBinding;
    function FindIntf(const Guid: TGUID): TBinding;
    function BuildPlan(ClassRef: TClass; const Path: string): PInjectPlan;
    procedure CheckCaptive(Plan: PInjectPlan; const Owner: string);
    function Build(ClassRef: TClass; Plan: PInjectPlan): TObject;
    function Resolve(Binding: TBinding): TObject;
    function ResolveScoped(Binding: TBinding): TObject;
    function ResolveSingleton(Binding: TBinding): TObject;
    procedure MakeInto(Info: PTypeInfo; out Dest);
  public
    constructor Create;
    destructor Destroy; override;

    { a new object each time it is requested }
    procedure Bind(Abstract, Concrete: TClass); overload;
    procedure Bind(const Intf: TGUID; Concrete: TClass); overload;
    procedure Bind(Abstract: TClass; Factory: TFactory); overload;
    procedure Bind(const Intf: TGUID; Factory: TFactory); overload;
    { one per request (or per job, command...) }
    procedure Scoped(Concrete: TClass); overload;
    procedure Scoped(Abstract, Concrete: TClass); overload;
    procedure Scoped(const Intf: TGUID; Concrete: TClass); overload;
    { a single one for the whole app, created on first use. Must be thread-safe }
    procedure Singleton(Concrete: TClass); overload;
    procedure Singleton(Abstract, Concrete: TClass); overload;
    procedure Singleton(const Intf: TGUID; Concrete: TClass); overload;
    procedure Singleton(Abstract: TClass; Factory: TFactory); overload;
    procedure Singleton(const Intf: TGUID; Factory: TFactory); overload;
    { ready-made object; it now belongs to the container, which frees it at the end }
    procedure Instance(Obj: TObject); overload;
    procedure Instance(Abstract: TClass; Obj: TObject); overload;
    procedure Instance(const Intf: TGUID; Obj: TObject); overload;

    { App.Make<TCustomerService>, App.Make<IPayment> }
    generic function Make<T>: T;
    function MakeClass(ClassRef: TClass): TObject;
    function Bound(ClassRef: TClass): Boolean; overload;
    function Bound(const Intf: TGUID): Boolean; overload;
    { fills in the published properties of an existing object }
    procedure Inject(Obj: TObject; Plan: PInjectPlan = nil);
    { plan of the class. Valid as long as the container exists }
    function PlanOf(ClassRef: TClass): PInjectPlan;
    { checks all bindings; an error here is better than an error during a request }
    procedure CheckAll;
    { the object will be freed together with the container, in reverse order }
    procedure Own(Obj: TObject);
    { frees the singletons now, in reverse order of creation }
    procedure Release;
    { ---- tests ---- Restore goes back to the bindings in Snapshot and frees the singletons created after it }
    function Snapshot: TContainerState;
    procedure Restore(const State: TContainerState);
  end;

{ app container }
function Container: TContainer;
{ Container becomes the app container, with everything already registered }
procedure UseContainer(Container: TContainer);
{ Starts a new "request" for the Scoped objects. Returns the previous bag, for EndLifetime }
function BeginLifetime: TManaged;
procedure EndLifetime(Previous: TManaged);

implementation

type
  { Scoped objects of the current request, by binding index }
  TScopedBag = class(TManaged)
  private
    FHome: TScope;
    FItems: array of TObject;
  end;

var
  Main: TContainer;

function Container: TContainer;
begin
  Result := Main;
end;

procedure UseContainer(Container: TContainer);
var
  Old: TContainer;
  I: Integer;
begin
  Old := Main;
  Container.FBindings := Old.FBindings;
  Old.FBindings := nil;
  Container.FPlans := Old.FPlans;
  Old.FPlans := nil;
  for I := 0 to Old.FOwned.Count - 1 do Container.FOwned.Add(Old.FOwned[I]);
  Old.FOwned.Clear;
  Main := Container;
  Old.Free;
end;

function BeginLifetime: TManaged;
var
  Bag: TScopedBag;
  CurrentScope: TScope;
begin
  CurrentScope := Scope;
  Result := CurrentScope.Bag;
  Bag := TScopedBag.Create;
  Bag.FHome := CurrentScope;
  CurrentScope.Bag := Bag;
end;

procedure EndLifetime(Previous: TManaged);
var
  Scope: TScope;
begin
  Scope := CurrentScope;
  if Scope <> nil then Scope.Bag := Previous;
end;

{ TInjectable }

constructor TInjectable.Create;
begin
end;

procedure TInjectable.Injected;
begin
end;

class function TInjectable.HoldsData: Boolean;
begin
  Result := False;
end;

function TInjectable.QueryInterface(constref IID: TGUID; out Obj): LongInt; {$ifdef windows}stdcall{$else}cdecl{$endif};
begin
  if GetInterface(IID, Obj) then Result := S_OK else Result := LongInt(E_NOINTERFACE);
end;

function TInjectable._AddRef: LongInt; {$ifdef windows}stdcall{$else}cdecl{$endif};
begin
  Result := -1;
end;

function TInjectable._Release: LongInt; {$ifdef windows}stdcall{$else}cdecl{$endif};
begin
  Result := -1;
end;

{ TBinding }

function TBinding.Title: string;
begin
  if FAbstract <> nil then Result := FAbstract.ClassName
  else if FConcrete <> nil then Result := 'interface of ' + FConcrete.ClassName
  else Result := GUIDToString(FGuid);
end;

{ TContainer }

constructor TContainer.Create;
begin
  InitCriticalSection(FLock);
  FOwned := TFPList.Create;
  FPending := TFPList.Create;
end;

destructor TContainer.Destroy;
var
  Binding: TBinding;
  InjectPlan: PInjectPlan;
begin
  Release;
  FOwned.Free;
  FPending.Free;
  for Binding in FBindings do Binding.Free;
  while FPlans <> nil do
  begin
    InjectPlan := FPlans;
    FPlans := InjectPlan^.Next;
    Dispose(InjectPlan);
  end;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TContainer.Release;
var
  Obj: TObject;
  I: Integer;
begin
  while FOwned.Count > 0 do
  begin
    Obj := TObject(FOwned.Last);
    FOwned.Delete(FOwned.Count - 1);
    for I := 0 to High(FBindings) do
      if FBindings[I].FInstance = Obj then FBindings[I].FInstance := nil;
    Obj.Free;
  end;
end;

function TContainer.Snapshot: TContainerState;
var
  I: Integer;
begin
  Result.Bindings := nil;
  SetLength(Result.Bindings, Length(FBindings));
  for I := 0 to High(FBindings) do
  begin
    Result.Bindings[I].Abstract := FBindings[I].FAbstract;
    Result.Bindings[I].Concrete := FBindings[I].FConcrete;
    Result.Bindings[I].Factory := FBindings[I].FFactory;
    Result.Bindings[I].Lifetime := FBindings[I].FLifetime;
    Result.Bindings[I].Instance := FBindings[I].FInstance;
    Result.Bindings[I].Plan := FBindings[I].FPlan;
  end;
  Result.Owned := FOwned.Count;
end;

function Unregistered: TObject;
begin
  Result := nil;
  raise EContainer.Create('Dependency registered only during a test that has already ended');
end;

procedure TContainer.Restore(const State: TContainerState);
var
  I: Integer;
  Binding: TBinding;
  Obj: TObject;
begin
  for I := 0 to High(FBindings) do
  begin
    Binding := FBindings[I];
    Binding.FInstance := nil;
    Binding.FPlan := nil;
    if I <= High(State.Bindings) then
    begin
      Binding.FAbstract := State.Bindings[I].Abstract;
      Binding.FConcrete := State.Bindings[I].Concrete;
      Binding.FFactory := State.Bindings[I].Factory;
      Binding.FLifetime := State.Bindings[I].Lifetime;
      Binding.FInstance := State.Bindings[I].Instance;
      Binding.FPlan := State.Bindings[I].Plan;
      Continue;
    end;
    { new binding: plans already built may point to it, so it stays, but as if it did not exist }
    Binding.FLifetime := ltTransient;
    Binding.FFactory := nil;
    Binding.FConcrete := nil;
    if (Binding.FAbstract <> nil) and Binding.FAbstract.InheritsFrom(TInjectable) then Binding.FConcrete := Binding.FAbstract
    else Binding.FFactory := @Unregistered;
  end;
  while FOwned.Count > State.Owned do
  begin
    Obj := TObject(FOwned.Last);
    FOwned.Delete(FOwned.Count - 1);
    Obj.Free;
  end;
end;

function TContainer.FindClass(ClassRef: TClass): TBinding;
var
  I: Integer;
begin
  for I := High(FBindings) downto 0 do
    if FBindings[I].FAbstract = ClassRef then Exit(FBindings[I]);
  Result := nil;
end;

function TContainer.FindIntf(const Guid: TGUID): TBinding;
var
  I: Integer;
begin
  for I := High(FBindings) downto 0 do
    if FBindings[I].FIsInterface and IsEqualGUID(FBindings[I].FGuid, Guid) then Exit(FBindings[I]);
  Result := nil;
end;

{ A repeated binding replaces the previous one in place: whatever already points to it (plans, routes) starts
  using the new one. This is what lets tests swap a dependency for a fake. }
function TContainer.Save(Old: TBinding; Abstract, Concrete: TClass; Factory: TFactory; Life: TLifetime): TBinding;
var
  InjectPlan: PInjectPlan;
  I: Integer;
begin
  if (Concrete <> nil) and not Concrete.InheritsFrom(TInjectable) then
    raise EContainer.CreateFmt('%s must inherit from TInjectable (or register a function that creates it)', [Concrete.ClassName]);
  if (Concrete <> nil) and (Abstract <> nil) and not Concrete.InheritsFrom(Abstract) then
    raise EContainer.CreateFmt('%s does not inherit from %s', [Concrete.ClassName, Abstract.ClassName]);
  EnterCriticalSection(FLock);
  try
    Result := Old;
    if Result = nil then
    begin
      Result := TBinding.Create;
      Result.FIndex := Length(FBindings);
      SetLength(FBindings, Length(FBindings) + 1);
      FBindings[High(FBindings)] := Result;
    end;
    Result.FAbstract := Abstract;
    Result.FConcrete := Concrete;
    Result.FFactory := Factory;
    Result.FLifetime := Life;
    Result.FInstance := nil;
    Result.FPlan := nil;
    if Abstract <> nil then
    begin
      InjectPlan := FPlans;
      while InjectPlan <> nil do
      begin
        for I := 0 to High(InjectPlan^.Items) do
          if InjectPlan^.Items[I].Cls = Abstract then InjectPlan^.Items[I].Binding := Result;
        InjectPlan := InjectPlan^.Next;
      end;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TContainer.Add(Abstract, Concrete: TClass; Factory: TFactory; Life: TLifetime): TBinding;
begin
  Result := Save(FindClass(Abstract), Abstract, Concrete, Factory, Life);
end;

function TContainer.AddIntf(const Guid: TGUID; Concrete: TClass; Factory: TFactory; Life: TLifetime): TBinding;
begin
  if (Concrete <> nil) and (Concrete.GetInterfaceEntry(Guid) = nil) then
    raise EContainer.CreateFmt('%s does not implement the registered interface', [Concrete.ClassName]);
  Result := Save(FindIntf(Guid), nil, Concrete, Factory, Life);
  Result.FGuid := Guid;
  Result.FIsInterface := True;
end;

function TContainer.ConcretePlan(Binding: TBinding): PInjectPlan;
begin
  Result := Binding.FPlan;
  if Result <> nil then Exit;
  Result := PlanOf(Binding.FConcrete);
  Binding.FPlan := Result;
end;

procedure TContainer.Bind(Abstract, Concrete: TClass);
begin
  Add(Abstract, Concrete, nil, ltTransient);
end;

procedure TContainer.Bind(const Intf: TGUID; Concrete: TClass);
begin
  AddIntf(Intf, Concrete, nil, ltTransient);
end;

procedure TContainer.Bind(Abstract: TClass; Factory: TFactory);
begin
  Add(Abstract, nil, Factory, ltTransient);
end;

procedure TContainer.Bind(const Intf: TGUID; Factory: TFactory);
begin
  AddIntf(Intf, nil, Factory, ltTransient);
end;

procedure TContainer.Scoped(Concrete: TClass);
begin
  Add(Concrete, Concrete, nil, ltScoped);
end;

procedure TContainer.Scoped(Abstract, Concrete: TClass);
begin
  Add(Abstract, Concrete, nil, ltScoped);
end;

procedure TContainer.Scoped(const Intf: TGUID; Concrete: TClass);
begin
  AddIntf(Intf, Concrete, nil, ltScoped);
end;

procedure TContainer.Singleton(Concrete: TClass);
begin
  Add(Concrete, Concrete, nil, ltSingleton);
end;

procedure TContainer.Singleton(Abstract, Concrete: TClass);
begin
  Add(Abstract, Concrete, nil, ltSingleton);
end;

procedure TContainer.Singleton(const Intf: TGUID; Concrete: TClass);
begin
  AddIntf(Intf, Concrete, nil, ltSingleton);
end;

procedure TContainer.Singleton(Abstract: TClass; Factory: TFactory);
begin
  Add(Abstract, nil, Factory, ltSingleton);
end;

procedure TContainer.Singleton(const Intf: TGUID; Factory: TFactory);
begin
  AddIntf(Intf, nil, Factory, ltSingleton);
end;

procedure TContainer.Instance(Obj: TObject);
begin
  Instance(Obj.ClassType, Obj);
end;

procedure TContainer.Instance(Abstract: TClass; Obj: TObject);
var
  Binding: TBinding;
begin
  if not (Obj is Abstract) then
    raise EContainer.CreateFmt('%s does not inherit from %s', [Obj.ClassName, Abstract.ClassName]);
  Own(Obj);
  Binding := Add(Abstract, nil, nil, ltTransient);
  Binding.FInstance := Obj;
  Binding.FLifetime := ltSingleton;
end;

procedure TContainer.Instance(const Intf: TGUID; Obj: TObject);
var
  Binding: TBinding;
begin
  if Obj.GetInterfaceEntry(Intf) = nil then
    raise EContainer.CreateFmt('%s does not implement the registered interface', [Obj.ClassName]);
  Own(Obj);
  Binding := AddIntf(Intf, nil, nil, ltTransient);
  Binding.FInstance := Obj;
  Binding.FLifetime := ltSingleton;
end;

procedure TContainer.Own(Obj: TObject);
begin
  if (Obj is TManaged) and TManaged(Obj).InScope then
    raise EContainer.Create(Obj.ClassName + ' belongs to a request and cannot live until the app ends');
  EnterCriticalSection(FLock);
  try
    if FOwned.IndexOf(Obj) < 0 then FOwned.Add(Obj);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

{ only reached from inside ResolveSingleton, with the lock held }
procedure TContainer.OwnNew(Obj: TObject);
begin
  Own(Obj);
  FPending.Add(Obj);
end;

procedure TContainer.DropPending(Mark: Integer);
var
  Obj: TObject;
begin
  while FPending.Count > Mark do
  begin
    Obj := TObject(FPending.Last);
    FPending.Delete(FPending.Count - 1);
    FOwned.Remove(Obj);
    Obj.Free;
  end;
end;

function TContainer.Bound(ClassRef: TClass): Boolean;
var
  Binding: TBinding;
begin
  Binding := FindClass(ClassRef);
  Result := (Binding <> nil) and (Binding.FFactory <> @Unregistered);
end;

function TContainer.Bound(const Intf: TGUID): Boolean;
var
  Binding: TBinding;
begin
  Binding := FindIntf(Intf);
  Result := (Binding <> nil) and (Binding.FFactory <> @Unregistered);
end;

{ ---------- plans ---------- }

{ lock-free read: a published plan never changes or leaves the list }
function TContainer.PlanOf(ClassRef: TClass): PInjectPlan;
begin
  Result := FPlans;
  while Result <> nil do
  begin
    if Result^.Cls = ClassRef then Exit;
    Result := Result^.Next;
  end;
  EnterCriticalSection(FLock);
  try
    Result := BuildPlan(ClassRef, '');
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TContainer.BuildPlan(ClassRef: TClass; const Path: string): PInjectPlan;
var
  Props: PPropList;
  I, Count, Index: Integer;
  Prop: PPropInfo;
  Here: string;
  Item: TInjectItem;
  Plan: PInjectPlan;
begin
  Result := FPlans;
  while Result <> nil do
  begin
    if Result^.Cls = ClassRef then Exit;
    Result := Result^.Next;
  end;
  if Path = '' then Here := ClassRef.ClassName else Here := Path + ' -> ' + ClassRef.ClassName;
  if Pos(' ' + ClassRef.ClassName + ' ', ' ' + StringReplace(Path, ' -> ', '  ', [rfReplaceAll]) + ' ') > 0 then
    raise EContainer.Create('Circular dependency: ' + Here);

  New(Plan);
  try
    Plan^.Cls := ClassRef;
    Plan^.Next := nil;
    Props := nil;
    Count := 0;
    if ClassRef.ClassInfo <> nil then Count := GetPropList(PTypeInfo(ClassRef.ClassInfo), Props);
    try
      Index := 0;
      for I := 0 to Count - 1 do
      begin
        Prop := Props^[I];
        if not (Prop^.PropType^.Kind in [tkClass, tkInterface]) or (Prop^.SetProc = nil) then Continue;
        Item := Default(TInjectItem);
        Item.Info := Prop;
        Item.Offset := -1;
        if ((Prop^.PropProcs shr 2) and 3) = ptField then Item.Offset := PtrInt(Prop^.SetProc);
        if Prop^.PropType^.Kind = tkInterface then
        begin
          Item.IsInterface := True;
          Item.Binding := FindIntf(GetTypeData(Prop^.PropType)^.GUID);
          if Item.Binding = nil then
            raise EContainer.CreateFmt('%s.%s: interface %s was not registered (App.Bind)', [Here, Prop^.Name, Prop^.PropType^.Name]);
        end
        else
        begin
          Item.Cls := GetTypeData(Prop^.PropType)^.ClassType;
          Item.Binding := FindClass(Item.Cls);
          if (Item.Binding = nil) and not Item.Cls.InheritsFrom(TInjectable) then
          begin
            if ClassRef.InheritsFrom(TInjectable) and TInjectableClass(ClassRef).HoldsData then Continue;
            raise EContainer.CreateFmt('%s.%s: %s was not registered (App.Bind) and does not inherit from TInjectable',
              [Here, Prop^.Name, Item.Cls.ClassName]);
          end;
        end;
        if Item.Binding <> nil then
        begin
          if Item.Binding.FConcrete <> nil then BuildPlan(Item.Binding.FConcrete, Here);
        end
        else
          Item.Plan := BuildPlan(Item.Cls, Here);
        SetLength(Plan^.Items, Index + 1);
        Plan^.Items[Index] := Item;
        Inc(Index);
      end;
    finally
      if Props <> nil then FreeMem(Props);
    end;
  except
    Dispose(Plan);
    raise;
  end;
  Plan^.Next := FPlans;
  WriteBarrier;
  FPlans := Plan;
  Result := Plan;
end;

{ a singleton would hold on forever to an object that dies with the request }
procedure TContainer.CheckCaptive(Plan: PInjectPlan; const Owner: string);
var
  I: Integer;
  Binding, Next: TBinding;
begin
  for I := 0 to High(Plan^.Items) do
  begin
    Binding := Plan^.Items[I].Binding;
    if Binding = nil then
    begin
      CheckCaptive(Plan^.Items[I].Plan, Owner);
      Continue;
    end;
    if Binding.FLifetime = ltScoped then
      raise EContainer.CreateFmt('The singleton %s depends on %s, which only lives for one request', [Owner, Binding.Title]);
    if (Binding.FLifetime <> ltTransient) or (Binding.FConcrete = nil) then Continue;
    { same detour as Resolve: the concrete class may have its own binding }
    Next := nil;
    if Binding.FConcrete <> Binding.FAbstract then Next := FindClass(Binding.FConcrete);
    if (Next <> nil) and (Next.FLifetime = ltSingleton) then Continue;
    if (Next <> nil) and (Next.FLifetime = ltScoped) then
      raise EContainer.CreateFmt('The singleton %s depends on %s, which only lives for one request', [Owner, Next.Title]);
    CheckCaptive(PlanOf(Binding.FConcrete), Owner);
  end;
end;

procedure TContainer.CheckAll;
var
  I: Integer;
  Binding: TBinding;
begin
  for I := 0 to High(FBindings) do
  begin
    Binding := FBindings[I];
    if Binding.FConcrete = nil then Continue;
    PlanOf(Binding.FConcrete);
    if Binding.FLifetime = ltSingleton then CheckCaptive(PlanOf(Binding.FConcrete), Binding.Title);
  end;
end;

{ ---------- creation ---------- }

procedure TContainer.Inject(Obj: TObject; Plan: PInjectPlan);
var
  I: Integer;
  Item: ^TInjectItem;
  Dep: TObject;
  Intf: IUnknown;
begin
  if Plan = nil then Plan := PlanOf(Obj.ClassType);
  for I := 0 to High(Plan^.Items) do
  begin
    Item := @Plan^.Items[I];
    if Item^.Binding <> nil then Dep := Resolve(Item^.Binding)
    else Dep := Build(Item^.Cls, Item^.Plan);
    if Item^.IsInterface then
    begin
      if not Dep.GetInterface(GetTypeData(Item^.Info^.PropType)^.GUID, Intf) then
        raise EContainer.CreateFmt('%s does not implement %s', [Dep.ClassName, Item^.Info^.PropType^.Name]);
      SetInterfaceProp(Obj, Item^.Info, Intf);
      Intf := nil;
    end
    else if Item^.Offset >= 0 then PPointer(Pointer(Obj) + Item^.Offset)^ := Dep
    else SetObjectProp(Obj, Item^.Info, Dep);
  end;
  if Obj is TInjectable then TInjectable(Obj).Injected;
end;

function TContainer.Build(ClassRef: TClass; Plan: PInjectPlan): TObject;
begin
  Result := TInjectableClass(ClassRef).Create;
  { no scope only happens inside a singleton: it lives as long as the singleton }
  if CurrentScope = nil then OwnNew(Result);
  Inject(Result, Plan);
end;

function TContainer.ResolveScoped(Binding: TBinding): TObject;
var
  Parent, Home, Old: TScope;
  Bag: TScopedBag;
  Previous: TScope;
begin
  Home := nil;
  Parent := Scope;
  while Parent <> nil do
  begin
    Home := Parent;
    if Parent.Bag <> nil then Break;
    Parent := Parent.Parent;
  end;
  if Home.Bag = nil then
  begin
    Old := SwitchScope(Home);
    try
      BeginLifetime;
    finally
      SwitchScope(Old);
    end;
  end;
  Bag := TScopedBag(Home.Bag);
  if Binding.FIndex >= Length(Bag.FItems) then SetLength(Bag.FItems, Length(FBindings));
  Result := Bag.FItems[Binding.FIndex];
  if Result <> nil then Exit;
  { created in the request scope, even when asked for from an inner scope }
  Previous := SwitchScope(Bag.FHome);
  try
    Result := Build(Binding.FConcrete, ConcretePlan(Binding));
  finally
    SwitchScope(Previous);
  end;
  Bag.FItems[Binding.FIndex] := Result;
end;

function TContainer.ResolveSingleton(Binding: TBinding): TObject;
var
  Previous: TScope;
  Mark: Integer;
begin
  EnterCriticalSection(FLock);
  try
    Result := Binding.FInstance;
    if Result <> nil then Exit;
    Mark := FPending.Count;
    Previous := SwitchScope(nil);
    try
      if Assigned(Binding.FFactory) then
      begin
        Result := Binding.FFactory();
        if Result = nil then raise EContainer.CreateFmt('The function that creates %s returned nil', [Binding.Title]);
        OwnNew(Result);
      end
      else
        Result := Build(Binding.FConcrete, ConcretePlan(Binding));
    except
      { without this, each retry (e.g. database down) would leave another object behind until the app ends }
      DropPending(Mark);
      SwitchScope(Previous);
      raise;
    end;
    SwitchScope(Previous);
    FPending.Count := Mark;
    WriteBarrier;
    Binding.FInstance := Result;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TContainer.Resolve(Binding: TBinding): TObject;
var
  Next: TBinding;
begin
  if Binding.FInstance <> nil then Exit(Binding.FInstance);
  { abstract -> concrete, and the concrete class has its own binding }
  if (Binding.FConcrete <> nil) and (Binding.FConcrete <> Binding.FAbstract) and (Binding.FLifetime = ltTransient) then
  begin
    Next := FindClass(Binding.FConcrete);
    if Next <> nil then Exit(Resolve(Next));
  end;
  case Binding.FLifetime of
    ltSingleton: Result := ResolveSingleton(Binding);
    ltScoped: Result := ResolveScoped(Binding);
  else
    if Assigned(Binding.FFactory) then
    begin
      Result := Binding.FFactory();
      if Result = nil then raise EContainer.CreateFmt('The function that creates %s returned nil', [Binding.Title]);
      if CurrentScope = nil then OwnNew(Result)
      else if not (Result is TManaged) then Scope.Own(Result);
    end
    else
      Result := Build(Binding.FConcrete, ConcretePlan(Binding));
  end;
end;

function TContainer.MakeClass(ClassRef: TClass): TObject;
var
  Binding: TBinding;
begin
  Binding := FindClass(ClassRef);
  if (Binding = nil) and not ClassRef.InheritsFrom(TInjectable) then
    raise EContainer.CreateFmt('%s is not registered (App.Bind) and does not descend from TInjectable', [ClassRef.ClassName]);
  { outside a scope the object would have no owner }
  if (Binding = nil) or (Binding.FInstance = nil) and (Binding.FLifetime <> ltSingleton) then Scope;
  if Binding <> nil then Result := Resolve(Binding) else Result := Build(ClassRef, PlanOf(ClassRef));
end;

procedure TContainer.MakeInto(Info: PTypeInfo; out Dest);
var
  Binding: TBinding;
  Obj: TObject;
begin
  case Info^.Kind of
    tkClass: PPointer(@Dest)^ := MakeClass(GetTypeData(Info)^.ClassType);
    tkInterface:
      begin
        Binding := FindIntf(GetTypeData(Info)^.GUID);
        if Binding = nil then raise EContainer.CreateFmt('Interface %s is not registered (App.Bind)', [Info^.Name]);
        if (Binding.FInstance = nil) and (Binding.FLifetime <> ltSingleton) then Scope;
        Obj := Resolve(Binding);
        if not Obj.GetInterface(GetTypeData(Info)^.GUID, Dest) then
          raise EContainer.CreateFmt('%s does not implement %s', [Obj.ClassName, Info^.Name]);
      end;
  else
    raise EContainer.Create('Make only accepts a class or an interface');
  end;
end;

generic function TContainer.Make<T>: T;
begin
  Result := Default(T);
  MakeInto(TypeInfo(T), Result);
end;

initialization
  Main := TContainer.Create;

finalization
  Main.Free;

end.
