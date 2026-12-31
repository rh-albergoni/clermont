{ TModelQuery: writing, also through relations. Part of Clermont.Orm }

{ ---- writing ---- }

procedure TModelQuery.FillRelation(M: TModelBase);
begin
  if FRel = nil then Exit;
  if not FParent.FExists then FRel.Fail('save ' + FParent.ClassName + ' before creating through the relation');
  case FRel.FKind of
    rkHasOne, rkHasMany: M.Assign(FRel.FChildProp, FParent.ValueAt(FRel.FParentProp, True));
    rkMorphOne, rkMorphMany:
      begin
        M.Assign(FRel.FChildProp, FParent.ValueAt(FRel.FParentProp, True));
        M.Assign(M.Info.NeedProp(FRel.FMorphType), FRel.FMorphValue);
      end;
    rkHasOneThrough, rkHasManyThrough: FRel.Fail('cannot create through a "through" relation');
  end;
end;

function TModelQuery.NewModel: TModelBase;
begin
  Result := FInfo.Cls.Create;
end;

function TModelQuery.MakeModel(const Pairs: array of TDbValue; Force: Boolean): TModelBase;
begin
  Result := NewModel;
  if Length(FAttributes) > 0 then Result.DoFill(FAttributes, True);
  if Length(Pairs) > 0 then Result.DoFill(Pairs, Force);
  FillRelation(Result);
end;

function TModelQuery.CreateModel(const Pairs: array of TDbValue; Force: Boolean): TModelBase;
begin
  Result := MakeModel(Pairs, Force);
  if Result.Save and (FRel <> nil) and FRel.HasPivot then Attach(Result.KeyValue);
end;

function TModelQuery.CreateQuietly(const Pairs: array of TDbValue): TModelBase;
begin
  Inc(EventsOff);
  try
    Result := CreateModel(Pairs, False);
  finally
    Dec(EventsOff);
  end;
end;

function TModelQuery.CreateWithPivot(const Pairs, PivotPairs: array of TDbValue): TModelBase;
begin
  NeedPivot('New with pivot columns');
  Result := MakeModel(Pairs, False);
  if Result.Save then Attach(Result.KeyValue, PivotPairs);
end;

{ Mode: 0 = FirstOrNew, 1 = FirstOrCreate, 2 = CreateOrFirst, 3 = UpdateOrCreate }
function TModelQuery.FirstOr(const Attributes, Values: array of TDbValue; Mode: Integer): TModelBase;
var
  F: TModelQuery;
  All: TDbValues;
  Pin: TTransaction;

  procedure Change;
  begin
    if (Mode <> 3) or (Length(Values) = 0) then Exit;
    Result.DoFill(Values, False);
    Result.Save;
  end;

  { many-to-many: the record may exist without being linked to this parent }
  function Unlinked: TModelBase;
  var
    Free_: TModelQuery;
  begin
    Result := nil;
    if (FRel = nil) or not FRel.HasPivot then Exit;
    Free_ := TModelQuery.CreateFor(FInfo.Cls);
    Free_.DoWherePairs('AND', Attributes);
    Result := Free_.FetchFirst(False);
    if (Result = nil) or (Mode = 0) then Exit;
    try
      Attach(Result.KeyValue);
    except
      on EDbDuplicate do ; { another request has just linked it }
    end;
  end;

begin
  All := DbParams(Attributes);
  AddParams(All, Values);
  F := TModelQuery(CloneCore);
  F.Enclose;
  F.DoWherePairs('AND', Attributes);
  if Mode <> 2 then
  begin
    Result := F.FetchFirst(False);
    if Result = nil then Result := Unlinked;
    if Result <> nil then
    begin
      Change;
      Exit;
    end;
    if Mode = 0 then Exit(MakeModel(All, False));
  end;
  { another request may create the same record between the find and the INSERT }
  try
    Result := CreateModel(All, False);
  except
    on EDbDuplicate do
    begin
      { on the write server: the read replica may not have the record yet }
      Pin := FDb.Reserve;
      try
        Result := F.FetchFirst(False);
        if Result = nil then Result := Unlinked;
      finally
        Pin.Rollback;
      end;
      if Result = nil then raise;
      Change;
    end;
  end;
end;

