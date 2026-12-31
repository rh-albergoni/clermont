{ TModelQuery: scopes and building. Part of Clermont.Orm }

{ ---------- TModelQuery ---------- }

constructor TModelQuery.CreateFor(Cls: TModelClass);
var
  N: string;
begin
  Create;
  FInfo := InfoOf(Cls);
  FDb := FInfo.Db;
  S.Table := FInfo.TableName;
  S.QTable := FInfo.QTable;
  for N in FInfo.FIncludes do DoInclude(N, nil);
end;

procedure TModelQuery.CopyFrom(Src: TQueryCore);
var
  M: TModelQuery;
begin
  inherited CopyFrom(Src);
  M := Src as TModelQuery;
  FInfo := M.FInfo;
  FTrashed := M.FTrashed;
  FNoScopes := M.FNoScopes;
  FNoScope := M.FNoScope;
  FIncludes := M.FIncludes;
  FBools := M.FBools;
  FNest := M.FNest;
  FRel := M.FRel;
  FParent := M.FParent;
  FPivotRules := M.FPivotRules;
  FPivotComplex := M.FPivotComplex;
  FPivotValues := M.FPivotValues;
  FAttributes := M.FAttributes;
  FCrossed := M.FCrossed;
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
  G: TGlobalScope;
  Before, Added: string;
begin
  for G in FInfo.FScopes do
  begin
    if ListHas(FNoScope, G.Name) then Continue;
    Enclose;
    Before := S.Where;
    S.Where := '';
    TScopeCall(G.Proc)(Self);
    Added := S.Where;
    if S.HasOr then Added := '(' + Added + ')';
    S.HasOr := False;
    if Before = '' then S.Where := Added
    else if Added = '' then S.Where := Before
    else S.Where := Before + ' AND ' + Added;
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
  I: Integer;
begin
  I := FInfo.PropOf(Name);
  if (I < 0) or FInfo.Props[I].IsExtra then Exit('');
  Result := MarkPrefix + FInfo.Props[I].Quoted;
end;

function TModelQuery.InsertCol(const Name: string): string;
var
  I: Integer;
begin
  I := FInfo.PropOf(Name);
  if I < 0 then Result := inherited InsertCol(Name) else Result := FInfo.Props[I].Quoted;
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
  if S.Joins <> '' then Result := S.Table + '.' + Result;
end;

procedure TModelQuery.NoRows;
begin
  raise EModelNotFound.Create(404, 'Record not found');
end;

procedure TModelQuery.PrepareUpdate(var Pairs: TDbValues);
var
  I: Integer;
begin
  if (FInfo.FUpdated < 0) or (StampsOff > 0) then Exit;
  I := 0;
  while I < Length(Pairs) do
  begin
    if FInfo.PropOf(Pairs[I].AsText) = FInfo.FUpdated then Exit;
    Inc(I, 2);
  end;
  AddParams(Pairs, [FInfo.Props[FInfo.FUpdated].Col, NowSeconds]);
end;

procedure TModelQuery.PrepareUpsert(var Rows: TRowPairs; var Update_: TStringArray);
var
  I, K: Integer;

  function Has_(const Row_: TDbValues; Index: Integer): Boolean;
  var
    J: Integer;
  begin
    J := 0;
    while J < Length(Row_) do
    begin
      if FInfo.PropOf(Row_[J].AsText) = Index then Exit(True);
      Inc(J, 2);
    end;
    Result := False;
  end;

begin
  for I := 0 to High(Rows) do
  begin
    for K in FInfo.FUnique do
      if not Has_(Rows[I], K) then
        if FInfo.FUlid then AddParams(Rows[I], [FInfo.Props[K].Col, NewUlid])
        else AddParams(Rows[I], [FInfo.Props[K].Col, NewUuid7]);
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
      K := FInfo.PropOf(Rows[0][I].AsText);
      if (K < 0) or ((K <> FInfo.FCreated) and (K <> FInfo.FKey)) then AddName(Update_, Rows[0][I].AsText);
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
  N, Rest: string;
  I: Integer;
begin
  if Skipping then Exit;
  N := SplitPath(ParseInclude(Relation, nil).Path, Rest);
  if FInfo.FindRelation(N) = nil then raise EModel.CreateFmt('%s has no relation %s', [FInfo.Cls.ClassName, N]);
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
  N: string;
begin
  if Skipping then Exit;
  for N in Relations do DoInclude(N, nil);
end;

procedure TModelQuery.DoIncludeOnly(const Relations: array of string);
begin
  if Skipping then Exit;
  FIncludes := nil;
  DoInclude(Relations);
end;

procedure TModelQuery.DoWithout(const Relation: string);
var
  I, N: Integer;
  L: array of TIncludeItem;
begin
  if Skipping then Exit;
  L := nil;
  N := 0;
  SetLength(L, Length(FIncludes));
  for I := 0 to High(FIncludes) do
    if not SameText(FIncludes[I].Path, Relation) and (Pos(LowerCase(Relation) + '.', LowerCase(FIncludes[I].Path)) <> 1) then
    begin
      L[N] := FIncludes[I];
      Inc(N);
    end;
  SetLength(L, N);
  FIncludes := L;
end;

procedure TModelQuery.DoIncludeWhereHas(const Relation: string; Constraint: TModelQuery);
begin
  if Skipping then Exit;
  DoHas('AND', Relation, Constraint, '>=', 1);
  DoInclude(Relation, Constraint);
end;
