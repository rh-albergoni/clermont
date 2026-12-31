{ TModelQuery: scopes and building. Part of Clermont.Orm }

{ ---------- TModelQuery ---------- }

constructor TModelQuery.CreateFor(Cls: TModelClass);
var
  Name: string;
begin
  Create;
  FInfo := InfoOf(Cls);
  FDb := FInfo.Db;
  State.Table := FInfo.TableName;
  State.QTable := FInfo.QTable;
  for Name in FInfo.FIncludes do DoInclude(Name, nil);
end;

procedure TModelQuery.CopyFrom(Src: TQueryCore);
var
  ModelQuery: TModelQuery;
begin
  inherited CopyFrom(Src);
  ModelQuery := Src as TModelQuery;
  FInfo := ModelQuery.FInfo;
  FTrashed := ModelQuery.FTrashed;
  FNoScopes := ModelQuery.FNoScopes;
  FNoScope := ModelQuery.FNoScope;
  FIncludes := ModelQuery.FIncludes;
  FBools := ModelQuery.FBools;
  FNest := ModelQuery.FNest;
  FRel := ModelQuery.FRel;
  FParent := ModelQuery.FParent;
  FPivotRules := ModelQuery.FPivotRules;
  FPivotComplex := ModelQuery.FPivotComplex;
  FPivotValues := ModelQuery.FPivotValues;
  FAttributes := ModelQuery.FAttributes;
  FCrossed := ModelQuery.FCrossed;
end;

function TModelQuery.NeedsPrepare: Boolean;
begin
  Result := (FInfo <> nil) and (FInfo.FScopes <> nil) and not FNoScopes;
end;

{ each global scope goes in as a group joined by AND to what is already there }
procedure TModelQuery.Prepare;
type
  TScopeCall = procedure(Q_: TModelQuery);
var
  GlobalScope: TGlobalScope;
  Before, Added: string;
begin
  for GlobalScope in FInfo.FScopes do
  begin
    if ListHas(FNoScope, GlobalScope.Name) then Continue;
    Enclose;
    Before := State.Where;
    State.Where := '';
    TScopeCall(GlobalScope.Proc)(Self);
    Added := State.Where;
    if State.HasOr then Added := '(' + Added + ')';
    State.HasOr := False;
    if Before = '' then State.Where := Added
    else if Added = '' then State.Where := Before
    else State.Where := Before + ' AND ' + Added;
  end;
end;

procedure TModelQuery.ApplyScopes;
begin
  if not NeedsPrepare then Exit;
  Prepare;
  FNoScopes := True;
end;

function TModelQuery.ExtraWhere: string;
begin
  if (FInfo = nil) or (FInfo.FDeleted < 0) or (FTrashed = tmWith) then Exit('');
  Result := MarkPrefix + FInfo.Props[FInfo.FDeleted].Quoted;
  if FTrashed = tmOnly then Result := Result + ' IS NOT NULL' else Result := Result + ' IS NULL';
end;

function TModelQuery.OwnColumn(const Name: string): string;
var
  Index: Integer;
begin
  Index := FInfo.PropOf(Name);
  if (Index < 0) or FInfo.Props[Index].IsExtra then Exit('');
  Result := MarkPrefix + FInfo.Props[Index].Quoted;
end;

function TModelQuery.InsertCol(const Name: string): string;
var
  Index: Integer;
begin
  Index := FInfo.PropOf(Name);
  if Index < 0 then Result := inherited InsertCol(Name) else Result := FInfo.Props[Index].Quoted;
end;

function TModelQuery.DefaultCols: string;
begin
  Result := FInfo.SelectCols;
end;

function TModelQuery.LatestCol: string;
begin
  if FInfo.FCreated >= 0 then Result := FInfo.Props[FInfo.FCreated].Col else Result := FInfo.KeyColumn;
end;

function TModelQuery.KeyCol: string;
begin
  Result := FInfo.KeyColumn;
  { with a join, the key of the other table is also called id }
  if State.Joins <> '' then Result := State.Table + '.' + Result;
end;

procedure TModelQuery.NoRows;
begin
  raise EModelNotFound.Create(404, 'Record not found');
end;

procedure TModelQuery.PrepareUpdate(var Pairs: TDbValues);
var
  Index: Integer;
begin
  if (FInfo.FUpdated < 0) or (StampsOff > 0) then Exit;
  Index := 0;
  while Index < Length(Pairs) do
  begin
    if FInfo.PropOf(Pairs[Index].AsText) = FInfo.FUpdated then Exit;
    Inc(Index, 2);
  end;
  AddParams(Pairs, [FInfo.Props[FInfo.FUpdated].Col, NowSeconds]);
end;