procedure TModelQuery.InsertList(List: TManagedList);
var
  I, J, N, At, Per: Integer;
  M: TModelBase;
  P: TDbValues;
  Cols, One_, Sql: string;
  R: TDbResult;
  K: Boolean;
  Use: array of Boolean;

  procedure Prepare_(Item: TModelBase);
  begin
    Item.InitOrig;
    Item.SetStampsForInsert;
    if StampsOff = 0 then
    begin
      if (FInfo.FCreated >= 0) and not Item.IsDirtyAt(FInfo.FCreated) then Item.SetNow(FInfo.FCreated);
      if (FInfo.FUpdated >= 0) and not Item.IsDirtyAt(FInfo.FUpdated) then Item.SetNow(FInfo.FUpdated);
    end;
    if FInfo.FHashed then Item.ApplyHash;
  end;

begin
  if List.Count = 0 then Exit;
  { the key goes in if the first one already has one }
  for I := 0 to List.Count - 1 do
  begin
    if TModelBase(List[I]).FExists then raise EModel.Create('InsertMany with a record that already exists');
    Prepare_(TModelBase(List[I]));
  end;
  M := TModelBase(List[0]);
  K := (FInfo.FKey < 0) or not FInfo.FIncrementing or M.IsDirtyAt(FInfo.FKey);
  SetLength(Use, Length(FInfo.Props));
  Cols := '';
  One_ := '';
  N := 0;
  for J := 0 to High(FInfo.Props) do
  begin
    if FInfo.Props[J].IsExtra or ((J = FInfo.FKey) and not K) then Continue;
    { text that nobody set gets the column default }
    for I := 0 to List.Count - 1 do
      if not TModelBase(List[I]).IsUnset(J) then
      begin
        Use[J] := True;
        Break;
      end;
    if not Use[J] then Continue;
    if N > 0 then
    begin
      Cols := Cols + ', ';
      One_ := One_ + ', ';
    end;
    Cols := Cols + FInfo.Props[J].Quoted;
    One_ := One_ + '?';
    Inc(N);
  end;
  Per := FDb.Dialect.MaxParams div N;
  if Per > 500 then Per := 500; { the prepared SQL of each size is kept }
  At := 0;
  while At < List.Count do
  begin
    if Per > List.Count - At then Per := List.Count - At;
    Sql := 'INSERT INTO ' + FInfo.QTable + ' (' + Cols + ') VALUES (' + One_ + ')';
    for I := 2 to Per do Sql := Sql + ', (' + One_ + ')';
    P := nil;
    SetLength(P, Per * N);
    R.Affected := 0;
    for I := At to At + Per - 1 do
    begin
      M := TModelBase(List[I]);
      for J := 0 to High(FInfo.Props) do
      begin
        if not Use[J] then Continue;
        if M.IsUnset(J) then P[R.Affected] := DbNull else P[R.Affected] := M.ValueAt(J);
        Inc(R.Affected);
      end;
    end;
    FDb.Run(FDb.Dialect.Finish(Sql), P, nil, R);
    Inc(At, Per);
  end;
end;

function TModelQuery.Delete: Int64;
begin
  if FInfo.FDeleted < 0 then Exit(ForceDelete);
  Result := Update([FInfo.Props[FInfo.FDeleted].Col, NowSeconds]);
end;

function TModelQuery.ForceDelete: Int64;
var
  Old: TTrashedMode;
  OldAll: Boolean;
begin
  { also reaches the ones already deleted }
  Old := FTrashed;
  OldAll := S.AllRows;
  if FTrashed = tmWithout then FTrashed := tmWith;
  if (FTrashed = tmOnly) and (FInfo.FDeleted >= 0) then S.AllRows := True; { OnlyTrashed is already a filter }
  try
    Result := inherited Delete;
  finally
    FTrashed := Old;
    S.AllRows := OldAll;
  end;
end;

{ with no other conditions, restores all the deleted ones }
function TModelQuery.Restore: Int64;
var
  Old: TTrashedMode;
  OldAll: Boolean;
begin
  if FInfo.FDeleted < 0 then raise EModel.Create(FInfo.Cls.ClassName + ' does not use soft delete');
  Old := FTrashed;
  OldAll := S.AllRows;
  FTrashed := tmOnly;
  S.AllRows := True;
  try
    Result := Update([FInfo.Props[FInfo.FDeleted].Col, DbNull]);
  finally
    FTrashed := Old;
    S.AllRows := OldAll;
  end;
