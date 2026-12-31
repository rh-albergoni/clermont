{ Controllers and the ready-made resource controllers. Part of Clermont.Routing }

{ ---------- controllers ---------- }

function TController.Invoke(ARequest: TRequest): TObject;
begin
  raise ERouting.Create(ClassName + ' does not implement Invoke');
  Result := nil;
end;

class function TController.Middleware: TStringArray;
begin
  Result := nil;
end;

procedure TResourceController.AddAction(var List: TResourceActions; const Name: string; const Mine: TMethod;
  Base: CodePointer; const Args: array of TClass);
var
  I, Size: Integer;
begin
  Size := Length(List);
  SetLength(List, Size + 1);
  List[Size].Name := Name;
  List[Size].Code := Mine.Code;
  List[Size].Overridden := Mine.Code <> Base;
  SetLength(List[Size].Args, Length(Args));
  for I := 0 to High(Args) do List[Size].Args[I] := Args[I];
end;

class function TResourceController.ParentCount: Integer;
begin
  Result := 0;
end;

class function TResourceController.IsSingleton: Boolean;
begin
  Result := False;
end;

{ TApiController. The base methods are never called: if not overridden, there is no route }

function TApiController.Index(ARequest: TRequest): TObject;
begin
  Result := nil;
end;

function TApiController.Store(AStore: TStore): TObject;
begin
  Result := nil;
end;

function TApiController.Show(Model: TModel): TObject;
begin
  Result := nil;
end;

function TApiController.Update(AUpdate: TUpdate; Model: TModel): TObject;
begin
  Result := nil;
end;

function TApiController.Delete(Model: TModel): TObject;
begin
  Result := nil;
end;

procedure TApiController.Describe(var List: TResourceActions);
var
  Action: TAction;
  StoreAction: specialize TAction1<TStore>;
  ShowAction, DeleteAction: specialize TAction1<TModel>;
  UpdateAction: specialize TAction2<TUpdate, TModel>;
begin
  Action := @Self.Index;
  StoreAction := @Self.Store;
  ShowAction := @Self.Show;
  UpdateAction := @Self.Update;
  DeleteAction := @Self.Delete;
  AddAction(List, 'index', TMethod(Action), CodePointer(@TApiController.Index), [TRequest]);
  AddAction(List, 'store', TMethod(StoreAction), CodePointer(@TApiController.Store), [TClass(TStore)]);
  AddAction(List, 'show', TMethod(ShowAction), CodePointer(@TApiController.Show), [TClass(TModel)]);
  AddAction(List, 'update', TMethod(UpdateAction), CodePointer(@TApiController.Update), [TClass(TUpdate), TClass(TModel)]);
  AddAction(List, 'destroy', TMethod(DeleteAction), CodePointer(@TApiController.Delete), [TClass(TModel)]);
end;

{ TNestedApiController }

function TNestedApiController.Index(ARequest: TRequest; Parent: TParent): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Store(AStore: TStore; Parent: TParent): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Show(Parent: TParent; Model: TModel): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Update(AUpdate: TUpdate; Parent: TParent; Model: TModel): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Delete(Parent: TParent; Model: TModel): TObject;
begin
  Result := nil;
end;

class function TNestedApiController.ParentCount: Integer;
begin
  Result := 1;
end;

procedure TNestedApiController.Describe(var List: TResourceActions);
var
  Action: specialize TAction2<TRequest, TParent>;
  StoreAction: specialize TAction2<TStore, TParent>;
  ShowAction, DeleteAction: specialize TAction2<TParent, TModel>;
  UpdateAction: specialize TAction3<TUpdate, TParent, TModel>;
begin
  Action := @Self.Index;
  StoreAction := @Self.Store;
  ShowAction := @Self.Show;
  UpdateAction := @Self.Update;
  DeleteAction := @Self.Delete;
  AddAction(List, 'index', TMethod(Action), CodePointer(@TNestedApiController.Index), [TRequest, TClass(TParent)]);
  AddAction(List, 'store', TMethod(StoreAction), CodePointer(@TNestedApiController.Store), [TClass(TStore), TClass(TParent)]);
  AddAction(List, 'show', TMethod(ShowAction), CodePointer(@TNestedApiController.Show), [TClass(TParent), TClass(TModel)]);
  AddAction(List, 'update', TMethod(UpdateAction), CodePointer(@TNestedApiController.Update), [TClass(TUpdate), TClass(TParent), TClass(TModel)]);
  AddAction(List, 'destroy', TMethod(DeleteAction), CodePointer(@TNestedApiController.Delete), [TClass(TParent), TClass(TModel)]);
end;

{ TApiSingletonController }

function TApiSingletonController.Show(ARequest: TRequest): TObject;
begin
  Result := nil;
end;

function TApiSingletonController.Store(AStore: TStore): TObject;
begin
  Result := nil;
end;

function TApiSingletonController.Update(AUpdate: TUpdate): TObject;
begin
  Result := nil;
end;

function TApiSingletonController.Delete(ARequest: TRequest): TObject;
begin
  Result := nil;
end;

class function TApiSingletonController.IsSingleton: Boolean;
begin
  Result := True;
end;

procedure TApiSingletonController.Describe(var List: TResourceActions);
var
  Action, DeleteAction: TAction;
  StoreAction: specialize TAction1<TStore>;
  UpdateAction: specialize TAction1<TUpdate>;
begin
  Action := @Self.Show;
  StoreAction := @Self.Store;
  UpdateAction := @Self.Update;
  DeleteAction := @Self.Delete;
  AddAction(List, 'show', TMethod(Action), CodePointer(@TApiSingletonController.Show), [TRequest]);
  AddAction(List, 'store', TMethod(StoreAction), CodePointer(@TApiSingletonController.Store), [TClass(TStore)]);
  AddAction(List, 'update', TMethod(UpdateAction), CodePointer(@TApiSingletonController.Update), [TClass(TUpdate)]);
  AddAction(List, 'destroy', TMethod(DeleteAction), CodePointer(@TApiSingletonController.Delete), [TRequest]);
end;
