{ TModel<T> and TObserver<T>. Part of Clermont.Orm }

{ ---------- TModel<T> ---------- }

class function TModel.Query: TQ;
begin
  Result := TQ.CreateFor(TModelClass(Self));
end;

class function TModel.NewModelQuery: TQ;
begin
  Result := Query;
  Result.WithoutGlobalScopes_;
end;

{$define QFN:=class function}
{$define QCLS:=TModel}
{$define QSELF:=TModel.TQ}
{$define QNEW:=Query}
{$i clermont.fluent.inc}
{$i clermont.fluent.model.inc}

class function TModel.Scope(Proc: TQ.TScopeProc): TQ;
begin
  Result := Query.Scope(Proc);
end;

class function TModel.Scope(Proc: TQ.TScopeArgsProc; const Args: array of TDbValue): TQ;
begin
  Result := Query.Scope(Proc, Args);
end;

class function TModel.All: TList;
begin
  Result := Query.Get;
end;

class function TModel.Find(const Key: TDbValue): T;
begin
  Result := Query.Find(Key);
end;

class function TModel.FindOrFail(const Key: TDbValue): T;
begin
  Result := Query.FindOrFail(Key);
end;

class function TModel.FindMany(const Keys: array of TDbValue): TList;
begin
  Result := Query.FindMany(Keys);
end;

class function TModel.FindOrNew(const Key: TDbValue): T;
begin
  Result := Query.FindOrNew(Key);
end;

class function TModel.First: T;
begin
  Result := Query.First;
end;

class function TModel.FirstOrFail: T;
begin
  Result := Query.FirstOrFail;
end;

class function TModel.FirstWhere(const Col: string; const AValue: TDbValue): T;
begin
  Result := Query.FirstWhere(Col, AValue);
end;

class function TModel.Paginate(PerPage: Integer): TQ.TPageOf;
begin
  Result := Query.Paginate(PerPage);
end;

class function TModel.SimplePaginate(PerPage: Integer): TQ.TSimplePageOf;
begin
  Result := Query.SimplePaginate(PerPage);
end;

class function TModel.CursorPaginate(PerPage: Integer): TQ.TCursorPageOf;
begin
  Result := Query.CursorPaginate(PerPage);
end;

class function TModel.Lazy(Size: Integer): TQ.TLazyList;
begin
  Result := Query.Lazy(Size);
end;

class function TModel.Count: Int64;
begin
  Result := Query.Count;
end;

class function TModel.Sum(const Col: string): Double;
begin
  Result := Query.Sum(Col);
end;

class function TModel.Avg(const Col: string): Double;
begin
  Result := Query.Avg(Col);
end;

class function TModel.Max(const Col: string): TDbValue;
begin
  Result := Query.Max(Col);
end;

class function TModel.Min(const Col: string): TDbValue;
begin
  Result := Query.Min(Col);
end;

class function TModel.Value(const Col: string): TDbValue;
begin
  Result := Query.Value(Col);
end;

class function TModel.Pluck(const Col: string): TDbValues;
begin
  Result := Query.Pluck(Col);
end;

class function TModel.Pluck(const Col, Key: string): TJson;
begin
  Result := Query.Pluck(Col, Key);
end;

class function TModel.Make: T;
begin
  Result := Query.Make;
end;

class function TModel.Make(const Pairs: array of TDbValue): T;
begin
  Result := Query.Make(Pairs);
end;

class function TModel.Make(Data: TJson): T;
begin
  Result := Query.Make(Data);
end;

class function TModel.New(const Pairs: array of TDbValue): T;
begin
  Result := Query.New(Pairs);
end;

class function TModel.New(Data: TJson): T;
begin
  Result := Query.New(Data);
end;

class function TModel.ForceCreate(const Pairs: array of TDbValue): T;
begin
  Result := Query.ForceCreate(Pairs);
end;

class function TModel.FirstOrNew(const Attributes: array of TDbValue): T;
begin
  Result := Query.FirstOrNew(Attributes);
end;

class function TModel.FirstOrNew(const Attributes, Values: array of TDbValue): T;
begin
  Result := Query.FirstOrNew(Attributes, Values);
end;

class function TModel.FirstOrCreate(const Attributes: array of TDbValue): T;
begin
  Result := Query.FirstOrCreate(Attributes);
end;

class function TModel.FirstOrCreate(const Attributes, Values: array of TDbValue): T;
begin
  Result := Query.FirstOrCreate(Attributes, Values);
end;

class function TModel.CreateOrFirst(const Attributes: array of TDbValue): T;
begin
  Result := Query.CreateOrFirst(Attributes);
end;

class function TModel.CreateOrFirst(const Attributes, Values: array of TDbValue): T;
begin
  Result := Query.CreateOrFirst(Attributes, Values);
end;

class function TModel.UpdateOrCreate(const Attributes, Values: array of TDbValue): T;
begin
  Result := Query.UpdateOrCreate(Attributes, Values);
end;

class function TModel.Upsert(const Rows: array of TDbValues; const UniqueBy, Columns: array of string): Int64;
begin
  Result := Query.Upsert(Rows, UniqueBy, Columns);
