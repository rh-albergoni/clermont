{ TModelBase: route binding, pruning and boot. TObserverBase. Part of Clermont.Orm }

{ ---- routes, pruning and boot ---- }

class function TModelBase.GetRouteKeyName: string;
begin
  Result := InfoOf(Self).FRouteKey;
  if Result = '' then Result := InfoOf(Self).KeyColumn;
end;

function TModelBase.GetRouteKey: string;
begin
  Result := GetAttribute(GetRouteKeyName).AsText;
end;

function RouteFind(Start: TModelQuery; const Value, Field: string): TBindable;
var
  I: Integer;
  F: string;
  N: Int64;
  Code: Integer;
begin
  F := Field;
  if F = '' then F := Start.FInfo.Cls.GetRouteKeyName;
  I := Start.FInfo.NeedProp(F);
  { without this MySQL would find record 1 for "/customers/1abc" }
  if Start.FInfo.Props[I].Kind in [pkInt32, pkInt64, pkAnyInt] then
  begin
    Val(Value, N, Code);
    if (Code <> 0) or (Value[1] in ['$', '%', '&', '+', ' ', 'x', 'X', '0']) and (Value <> '0') then Exit(nil);
    Start.DoWhere('AND', F, '=', N);
  end
  else
    Start.DoWhere('AND', F, '=', Value);
  Result := Start.FetchFirst(False);
end;

class function TModelBase.ResolveRouteBinding(const Value, Field: string): TBindable;
begin
  if Value = '' then Exit(nil);
  Result := RouteFind(TModelQuery.CreateFor(TModelClass(Self)), Value, Field);
end;

class function TModelBase.ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable;
var
  Start: TModelQuery;
begin
  if Value = '' then Exit(nil);
  Start := TModelQuery.CreateFor(TModelClass(Self));
  Start.DoTrashed(tmWith);
  Result := RouteFind(Start, Value, Field);
end;

function TModelBase.ResolveChildRouteBinding(const Relation, Value, Field: string): TBindable;
var
  R: TRelationDef;
  Start: TModelQuery;
begin
  if Value = '' then Exit(nil);
  R := Info.FindRelation(Relation);
  if R = nil then R := Info.FindRelation(PluralName(Relation));
  if R = nil then Info.Relation(Relation);
  R.Resolve;
  if R.FKind = rkMorphTo then R.Fail('cannot be used in a nested route');
  Start := TModelQuery.CreateFor(R.FTarget);
  Start.InitRelation(R, Self);
  Result := RouteFind(Start, Value, Field);
end;

class function TModelBase.GetMorphClass: string;
begin
  Result := MorphNameOf(Self);
end;

class function TModelBase.UnguardedQuery: TModelQuery;
begin
  Result := TModelQuery.CreateFor(TModelClass(Self));
  Result.FTrashed := tmWith;
  Result.FNoScopes := True;
  Result.FIncludes := nil;
end;

class function TModelBase.Prunable: TModelQuery;
begin
  Result := nil;
end;

class function TModelBase.MassPrunable: Boolean;
begin
  Result := False;
end;

class function TModelBase.Prune(ChunkSize: Integer): Int64;
var
  Old: TModelQuery;
  Reader: TChunkReader;
  L: TManagedList;
  M: TModelBase;
  I: Integer;
  More_: Boolean;
begin
  Result := 0;
  BeginScope;
  try
    Old := Prunable;
    if Old = nil then raise EModel.Create(ClassName + ' does not define Prunable');
    if InfoOf(TModelClass(Self)).FDeleted >= 0 then Old.FTrashed := tmWith;
    if MassPrunable then Exit(Old.ForceDelete);
    Reader := Old.EachReader(ChunkSize, '', False, True);
    try
      repeat
        More_ := Old.ReadChunk(Reader, L, nil);
        if More_ then
          for I := 0 to L.Count - 1 do
          begin
            M := TModelBase(L[I]);
            M.Pruning;
            if M.ForceDelete then Inc(Result);
          end;
      until not More_;
    finally
      Reader.Free;
    end;
  finally
    EndScope;
  end;
end;

class procedure TModelBase.Observe(Observer: TObserverClass);
var
  E: TObserverEntry;
  I: Integer;
  M: TModelInfo;
begin
  E.Cls := TModelClass(Self);
  E.Observer := Observer.Create;
  EnterCriticalSection(InfoLock);
  try
    SetLength(AllObservers, Length(AllObservers) + 1);
    AllObservers[High(AllObservers)] := E;
    for I := 0 to High(Infos) do
    begin
      M := Infos[I];
      while M <> nil do
      begin
        if M.Cls.InheritsFrom(E.Cls) then
        begin
          SetLength(M.FObservers, Length(M.FObservers) + 1);
          M.FObservers[High(M.FObservers)] := E.Observer;
        end;
        M := M.FNext;
      end;
    end;
  finally
    LeaveCriticalSection(InfoLock);
  end;
end;

class procedure TModelBase.PreventLazyLoading(On_: Boolean);
begin
  NoLazyLoading := On_;
end;

class procedure TModelBase.PreventSilentlyDiscardingAttributes(On_: Boolean);
begin
  NoSilentDiscard := On_;
end;

class procedure TModelBase.ShouldBeStrict(On_: Boolean);
begin
  NoLazyLoading := On_;
  NoSilentDiscard := On_;
end;

constructor TObserverBase.Create;
begin
end;

function TObserverBase.AfterCommit: Boolean;
begin
  Result := False;
end;
