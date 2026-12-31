{ TModelBase: loaded relations. Part of Clermont.Orm }

{ ---- relations in the object ---- }

function TModelBase.IsLoaded(R: TRelationDef): Boolean;
begin
  Result := FLoaded and (QWord(1) shl R.FIndex) <> 0;
end;

function TModelBase.GetRelated(R: TRelationDef): TObject;
begin
  if R.FOffset >= 0 then Result := TObject(PPointer(Pointer(Self) + R.FOffset)^)
  else if (FMore <> nil) and (R.FIndex < Length(FMore^.Related)) then Result := FMore^.Related[R.FIndex]
  else Result := nil;
end;

procedure TModelBase.SetRelated(R: TRelationDef; Obj: TObject);
begin
  FLoaded := FLoaded or (QWord(1) shl R.FIndex);
  if R.FOffset >= 0 then
  begin
    PPointer(Pointer(Self) + R.FOffset)^ := Pointer(Obj);
    Exit;
  end;
  More;
  if Length(FMore^.Related) = 0 then SetLength(FMore^.Related, Length(Info.Relations));
  FMore^.Related[R.FIndex] := Obj;
end;

function TModelBase.RelationLoaded(const Name: string): Boolean;
begin
  Result := IsLoaded(Info.Relation(Name));
end;

function TModelBase.GetRelation(const Name: string): TObject;
var
  R: TRelationDef;
begin
  R := Info.Relation(Name);
  if not IsLoaded(R) then
  begin
    if NoLazyLoading and FFromList then
      raise ELazyLoading.CreateFmt('Relation %s of %s was not loaded: use Include (avoids one query per record)', [Name, ClassName]);
    DoLoad([Name], nil, True);
  end;
  Result := GetRelated(R);
end;

procedure TModelBase.SetRelation(const Name: string; Obj: TObject);
var
  R: TRelationDef;
begin
  R := Info.Relation(Name);
  if Obj <> nil then
    if R.Many then
    begin
      if not (Obj is TModelCollection) then R.Fail('expects a collection');
    end
    else if not (Obj is TModelBase) or ((R.FTarget <> nil) and not Obj.InheritsFrom(R.FTarget)) then R.Fail('expects another model');
  SetRelated(R, Obj);
end;

procedure TModelBase.UnsetRelation(const Name: string);
var
  R: TRelationDef;
begin
  R := Info.Relation(Name);
  SetRelated(R, nil);
  FLoaded := FLoaded and not (QWord(1) shl R.FIndex);
end;

procedure TModelBase.Associate(const Relation: string; Owner: TModelBase);
var
  R: TRelationDef;
begin
  R := Info.Relation(Relation);
  if Owner = nil then
  begin
    Dissociate(Relation);
    Exit;
  end;
  case R.FKind of
    rkBelongsTo:
      begin
        if not Owner.InheritsFrom(R.FTarget) then R.Fail('expects ' + R.FTarget.ClassName);
        Assign(R.FParentProp, Owner.ValueAt(Owner.Info.NeedProp(R.FLocalKey), True));
      end;
    rkMorphTo:
      begin
        Assign(R.FParentProp, Owner.KeyValue);
        Assign(R.FTypeProp, MorphNameOf(Owner.ClassType));
      end;
  else
    R.Fail('Associate only applies to BelongsTo and MorphTo');
  end;
  SetRelated(R, Owner);
end;

procedure TModelBase.Dissociate(const Relation: string);
var
  R: TRelationDef;
begin
  R := Info.Relation(Relation);
  if not (R.FKind in [rkBelongsTo, rkMorphTo]) then R.Fail('Dissociate only applies to BelongsTo and MorphTo');
  Assign(R.FParentProp, DbNull);
  if R.FKind = rkMorphTo then Assign(R.FTypeProp, DbNull);
  SetRelated(R, nil);
end;

procedure TModelBase.StartRelation(Rel: TModelQuery; const Name: string);
var
  R: TRelationDef;
begin
  R := Info.Relation(Name);
  if R.FKind = rkMorphTo then
  begin
    if not IsNullAt(R.FTypeProp) then
      if not GetMorphedModel(ValueAt(R.FTypeProp).AsText).InheritsFrom(Rel.FInfo.Cls) then
        R.Fail('the owner is of another type');
  end
  else if not R.FTarget.InheritsFrom(Rel.FInfo.Cls) then
    R.Fail('it is for ' + R.FTarget.ClassName + ', not ' + Rel.FInfo.Cls.ClassName);
  Rel.InitRelation(R, Self);
end;

function TModelBase.RelationQuery(const Name: string): TModelQuery;
var
  R: TRelationDef;
begin
  R := Info.Relation(Name);
  if R.FTarget = nil then R.Fail('use Related with the owner type');
  Result := TModelQuery.CreateFor(R.FTarget);
  StartRelation(Result, Name);
end;

function TModelBase.OwnerRelation(Owner: TClass; const Name: string): string;
var
  R: TRelationDef;
begin
  if Name <> '' then
  begin
    R := Info.FindRelation(Name);
    if (R <> nil) and (R.FKind in [rkBelongsTo, rkMorphTo]) then Exit(R.FName);
    Exit('');
  end;
  { if there is more than one, the one with the class name }
  Result := '';
  for R in Info.Relations do
    if (R.FKind = rkBelongsTo) and Owner.InheritsFrom(R.FTarget) and ((Result = '') or SameText(R.FSnake, BaseName(Owner))) then
      Result := R.FName;
end;

function TModelBase.ChildRelation(Child: TClass; const Name: string): string;
var
  R: TRelationDef;
begin
  if Name <> '' then
  begin
    R := Info.FindRelation(Name);
    if (R <> nil) and not (R.FKind in [rkBelongsTo, rkMorphTo]) then Exit(R.FName);
    Exit('');
  end;
  Result := '';
  for R in Info.Relations do
    if not (R.FKind in [rkBelongsTo, rkMorphTo, rkHasOneThrough, rkHasManyThrough]) and Child.InheritsFrom(R.FTarget) and
       ((Result = '') or SameText(R.FSnake, PluralName(BaseName(Child)))) then
      Result := R.FName;
end;

function TModelBase.IsManyToMany(const Relation: string): Boolean;
var
  R: TRelationDef;
begin
  R := Info.FindRelation(Relation);
  Result := (R <> nil) and R.HasPivot;
end;

procedure TModelBase.Adopt(const Relation: string; Child: TModelBase);
begin
  RelationQuery(Relation).FillRelation(Child);
end;

function TModelBase.RawAttributes: TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  for I := 0 to High(Info.Props) do
    if not FInfo.Props[I].IsExtra then Result.Add(FInfo.Props[I].Col, ValueToJson(ValueAt(I, True)));
end;

generic function TModelBase.Related<R>(const Name: string): specialize TQuery<R>;
begin
  Result := specialize TQuery<R>.CreateFor(TModelClass(Pointer(R)));
  StartRelation(Result, Name);
end;