end;

class function TModel.Upsert(const Rows: array of TDbValues; const UniqueBy: array of string): Int64;
begin
  Result := Query.Upsert(Rows, UniqueBy);
end;

class function TModel.Delete(const Ids: array of TDbValue): Int64;
begin
  Result := Query.DeleteKeys(Ids, False);
end;

class function TModel.ForceDelete(const Ids: array of TDbValue): Int64;
begin
  Result := Query.DeleteKeys(Ids, True);
end;

class procedure TModel.Chunk(Size: Integer; Proc: TQ.TListProc);
begin
  Query.Chunk(Size, Proc);
end;

class procedure TModel.Chunk(Size: Integer; Proc: TQ.TListMethod);
begin
  Query.Chunk(Size, Proc);
end;

class procedure TModel.Each(Proc: TQ.TItemProc; Size: Integer);
begin
  Query.Each(Proc, Size);
end;

class procedure TModel.Each(Proc: TQ.TItemMethod; Size: Integer);
begin
  Query.Each(Proc, Size);
end;

class procedure TModel.InsertMany(List: TList);
begin
  Query.InsertList(List);
end;

class procedure TModel.Truncate;
begin
  Query.Truncate;
end;

class procedure TModel.AddGlobalScope(AInfo: TModelInfo; const Name: string; Proc: TQ.TScopeProc);
begin
  AInfo.GlobalScope(Name, CodePointer(Proc));
end;

function TModel.Delete: Boolean;
begin
  Result := inherited Delete;
end;

function TModel.ForceDelete: Boolean;
begin
  Result := inherited ForceDelete;
end;

function TModel.Fresh: T;
begin
  Result := nil;
  if Exists then Result := T(UnguardedQuery.FetchKey(KeyValue, False));
end;

function TModel.Replicate: T;
begin
  Result := T(TModelClass(ClassType).Create);
  DoReplicate(TModelBase(Pointer(Result)), []);
end;

function TModel.Replicate(const Except_: array of string): T;
begin
  Result := T(TModelClass(ClassType).Create);
  DoReplicate(TModelBase(Pointer(Result)), Except_);
end;

function TModel.Fill(const Pairs: array of TDbValue): T;
begin
  DoFill(Pairs, False);
  Result := T(Pointer(Self));
end;

function TModel.Fill(Data: TJson): T;
begin
  DoFill(JsonToPairs(Data), False);
  Result := T(Pointer(Self));
end;

function TModel.ForceFill(const Pairs: array of TDbValue): T;
begin
  DoFill(Pairs, True);
  Result := T(Pointer(Self));
end;

function TModel.ForceFill(Data: TJson): T;
begin
  DoFill(JsonToPairs(Data), True);
  Result := T(Pointer(Self));
end;

function TModel.SetVisible(const Names: array of string): T;
begin
  DoVisibility(Names, 2);
  Result := T(Pointer(Self));
end;

{ ---------- TObserver<T> ---------- }

procedure TObserver.Retrieved(Model: T);
begin
end;

procedure TObserver.Creating(Model: T);
begin
end;

procedure TObserver.Created(Model: T);
begin
end;

procedure TObserver.Updating(Model: T);
begin
end;

procedure TObserver.Updated(Model: T);
begin
end;

procedure TObserver.Saving(Model: T);
begin
end;

procedure TObserver.Saved(Model: T);
begin
end;

procedure TObserver.Deleting(Model: T);
begin
end;

procedure TObserver.Deleted(Model: T);
begin
end;

procedure TObserver.Trashed(Model: T);
begin
end;

procedure TObserver.ForceDeleting(Model: T);
begin
end;

procedure TObserver.ForceDeleted(Model: T);
begin
end;

procedure TObserver.Restoring(Model: T);
begin
end;

procedure TObserver.Restored(Model: T);
begin
end;

procedure TObserver.Replicating(Model: T);
begin
end;

procedure TObserver.CancelEvent;
begin
  raise EModelCancelled.Create('Operation canceled by an observer');
end;

procedure TObserver.Handle(Event: TModelEvent; Model: TModelBase);
begin
  case Event of
    evRetrieved: Retrieved(T(Pointer(Model)));
    evCreating: Creating(T(Pointer(Model)));
    evCreated: Created(T(Pointer(Model)));
    evUpdating: Updating(T(Pointer(Model)));
    evUpdated: Updated(T(Pointer(Model)));
    evSaving: Saving(T(Pointer(Model)));
    evSaved: Saved(T(Pointer(Model)));
    evDeleting: Deleting(T(Pointer(Model)));
    evDeleted: Deleted(T(Pointer(Model)));
    evTrashed: Trashed(T(Pointer(Model)));
    evForceDeleting: ForceDeleting(T(Pointer(Model)));
    evForceDeleted: ForceDeleted(T(Pointer(Model)));
    evRestoring: Restoring(T(Pointer(Model)));
    evRestored: Restored(T(Pointer(Model)));
    evReplicating: Replicating(T(Pointer(Model)));
  end;
end;
