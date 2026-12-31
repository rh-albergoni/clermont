{ TModelBase: loaded relations. Part of Clermont.Orm }

{ ---- relations in the object ---- }

function TModelBase.IsLoaded(Relation: TRelationDef): Boolean;
begin
  Result := FLoaded and (QWord(1) shl Relation.FIndex) <> 0;
end;

function TModelBase.GetRelated(Relation: TRelationDef): TObject;
begin
  if Relation.FOffset >= 0 then Result := TObject(PPointer(Pointer(Self) + Relation.FOffset)^)
  else if (FMore <> nil) and (Relation.FIndex < Length(FMore^.Related)) then Result := FMore^.Related[Relation.FIndex]
  else Result := nil;
end;

procedure TModelBase.SetRelated(Relation: TRelationDef; Obj: TObject);
begin
  FLoaded := FLoaded or (QWord(1) shl Relation.FIndex);
  if Relation.FOffset >= 0 then
  begin
    PPointer(Pointer(Self) + Relation.FOffset)^ := Pointer(Obj);
    Exit;
  end;
  More;
  if Length(FMore^.Related) = 0 then SetLength(FMore^.Related, Length(Info.Relations));
  FMore^.Related[Relation.FIndex] := Obj;
end;

function TModelBase.RelationLoaded(const Name: string): Boolean;
begin
  Result := IsLoaded(Info.Relation(Name));
end;

function TModelBase.GetRelation(const Name: string): TObject;
var
  Relation: TRelationDef;
begin
  Relation := Info.Relation(Name);
  if not IsLoaded(Relation) then
  begin
    if NoLazyLoading and FFromList then
      raise ELazyLoading.CreateFmt('Relation %s of %s was not loaded: use Include (avoids one query per record)', [Name, ClassName]);
    DoLoad([Name], nil, True);
  end;
  Result := GetRelated(Relation);
end;

procedure TModelBase.SetRelation(const Name: string; Obj: TObject);
var
  Relation: TRelationDef;
begin
  Relation := Info.Relation(Name);
  if Obj <> nil then
    if Relation.Many then
    begin
      if not (Obj is TModelCollection) then Relation.Fail('expects a collection');
    end
    else if not (Obj is TModelBase) or ((Relation.FTarget <> nil) and not Obj.InheritsFrom(Relation.FTarget)) then Relation.Fail('expects another model');
  SetRelated(Relation, Obj);
end;

procedure TModelBase.UnsetRelation(const Name: string);
var
  Relation: TRelationDef;
begin
  Relation := Info.Relation(Name);
  SetRelated(Relation, nil);
  FLoaded := FLoaded and not (QWord(1) shl Relation.FIndex);
end;

procedure TModelBase.Associate(const Relation: string; Owner: TModelBase);
var
  Definition: TRelationDef;
begin
  Definition := Info.Relation(Relation);
  if Owner = nil then
  begin
    Dissociate(Relation);
    Exit;
  end;
  case Definition.FKind of
    rkBelongsTo:
      begin
        if not Owner.InheritsFrom(Definition.FTarget) then Definition.Fail('expects ' + Definition.FTarget.ClassName);
        Assign(Definition.FParentProp, Owner.ValueAt(Owner.Info.NeedProp(Definition.FLocalKey), True));
      end;
    rkMorphTo:
      begin
        Assign(Definition.FParentProp, Owner.KeyValue);
        Assign(Definition.FTypeProp, MorphNameOf(Owner.ClassType));
      end;
  else
    Definition.Fail('Associate only applies to BelongsTo and MorphTo');
  end;
  SetRelated(Definition, Owner);
end;

procedure TModelBase.Dissociate(const Relation: string);
var
  Definition: TRelationDef;
begin
  Definition := Info.Relation(Relation);
  if not (Definition.FKind in [rkBelongsTo, rkMorphTo]) then Definition.Fail('Dissociate only applies to BelongsTo and MorphTo');
  Assign(Definition.FParentProp, DbNull);
  if Definition.FKind = rkMorphTo then Assign(Definition.FTypeProp, DbNull);
  SetRelated(Definition, nil);
end;

procedure TModelBase.StartRelation(Rel: TModelQuery; const Name: string);
var
  Relation: TRelationDef;
begin
  Relation := Info.Relation(Name);
  if Relation.FKind = rkMorphTo then
  begin
    if not IsNullAt(Relation.FTypeProp) then
      if not GetMorphedModel(ValueAt(Relation.FTypeProp).AsText).InheritsFrom(Rel.FInfo.Cls) then
        Relation.Fail('the owner is of another type');
  end
  else if not Relation.FTarget.InheritsFrom(Rel.FInfo.Cls) then
    Relation.Fail('it is for ' + Relation.FTarget.ClassName + ', not ' + Rel.FInfo.Cls.ClassName);
  Rel.InitRelation(Relation, Self);
end;

function TModelBase.RelationQuery(const Name: string): TModelQuery;
var
  Relation: TRelationDef;
begin
  Relation := Info.Relation(Name);
  if Relation.FTarget = nil then Relation.Fail('use Related with the owner type');
  Result := TModelQuery.CreateFor(Relation.FTarget);
  StartRelation(Result, Name);
end;

function TModelBase.OwnerRelation(Owner: TClass; const Name: string): string;
var
  Relation: TRelationDef;
begin
  if Name <> '' then
  begin
    Relation := Info.FindRelation(Name);
    if (Relation <> nil) and (Relation.FKind in [rkBelongsTo, rkMorphTo]) then Exit(Relation.FName);
    Exit('');
  end;
  { if there is more than one, the one with the class name }
  Result := '';
  for Relation in Info.Relations do
    if (Relation.FKind = rkBelongsTo) and Owner.InheritsFrom(Relation.FTarget) and ((Result = '') or SameText(Relation.FSnake, BaseName(Owner))) then
      Result := Relation.FName;
end;

function TModelBase.ChildRelation(Child: TClass; const Name: string): string;
var
  Relation: TRelationDef;
begin
  if Name <> '' then
  begin
    Relation := Info.FindRelation(Name);
    if (Relation <> nil) and not (Relation.FKind in [rkBelongsTo, rkMorphTo]) then Exit(Relation.FName);
    Exit('');
  end;
  Result := '';
  for Relation in Info.Relations do
    if not (Relation.FKind in [rkBelongsTo, rkMorphTo, rkHasOneThrough, rkHasManyThrough]) and Child.InheritsFrom(Relation.FTarget) and
       ((Result = '') or SameText(Relation.FSnake, PluralName(BaseName(Child)))) then
      Result := Relation.FName;
end;

function TModelBase.IsManyToMany(const Relation: string): Boolean;
var
  Definition: TRelationDef;
begin
  Definition := Info.FindRelation(Relation);
  Result := (Definition <> nil) and Definition.HasPivot;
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