end;

function TModelQuery.DeleteKeys(const Keys: array of TDbValue; Force: Boolean): Int64;
var
  L: TManagedList;
  I: Integer;
  Done: Boolean;
begin
  Result := 0;
  if Length(Keys) = 0 then Exit;
  DoWhereKeys(Keys, False);
  FIncludes := nil;
  if Force and (FInfo.FDeleted >= 0) then FTrashed := tmWith;
  L := TManagedList.Create;
  FetchInto(L);
  for I := 0 to L.Count - 1 do
  begin
    if Force then Done := TModelBase(L[I]).ForceDelete else Done := TModelBase(L[I]).Delete;
    if Done then Inc(Result);
  end;
end;

{ ---- writing through the relation ---- }

function TModelQuery.Save(Model: TModelBase): Boolean;
begin
  Result := Save(Model, []);
end;

function TModelQuery.Save(Model: TModelBase; const PivotPairs: array of TDbValue): Boolean;
begin
  NeedParent('Save');
  if not Model.InheritsFrom(FRel.FTarget) then FRel.Fail('expects ' + FRel.FTarget.ClassName);
  FillRelation(Model);
  Result := Model.Save;
  if Result and FRel.HasPivot then Attach(Model.KeyValue, PivotPairs);
end;

procedure TModelQuery.SaveMany(const Models: array of TModelBase);
var
  M: TModelBase;
begin
  for M in Models do Save(M);
end;

procedure TModelQuery.Associate(Owner: TModelBase);
begin
  NeedParent('Associate');
  FParent.Associate(FRel.FName, Owner);
end;

procedure TModelQuery.Dissociate;
begin
  NeedParent('Dissociate');
  FParent.Dissociate(FRel.FName);
end;

function TModelQuery.ParentKey: TDbValue;
begin
  if not FParent.FExists then FRel.Fail('save ' + FParent.ClassName + ' first');
  Result := FParent.ValueAt(FRel.FParentProp, True);
end;

{ pivot table rows that belong to the parent }
function TModelQuery.PivotQuery: TBuilder;
var
  Rule: TRelationRule;
begin
  NeedPivot('This operation');
  if FPivotComplex then FRel.Fail('Attach, Detach and Sync only accept simple WherePivot (no OR or lists)');
  Result := FDb.Table(FRel.FTable).Where(FRel.FForeignKey, ParentKey);
  if FRel.FMorphValue <> '' then Result.Where(FRel.FMorphType, FRel.FMorphValue);
  for Rule in FRel.FRules do
    if Rule.Pivot then Result.Where(Rule.Col, Rule.Op, Rule.Value);
  for Rule in FPivotRules do Result.Where(Rule.Col, Rule.Op, Rule.Value);
end;

procedure SetPair(var P: TDbValues; const Name: string; const V: TDbValue);
var
  I: Integer;
begin
  I := 0;
  while I < High(P) do
  begin
    if SameText(P[I].AsText, Name) then
    begin
      P[I + 1] := V;
      Exit;
    end;
    Inc(I, 2);
  end;
  AddParams(P, [Name, V]);
end;

procedure TModelQuery.InsertPivots(const Items: array of TPivotItem; const Shared_: TDbValues);
var
  Rows: TRowPairs;
  I, J: Integer;
  Rule: TRelationRule;
  Base: TDbValues;
  Cols: TStringArray;
  R: TDbValues;
  Now_: TDbValue;

  function Find_(const Row_: TDbValues; const Name: string): TDbValue;
  var
    K: Integer;
  begin
    K := 0;
    while K < High(Row_) do
    begin
      if SameText(Row_[K].AsText, Name) then Exit(Row_[K + 1]);
      Inc(K, 2);
    end;
    Result := DbNull;
  end;

