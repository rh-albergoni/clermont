{ Controllers and the ready-made resource controllers. Part of Clermont.Routing }

{ ---------- controllers ---------- }

function TController.Invoke(R: TRequest): TObject;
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
  I, N: Integer;
begin
  N := Length(List);
  SetLength(List, N + 1);
  List[N].Name := Name;
  List[N].Code := Mine.Code;
  List[N].Overridden := Mine.Code <> Base;
  SetLength(List[N].Args, Length(Args));
  for I := 0 to High(Args) do List[N].Args[I] := Args[I];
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

function TApiController.Index(R: TRequest): TObject;
begin
  Result := nil;
end;

function TApiController.Store(R: TStore): TObject;
begin
  Result := nil;
end;

function TApiController.Show(M: TModel): TObject;
begin
  Result := nil;
end;

function TApiController.Update(R: TUpdate; M: TModel): TObject;
begin
  Result := nil;
end;

function TApiController.Delete(M: TModel): TObject;
begin
  Result := nil;
end;

procedure TApiController.Describe(var List: TResourceActions);
var
  I: TAction;
  S: specialize TAction1<TStore>;
  M, D: specialize TAction1<TModel>;
  U: specialize TAction2<TUpdate, TModel>;
begin
  I := @Self.Index;
  S := @Self.Store;
  M := @Self.Show;
  U := @Self.Update;
  D := @Self.Delete;
  AddAction(List, 'index', TMethod(I), CodePointer(@TApiController.Index), [TRequest]);
  AddAction(List, 'store', TMethod(S), CodePointer(@TApiController.Store), [TClass(TStore)]);
  AddAction(List, 'show', TMethod(M), CodePointer(@TApiController.Show), [TClass(TModel)]);
  AddAction(List, 'update', TMethod(U), CodePointer(@TApiController.Update), [TClass(TUpdate), TClass(TModel)]);
  AddAction(List, 'destroy', TMethod(D), CodePointer(@TApiController.Delete), [TClass(TModel)]);
end;

{ TNestedApiController }

function TNestedApiController.Index(R: TRequest; P: TParent): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Store(R: TStore; P: TParent): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Show(P: TParent; M: TModel): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Update(R: TUpdate; P: TParent; M: TModel): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Delete(P: TParent; M: TModel): TObject;
begin
  Result := nil;
end;

class function TNestedApiController.ParentCount: Integer;
begin
  Result := 1;
end;

procedure TNestedApiController.Describe(var List: TResourceActions);
var
  I: specialize TAction2<TRequest, TParent>;
  S: specialize TAction2<TStore, TParent>;
  M, D: specialize TAction2<TParent, TModel>;
  U: specialize TAction3<TUpdate, TParent, TModel>;
begin
  I := @Self.Index;
  S := @Self.Store;
  M := @Self.Show;
  U := @Self.Update;
  D := @Self.Delete;
  AddAction(List, 'index', TMethod(I), CodePointer(@TNestedApiController.Index), [TRequest, TClass(TParent)]);
  AddAction(List, 'store', TMethod(S), CodePointer(@TNestedApiController.Store), [TClass(TStore), TClass(TParent)]);
  AddAction(List, 'show', TMethod(M), CodePointer(@TNestedApiController.Show), [TClass(TParent), TClass(TModel)]);
  AddAction(List, 'update', TMethod(U), CodePointer(@TNestedApiController.Update), [TClass(TUpdate), TClass(TParent), TClass(TModel)]);
  AddAction(List, 'destroy', TMethod(D), CodePointer(@TNestedApiController.Delete), [TClass(TParent), TClass(TModel)]);
end;

{ TApiSingletonController }

function TApiSingletonController.Show(R: TRequest): TObject;
begin
  Result := nil;
end;

function TApiSingletonController.Store(R: TStore): TObject;
begin
  Result := nil;
end;

function TApiSingletonController.Update(R: TUpdate): TObject;
begin
  Result := nil;
end;

function TApiSingletonController.Delete(R: TRequest): TObject;
begin
  Result := nil;
end;

class function TApiSingletonController.IsSingleton: Boolean;
begin
  Result := True;
end;

procedure TApiSingletonController.Describe(var List: TResourceActions);
var
  M, D: TAction;
  S: specialize TAction1<TStore>;
  U: specialize TAction1<TUpdate>;
begin
  M := @Self.Show;
  S := @Self.Store;
  U := @Self.Update;
  D := @Self.Delete;
  AddAction(List, 'show', TMethod(M), CodePointer(@TApiSingletonController.Show), [TRequest]);
  AddAction(List, 'store', TMethod(S), CodePointer(@TApiSingletonController.Store), [TClass(TStore)]);
  AddAction(List, 'update', TMethod(U), CodePointer(@TApiSingletonController.Update), [TClass(TUpdate)]);
  AddAction(List, 'destroy', TMethod(D), CodePointer(@TApiSingletonController.Delete), [TRequest]);
end;