procedure TModelQuery.PrepareUpsert(var Rows: TRowPairs; var Update_: TStringArray);
var
  I, Slot: Integer;

  function Has_(const Row_: TDbValues; Index: Integer): Boolean;
  var
    Total: Integer;
  begin
    Total := 0;
    while Total < Length(Row_) do
    begin
      if FInfo.PropOf(Row_[Total].AsText) = Index then Exit(True);
      Inc(Total, 2);
    end;
    Result := False;
  end;

begin
  for I := 0 to High(Rows) do
  begin
    for Slot in FInfo.FUnique do
      if not Has_(Rows[I], Slot) then
        if FInfo.FUlid then AddParams(Rows[I], [FInfo.Props[Slot].Col, NewUlid])
        else AddParams(Rows[I], [FInfo.Props[Slot].Col, NewUuid7]);
    if StampsOff > 0 then Continue;
    if (FInfo.FCreated >= 0) and not Has_(Rows[I], FInfo.FCreated) then AddParams(Rows[I], [FInfo.Props[FInfo.FCreated].Col, NowSeconds]);
    if (FInfo.FUpdated >= 0) and not Has_(Rows[I], FInfo.FUpdated) then AddParams(Rows[I], [FInfo.Props[FInfo.FUpdated].Col, NowSeconds]);
  end;
  { without a list, updates everything given, except the creation date and the keys generated now }
  if Update_ = nil then
  begin
    I := 0;
    while I < Length(Rows[0]) do
    begin
      Slot := FInfo.PropOf(Rows[0][I].AsText);
      if (Slot < 0) or ((Slot <> FInfo.FCreated) and (Slot <> FInfo.FKey)) then AddName(Update_, Rows[0][I].AsText);
      Inc(I, 2);
    end;
  end
  else if (FInfo.FUpdated >= 0) and (StampsOff = 0) and not HasName(Update_, FInfo.Props[FInfo.FUpdated].Col) then
    AddName(Update_, FInfo.Props[FInfo.FUpdated].Col);
end;

procedure TModelQuery.DoTrashed(Mode: TTrashedMode);
begin
  if Skipping then Exit;
  if FInfo.FDeleted < 0 then raise EModel.Create(FInfo.Cls.ClassName + ' does not use soft delete');
  FTrashed := Mode;
end;

procedure TModelQuery.DoWithoutScope(const Name: string);
begin
  if Skipping then Exit;
  if Name = '*' then
  begin
    FNoScopes := True;
    { soft delete is a global scope too }
    FTrashed := tmWith;
  end
  else
    AddName(FNoScope, Name);
end;

procedure TModelQuery.WithoutGlobalScopes_;
begin
  DoWithoutScope('*');
  FIncludes := nil;
end;

procedure TModelQuery.DoInclude(const Relation: string; Constraint: TModelQuery);
var
  Name, Rest: string;
  I: Integer;
begin
  if Skipping then Exit;
  Name := SplitPath(ParseInclude(Relation, nil).Path, Rest);
  if FInfo.FindRelation(Name) = nil then raise EModel.CreateFmt('%s has no relation %s', [FInfo.Cls.ClassName, Name]);
  { repeated: the last one wins }
  for I := 0 to High(FIncludes) do
    if SameText(FIncludes[I].Path, ParseInclude(Relation, nil).Path) then
    begin
      FIncludes := Copy(FIncludes);
      FIncludes[I] := ParseInclude(Relation, Constraint);
      Exit;
    end;
  SetLength(FIncludes, Length(FIncludes) + 1);
  FIncludes[High(FIncludes)] := ParseInclude(Relation, Constraint);
end;

procedure TModelQuery.DoInclude(const Relations: array of string);
var
  Relation: string;
begin
  if Skipping then Exit;
  for Relation in Relations do DoInclude(Relation, nil);
end;

procedure TModelQuery.DoIncludeOnly(const Relations: array of string);
begin
  if Skipping then Exit;
  FIncludes := nil;
  DoInclude(Relations);
end;

procedure TModelQuery.DoWithout(const Relation: string);
var
  I, Total: Integer;
  IncludeItems: array of TIncludeItem;
begin
  if Skipping then Exit;
  IncludeItems := nil;
  Total := 0;
  SetLength(IncludeItems, Length(FIncludes));
  for I := 0 to High(FIncludes) do
    if not SameText(FIncludes[I].Path, Relation) and (Pos(LowerCase(Relation) + '.', LowerCase(FIncludes[I].Path)) <> 1) then
    begin
      IncludeItems[Total] := FIncludes[I];
      Inc(Total);
    end;
  SetLength(IncludeItems, Total);
  FIncludes := IncludeItems;
end;

procedure TModelQuery.DoIncludeWhereHas(const Relation: string; Constraint: TModelQuery);
begin
  if Skipping then Exit;
  DoHas('AND', Relation, Constraint, '>=', 1);
  DoInclude(Relation, Constraint);
end;