begin
  NeedPivot('Attach');
  if Length(Items) = 0 then Exit;
  Base := nil;
  SetPair(Base, FRel.FForeignKey, ParentKey);
  if FRel.FMorphValue <> '' then SetPair(Base, FRel.FMorphType, FRel.FMorphValue);
  { WherePivot in the definition acts as an initial value, so the created row stays in the relation }
  for Rule in FRel.FRules do
    if Rule.Pivot and (Rule.Op = '=') then SetPair(Base, Rule.Col, Rule.Value);
  I := 0;
  while I < High(FPivotValues) do
  begin
    SetPair(Base, FPivotValues[I].AsText, FPivotValues[I + 1]);
    Inc(I, 2);
  end;
  if FRel.FPivotTimestamps then
  begin
    Now_ := NowSeconds;
    SetPair(Base, 'created_at', Now_);
    SetPair(Base, 'updated_at', Now_);
  end;
  Rows := nil;
  SetLength(Rows, Length(Items));
  Cols := nil;
  for I := 0 to High(Items) do
  begin
    if Items[I].Id.IsNull then FRel.Fail('null id in Attach');
    R := Copy(Base);
    SetPair(R, FRel.FRelatedKey, Items[I].Id);
    J := 0;
    while J < High(Shared_) do
    begin
      SetPair(R, Shared_[J].AsText, Shared_[J + 1]);
      Inc(J, 2);
    end;
    J := 0;
    while J < High(Items[I].Pairs) do
    begin
      SetPair(R, Items[I].Pairs[J].AsText, Items[I].Pairs[J + 1]);
      Inc(J, 2);
    end;
    Rows[I] := R;
    J := 0;
    while J < High(R) do
    begin
      if not HasName(Cols, R[J].AsText) then AddName(Cols, R[J].AsText);
      Inc(J, 2);
    end;
  end;
  { a single INSERT: rows that did not set a column get null }
  for I := 0 to High(Rows) do
  begin
    R := nil;
    SetLength(R, Length(Cols) * 2);
    for J := 0 to High(Cols) do
    begin
      R[J * 2] := Cols[J];
      R[J * 2 + 1] := Find_(Rows[I], Cols[J]);
    end;
    Rows[I] := R;
  end;
  FDb.Table(FRel.FTable).Insert(Rows);
end;

{ Touches from both sides }
procedure TModelQuery.TouchPivot;
var
  R: TRelationDef;
begin
  if StampsOff > 0 then Exit;
  if HasName(FRel.FOwner.FTouches, FRel.FName) then FParent.TouchOwners;
  if FRel.FOwner.FUpdated < 0 then Exit;
  for R in FRel.FTargetInfo.Relations do
    if R.HasPivot and HasName(FRel.FTargetInfo.FTouches, R.FName) then
    begin
      R.Resolve;
      if (R.FTable = FRel.FTable) and (R.FTarget = FRel.FOwner.Cls) then
      begin
        FParent.Touch;
        Exit;
      end;
    end;
end;

procedure TModelQuery.Attach(const Id: TDbValue);
begin
  Attach([PivotRow(Id, [])], []);
end;

procedure TModelQuery.Attach(const Id: TDbValue; const Pairs: array of TDbValue);
begin
  Attach([PivotRow(Id, Pairs)], []);
end;

procedure TModelQuery.Attach(const Items: array of TPivotItem);
begin
  Attach(Items, []);
end;

procedure TModelQuery.Attach(const Items: array of TPivotItem; const Pairs: array of TDbValue);
begin
  InsertPivots(Items, DbParams(Pairs));
  TouchPivot;
end;

function TModelQuery.Detach: Int64;
begin
  Result := PivotQuery.Delete;
  TouchPivot;
end;

function TModelQuery.Detach(const Id: TDbValue): Int64;
begin
  Result := Detach([Id]);
end;

function TModelQuery.Detach(const Ids: array of TDbValue): Int64;
begin
  NeedPivot('Detach');
  if Length(Ids) = 0 then Exit(0);
  Result := PivotQuery.WhereIn(FRel.FRelatedKey, Ids).Delete;
  TouchPivot;
end;

function IndexOfId(const L: TDbValues; const V: TDbValue): Integer;
var
  T: string;
begin
  T := V.AsText;
  for Result := 0 to High(L) do
    if L[Result].AsText = T then Exit;
  Result := -1;
end;

function TModelQuery.UpdateExistingPivot(const Id: TDbValue; const Pairs: array of TDbValue): Int64;
var
  P: TDbValues;
begin
  NeedPivot('UpdateExistingPivot');
  P := DbParams(Pairs);
  if FRel.FPivotTimestamps then SetPair(P, 'updated_at', NowSeconds);
  Result := PivotQuery.Where(FRel.FRelatedKey, Id).Update(P);
  TouchPivot;
end;

function TModelQuery.Sync(const Items: array of TPivotItem; Detaching: Boolean): TSyncResult;
var
  Current, Wanted, Gone: TDbValues;
  New_: array of TPivotItem;
  I: Integer;
begin
  Result.Attached := nil;
  Result.Detached := nil;
  Result.Updated := nil;
  if (Length(Items) = 0) and not Detaching then Exit;
  Current := PivotQuery.Pluck(FRel.FRelatedKey);
  Wanted := nil;
  New_ := nil;
  for I := 0 to High(Items) do
  begin
    if IndexOfId(Wanted, Items[I].Id) >= 0 then Continue;
    AddParams(Wanted, [Items[I].Id]);
    if IndexOfId(Current, Items[I].Id) < 0 then
    begin
      SetLength(New_, Length(New_) + 1);
      New_[High(New_)] := Items[I];
      AddParams(Result.Attached, [Items[I].Id]);
    end
    else if Length(Items[I].Pairs) > 0 then
      if PivotQuery.Where(FRel.FRelatedKey, Items[I].Id).Update(StampPairs(Items[I].Pairs)) > 0 then
        AddParams(Result.Updated, [Items[I].Id]);
  end;
  if Detaching then
  begin
    Gone := nil;
    for I := 0 to High(Current) do
      if IndexOfId(Wanted, Current[I]) < 0 then AddParams(Gone, [Current[I]]);
    if Gone <> nil then PivotQuery.WhereIn(FRel.FRelatedKey, Gone).Delete;
    Result.Detached := Gone;
  end;
  InsertPivots(New_, nil);
  if (Result.Attached <> nil) or (Result.Detached <> nil) or (Result.Updated <> nil) then TouchPivot;
end;

function TModelQuery.StampPairs(const Pairs: TDbValues): TDbValues;
begin
  Result := Copy(Pairs);
  if FRel.FPivotTimestamps then SetPair(Result, 'updated_at', NowSeconds);
end;

function TModelQuery.Sync(Ids: TJson; Detaching: Boolean): TSyncResult;
var
  Items: array of TPivotItem;
  C: TJson;
  N: Integer;
begin
  Items := nil;
  if (Ids <> nil) and (Ids.Kind <> jkNull) then
  begin
    if Ids.Kind <> jkArray then raise EAttribute.Create(422, 'Expected a list of ids');
    SetLength(Items, Ids.Count);
    C := Ids.First;
    N := 0;
    while C <> nil do
    begin
      if not (C.Kind in [jkNumber, jkString]) then raise EAttribute.Create(422, 'Expected a list of ids');
      Items[N].Id := JsonToDb(C);
      Inc(N);
      C := C.Next;
    end;
  end;
  Result := Sync(Items, Detaching);
end;

function TModelQuery.SyncWithoutDetaching(const Items: array of TPivotItem): TSyncResult;
begin
  Result := Sync(Items, False);
end;

function TModelQuery.SyncWithPivotValues(const Items: array of TPivotItem; const Pairs: array of TDbValue): TSyncResult;
var
  L: array of TPivotItem;
  I: Integer;
begin
  SetLength(L, Length(Items));
  for I := 0 to High(Items) do
  begin
    L[I].Id := Items[I].Id;
    L[I].Pairs := DbParams(Pairs);
  end;
  Result := Sync(L, True);
end;

function TModelQuery.Toggle(const Items: array of TPivotItem): TSyncResult;
var
  Current: TDbValues;
  New_: array of TPivotItem;
  I: Integer;
begin
  Result.Attached := nil;
  Result.Detached := nil;
  Result.Updated := nil;
  Current := PivotQuery.Pluck(FRel.FRelatedKey);
  New_ := nil;
  for I := 0 to High(Items) do
    if IndexOfId(Current, Items[I].Id) >= 0 then AddParams(Result.Detached, [Items[I].Id])
    else
    begin
      SetLength(New_, Length(New_) + 1);
      New_[High(New_)] := Items[I];
      AddParams(Result.Attached, [Items[I].Id]);
    end;
  if Result.Detached <> nil then PivotQuery.WhereIn(FRel.FRelatedKey, Result.Detached).Delete;
  InsertPivots(New_, nil);
  if (Result.Attached <> nil) or (Result.Detached <> nil) then TouchPivot;
end;
