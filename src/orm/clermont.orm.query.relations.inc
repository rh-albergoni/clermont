{ TModelQuery: relations and pivot filters. Part of Clermont.Orm }

{ ---- link to the related table ---- }

{ This query is the one on the related table. Adds the joins and fixed conditions of the relation and returns the
  expression that must equal the parent key. The Where must already be closed (Enclose). }
function TModelQuery.Bind(Relation: TRelationDef; Existence: Boolean): string;
var
  Dialect: TDbDialect;
  I: Integer;
  Sub: TModelQuery;
  Params: TDbValues;
  Through: string;
  Rule: TRelationRule;
begin
  if Relation.FWithTrashed and (FTrashed = tmWithout) then FTrashed := tmWith;
  Dialect := FDb.Dialect;
  case Relation.FKind of
    rkHasOne, rkHasMany, rkBelongsTo: Result := MarkTable + '.' + Relation.FTargetInfo.Props[Relation.FChildProp].Quoted;
    rkMorphOne, rkMorphMany:
      begin
        Result := MarkTable + '.' + Relation.FTargetInfo.Props[Relation.FChildProp].Quoted;
        DoWhere('AND', State.Table + '.' + Relation.FMorphType, '=', Relation.FMorphValue);
      end;
    rkHasOneThrough, rkHasManyThrough:
      begin
        Through := Relation.FQTable;
        State.Joins := State.Joins + ' INNER JOIN ' + Relation.FThroughInfo.QTable;
        if Through <> Relation.FThroughInfo.QTable then State.Joins := State.Joins + ' AS ' + Through;
        State.Joins := State.Joins + ' ON ' + Through + '.' + QuoteName(Dialect, Relation.FSecondLocalKey) + ' = ' + MarkTable + '.' + QuoteName(Dialect, Relation.FSecondKey);
        if Relation.FThroughInfo.FDeleted >= 0 then
          Cond('AND', Through + '.' + Relation.FThroughInfo.Props[Relation.FThroughInfo.FDeleted].Quoted + ' IS NULL');
        Result := Through + '.' + QuoteName(Dialect, Relation.FForeignKey);
      end;
    rkBelongsToMany, rkMorphToMany, rkMorphedByMany:
      begin
        State.Joins := State.Joins + ' INNER JOIN ' + Relation.FQTable + ' ON ' + MarkTable + '.' +
          Relation.FTargetInfo.Props[Relation.FTargetInfo.FKey].Quoted + ' = ' + Relation.PivotCol(Relation.FRelatedKey);
        Result := Relation.PivotCol(Relation.FForeignKey);
        if Relation.FMorphValue <> '' then
        begin
          Cond('AND', Relation.PivotCol(Relation.FMorphType) + ' = ?');
          Param(Relation.FMorphValue);
        end;
      end;
  else
    Relation.Fail('this operation does not apply to MorphTo');
  end;
  for Rule in Relation.FRules do
    if Rule.Pivot then DoWhere('AND', Relation.FTable + '.' + Rule.Col, Rule.Op, Rule.Value)
    else DoWhere('AND', State.Table + '.' + Rule.Col, Rule.Op, Rule.Value);

  if Relation.FOfManySet then
  begin
    if not (Relation.FKind in [rkHasOne, rkMorphOne]) then Relation.Fail('LatestOfMany and OfMany apply to HasOne and MorphOne');
    { the chosen row is the first among those of the same parent }
    Sub := TModelQuery.CreateFor(Relation.FTarget);
    Sub.FTrashed := FTrashed;
    Sub.FIncludes := nil;
    Sub.State.QAlias := Dialect.Quote('fw_of_many');
    Sub.Cond('AND', MarkTable + '.' + Relation.FTargetInfo.Props[Relation.FChildProp].Quoted + ' = ' + MarkOuter + '.' + Relation.FTargetInfo.Props[Relation.FChildProp].Quoted);
    if Relation.FKind = rkMorphOne then Sub.DoWhere('AND', Relation.FMorphType, '=', Relation.FMorphValue);
    for Rule in Relation.FRules do Sub.DoWhere('AND', Rule.Col, Rule.Op, Rule.Value);
    if Relation.FOfMany <> '' then
    begin
      Sub.DoWhereNull('AND', Relation.FOfMany, True);
      Sub.DoOrder(Relation.FOfMany, Relation.FOfManyDesc);
    end;
    Sub.DoOrder(Relation.FTargetInfo.KeyColumn, Relation.FOfManyDesc);
    Sub.State.Limit := 1;
    Sub.DoSelect([Relation.FTargetInfo.KeyColumn], False);
    Cond('AND', MarkTable + '.' + Relation.FTargetInfo.Props[Relation.FTargetInfo.FKey].Quoted + ' = (' + Embed(Sub, Params) + ')');
    AddParams(State.WhereP, Params);
  end;

  if Existence then Exit;
  for I := 0 to High(Relation.FOrders) do DoOrder(State.Table + '.' + Relation.FOrders[I].Col, Relation.FOrders[I].Desc);
end;

{ pivot table columns, to match the parent and for Pivot[...] }
procedure TModelQuery.AddPivotCols(Relation: TRelationDef);
var
  Item: string;
  Done: TStringArray;

  procedure Add(const Col: string);
  begin
    if ListHas(Done, Col) then Exit;
    AddName(Done, Col);
    State.Cols := State.Cols + ', ' + Relation.PivotCol(Col) + ' AS ' + FDb.Dialect.Quote('pivot_' + Col);
  end;

begin
  if Relation.FKind in [rkHasOneThrough, rkHasManyThrough] then
  begin
    if State.Cols = '' then State.Cols := DefaultCols;
    State.Cols := State.Cols + ', ' + Relation.FQTable + '.' + QuoteName(FDb.Dialect, Relation.FForeignKey) + ' AS ' + FDb.Dialect.Quote(ThroughCol);
    Exit;
  end;
  if not Relation.HasPivot then Exit;
  if State.Cols = '' then State.Cols := DefaultCols;
  Done := nil;
  Add(Relation.FForeignKey); { the first one is the one LoadRelated reads }
  Add(Relation.FRelatedKey);
  for Item in Relation.FPivotCols do Add(Item);
end;

{ query linked to one parent: the orders of a customer }
procedure TModelQuery.InitRelation(Relation: TRelationDef; Parent: TModelBase);
var
  Match: string;
  ParentProp: Integer;
begin
  FRel := Relation;
  FParent := Parent;
  if Relation.FKind = rkMorphTo then
  begin
    ParentProp := Relation.FParentProp;
    if Parent.IsNullAt(ParentProp) then Cond('AND', '0 = 1')
    else DoWhere('AND', FInfo.KeyColumn, '=', Parent.ValueAt(ParentProp, True));
    Exit;
  end;
  Match := Bind(Relation, False);
  { even with State.Joins still empty, MarkTable makes the column come out qualified }
  if Parent.IsNullAt(Relation.FParentProp) then Cond('AND', '0 = 1')
  else
  begin
    Cond('AND', Match + ' = ?');
    Param(Parent.ValueAt(Relation.FParentProp, True));
  end;
  FCrossed := Relation.HasPivot;
end;

{ query of the related records, linked to the outer table: base of Has and WithCount }
function TModelQuery.RelationSub(Relation: TRelationDef; Constraint: TModelQuery): TModelQuery;
var
  Match: string;
begin
  if Constraint <> nil then
  begin
    if not Constraint.FInfo.Cls.InheritsFrom(Relation.FTarget) and not Relation.FTarget.InheritsFrom(Constraint.FInfo.Cls) then
      Relation.Fail('the constraint is for ' + Constraint.FInfo.Cls.ClassName + ', and the relation is with ' + Relation.FTarget.ClassName);
    Result := TModelQuery(Constraint.CloneCore);
  end
  else
    Result := TModelQuery.CreateFor(Relation.FTarget);
  Result.Enclose;
  Match := Result.Bind(Relation, True);
  { same table as the parent: without another name, it would be compared with itself }
  if Result.State.QTable = State.QTable then Result.State.QAlias := FDb.Dialect.Quote('fw_rel' + IntToStr(Result.FNest + 1));
  Result.Cond('AND', Match + ' = ' + MarkOuter + '.' + FInfo.Props[Relation.FParentProp].Quoted);
end;

function TModelQuery.EmbedModel(Sub: TModelQuery; const Cols: string; out Params: TDbValues): string;
begin
  Sub.State.Order := '';
  Sub.State.OrderP := nil;
  Sub.State.OrderCols := nil;
  Sub.State.Cols := '';
  Sub.State.ColsP := nil;
  Sub.State.Cols := Cols;
  Result := Embed(Sub, Params);
  if FNest < Sub.FNest + 1 then FNest := Sub.FNest + 1;
end;

procedure TModelQuery.DoHas(const Bool, Relation: string; Constraint: TModelQuery; const Op: string; Times: Integer);
var
  Definition: TRelationDef;
  Name, Rest, Sql: string;
  Inner: TModelQuery;
  Params: TDbValues;
  Absent: Boolean;
begin
  if Skipping then Exit;
  Name := SplitPath(Relation, Rest);
  Definition := FInfo.Relation(Name);
  if Definition.FKind = rkMorphTo then Definition.Fail('use WhereHasMorph, which takes the types');
  if Definition.FTargetInfo.Db <> FDb then Definition.Fail('the models use different connections');
  Absent := (Op = '<') and (Times = 1);
  if Rest <> '' then
  begin
    { "does not have a.b" = there is no a that has b }
    Inner := TModelQuery.CreateFor(Definition.FTarget);
    if Absent then Inner.DoHas('AND', Rest, Constraint, '>=', 1) else Inner.DoHas('AND', Rest, Constraint, Op, Times);
    if Absent then DoHas(Bool, Name, Inner, '<', 1) else DoHas(Bool, Name, Inner, '>=', 1);
    Exit;
  end;
  Inner := RelationSub(Definition, Constraint);
  if Absent or ((Op = '>=') and (Times = 1)) then
  begin
    Sql := 'EXISTS (' + EmbedModel(Inner, '1', Params) + ')';
    if Absent then Sql := 'NOT ' + Sql;
    Cond(Bool, Sql);
    AddParams(State.WhereP, Params);
    Exit;
  end;
  if (Op <> '=') and (Op <> '<') and (Op <> '>') and (Op <> '<=') and (Op <> '>=') and (Op <> '<>') and (Op <> '!=') then
    raise EModel.Create('Invalid operator in Has: ' + Op);
  Inner.State.Limit := -1;
  Cond(Bool, '(' + EmbedModel(Inner, 'COUNT(*)', Params) + ') ' + Op + ' ' + IntToStr(Times));
  AddParams(State.WhereP, Params);
end;

{ empty query of the model at the end of "a.b.c" }
function RelatedOf(Info: TModelInfo; const Path: string): TModelClass;
var
  Relation: TRelationDef;
  Rest: string;
begin
  Relation := Info.Relation(SplitPath(Path, Rest));
  if Relation.FTarget = nil then Relation.Fail('use WhereHasMorph, which takes the types');
  if Rest = '' then Result := Relation.FTarget else Result := RelatedOf(Relation.FTargetInfo, Rest);
end;

procedure TModelQuery.DoWhereRelation(const Bool, Relation, Col, Op: string; const AValue: TDbValue; Negate: Boolean);
var
  ModelQuery: TModelQuery;
begin
  if Skipping then Exit;
  ModelQuery := TModelQuery.CreateFor(RelatedOf(FInfo, Relation));
  ModelQuery.DoWhere('AND', Col, Op, AValue);
  if Negate then DoHas(Bool, Relation, ModelQuery, '<', 1) else DoHas(Bool, Relation, ModelQuery, '>=', 1);
end;

{ BelongsTo relation that leads to this class }
function BelongsRelation(Info: TModelInfo; Cls: TClass; const Name: string): TRelationDef;
var
  Relation: TRelationDef;
begin
  if Name <> '' then
  begin
    Result := Info.Relation(Name);
    if Result.FKind <> rkBelongsTo then Result.Fail('WhereBelongsTo needs a BelongsTo relation');
    Exit;
  end;
  Result := nil;
  for Relation in Info.Relations do
    if (Relation.FKind = rkBelongsTo) and Cls.InheritsFrom(Relation.FTarget) then
    begin
      if Result <> nil then raise EModel.CreateFmt('%s has more than one relation with %s: pass the name', [Info.Cls.ClassName, Cls.ClassName]);
      Result := Relation;
    end;
  if Result = nil then raise EModel.CreateFmt('%s does not belong to %s', [Info.Cls.ClassName, Cls.ClassName]);
  Result.Resolve;
end;

procedure TModelQuery.DoWhereBelongsTo(const Bool: string; Owner: TModelBase; const Relation: string);
var
  Definition: TRelationDef;
begin
  if Skipping then Exit;
  if Owner = nil then raise EModel.Create('WhereBelongsTo without the owner');
  Definition := BelongsRelation(FInfo, Owner.ClassType, Relation);
  DoWhere(Bool, Definition.FForeignKey, '=', Owner.GetAttribute(Definition.FLocalKey));
end;

procedure TModelQuery.DoWhereBelongsTo(const Bool: string; Owners: TModelCollection; const Relation: string);
var
  Definition: TRelationDef;
begin
  if Skipping then Exit;
  Definition := BelongsRelation(FInfo, Owners.ItemClass, Relation);
  DoWhereIn(Bool, Definition.FForeignKey, Owners.Pluck(Definition.FLocalKey), False);
end;

procedure TModelQuery.DoWhereAttachedTo(const Bool: string; Model: TModelBase; const Relation: string);
var
  Definition: TRelationDef;
  ModelQuery: TModelQuery;
begin
  if Skipping then Exit;
  if Relation <> '' then Definition := FInfo.Relation(Relation)
  else
  begin
    for Definition in FInfo.Relations do
      if Definition.HasPivot and Model.InheritsFrom(Definition.FTarget) then Break;
    if (FInfo.Relations = nil) or not Definition.HasPivot or not Model.InheritsFrom(Definition.FTarget) then
      raise EModel.CreateFmt('%s has no to-many relation with %s', [FInfo.Cls.ClassName, Model.ClassName]);
  end;
  ModelQuery := TModelQuery.CreateFor(TModelClass(Model.ClassType));
  ModelQuery.DoWhereKey(Model.KeyValue);
  DoHas(Bool, Definition.FName, ModelQuery, '>=', 1);
end;

procedure TModelQuery.DoHasMorph(const Bool, Relation: string; const Types: array of TModelClass; Constraint: TModelQuery; Negate: Boolean);
var
  Definition: TRelationDef;
  Cls: TModelClass;
  Other: TModelInfo;
  ModelQuery: TModelQuery;
  Params: TDbValues;
  Sql: string;
begin
  if Skipping then Exit;
  Definition := FInfo.Relation(Relation);
  if Definition.FKind <> rkMorphTo then Definition.Fail('WhereHasMorph needs MorphTo');
  if Length(Types) = 0 then Definition.Fail('pass the types');
  DoGroup(Bool, False);
  for Cls in Types do
  begin
    Other := InfoOf(Cls);
    if Constraint = nil then ModelQuery := TModelQuery.CreateFor(Cls)
    else
    begin
      ModelQuery := TModelQuery(Constraint.CloneCore);
      { the constraint was written for one of the types; the same columns apply to the others }
      ModelQuery.FInfo := Other;
      ModelQuery.State.Table := Other.TableName;
      ModelQuery.State.QTable := Other.QTable;
    end;
    ModelQuery.Enclose;
    if Other.QTable = State.QTable then ModelQuery.State.QAlias := FDb.Dialect.Quote('fw_rel' + IntToStr(ModelQuery.FNest + 1));
    ModelQuery.Cond('AND', MarkTable + '.' + Other.Props[Other.FKey].Quoted + ' = ' + MarkOuter + '.' + FInfo.Props[Definition.FParentProp].Quoted);
    DoGroup('OR', False);
    DoWhere('AND', Definition.FMorphType, '=', MorphNameOf(Cls));
    Sql := 'EXISTS (' + EmbedModel(ModelQuery, '1', Params) + ')';
    if Negate then Sql := 'NOT ' + Sql;
    Cond('AND', Sql);
    AddParams(State.WhereP, Params);
    DoEndGroup;
  end;
  DoEndGroup;
end;

procedure TModelQuery.DoMorphedTo(const Bool, Relation: string; Owner: TModelBase; Negate: Boolean);
var
  Definition: TRelationDef;
begin
  if Skipping then Exit;
  Definition := FInfo.Relation(Relation);
  if Definition.FKind <> rkMorphTo then Definition.Fail('WhereMorphedTo needs MorphTo');
  DoGroup(Bool, Negate);
  DoWhere('AND', Definition.FMorphType, '=', MorphNameOf(Owner.ClassType));
  DoWhere('AND', Definition.FMorphId, '=', Owner.KeyValue);
  DoEndGroup;
end;

procedure TModelQuery.DoAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
var
  Definition: TRelationDef;
  Name, Text, Expr: string;
  Inner: TModelQuery;
  Params: TDbValues;
begin
  if Skipping then Exit;
  SplitAlias(Relation, Name, Text);
  Definition := FInfo.Relation(Name);
  if Definition.FKind = rkMorphTo then Definition.Fail('counting does not apply to MorphTo');
  Inner := RelationSub(Definition, Constraint);
  if Text = '' then
  begin
    Text := Definition.FSnake + '_' + Fn;
    if (Col <> '*') then Text := Text + '_' + SnakeCase(Copy(Col, LastDelimiter('.', Col) + 1, MaxInt));
  end;
  if State.Cols = '' then State.Cols := DefaultCols;
  if Fn = 'exists' then
  begin
    Expr := 'EXISTS (' + EmbedModel(Inner, '1', Params) + ')';
    AddName(FBools, Text);
  end
  else
  begin
    Inner.State.Limit := -1;
    if Col = '*' then Expr := '*'
    else
    begin
      Expr := Inner.OwnColumn(Col);
      if Expr = '' then Expr := Inner.Quote(Col) else Expr := MarkTable + '.' + Copy(Expr, 2, MaxInt);
    end;
    Expr := '(' + EmbedModel(Inner, UpperCase(Fn) + '(' + Expr + ')', Params) + ')';
  end;
  State.Cols := State.Cols + ', ' + Expr + ' AS ' + QuoteName(FDb.Dialect, Text);
  AddParams(State.ColsP, Params);
end;

procedure TModelQuery.DoCounts(const Relations: array of string);
var
  Relation: string;
begin
  if Skipping then Exit;
  for Relation in Relations do DoAggregate(Relation, '*', 'count', nil);
end;

procedure TModelQuery.DoWhereKey(const Key: TDbValue);
begin
  DoWhere('AND', KeyCol, '=', Key);
end;

procedure TModelQuery.DoWhereKeys(const Keys: array of TDbValue; Negate: Boolean);
begin
  DoWhereIn('AND', KeyCol, Keys, Negate);
end;

procedure TModelQuery.DoWithAttributes(const Pairs: array of TDbValue; AsConditions: Boolean);
begin
  if Skipping then Exit;
  if AsConditions then DoWherePairs('AND', Pairs);
  AddParams(FAttributes, Pairs);
end;

{ ---- filters on the pivot table ---- }

procedure TModelQuery.NeedPivot(const What: string);
begin
  if (FRel = nil) or not FRel.HasPivot then
    raise EModel.Create(What + ' only works in the query of a many-to-many relation');
end;

procedure TModelQuery.NeedParent(const What: string);
begin
  if (FRel = nil) or (FParent = nil) then raise EModel.Create(What + ' only works in the query of a relation');
end;

procedure TModelQuery.AddPivotRule(const Col, Op: string; const AValue: TDbValue);
var
  Size: Integer;
begin
  Size := Length(FPivotRules);
  SetLength(FPivotRules, Size + 1);
  FPivotRules[Size].Col := Col;
  FPivotRules[Size].Op := Op;
  FPivotRules[Size].Value := AValue;
end;

procedure TModelQuery.DoWherePivot(const Bool, Col, Op: string; const AValue: TDbValue);
begin
  if Skipping then Exit;
  NeedPivot('WherePivot');
  DoWhere(Bool, FRel.FTable + '.' + Col, Op, AValue);
  if Bool = 'AND' then AddPivotRule(Col, Op, AValue) else FPivotComplex := True;
end;

procedure TModelQuery.DoWherePivotIn(const Col: string; const Values: array of TDbValue; Negate: Boolean);
begin
  if Skipping then Exit;
  NeedPivot('WherePivotIn');
  DoWhereIn('AND', FRel.FTable + '.' + Col, Values, Negate);
  FPivotComplex := True;
end;

procedure TModelQuery.DoWherePivotNull(const Col: string; Negate: Boolean);
begin
  if Skipping then Exit;
  NeedPivot('WherePivotNull');
  DoWhereNull('AND', FRel.FTable + '.' + Col, Negate);
  if Negate then AddPivotRule(Col, '<>', DbNull) else AddPivotRule(Col, '=', DbNull);
end;

procedure TModelQuery.DoOrderByPivot(const Col, Direction: string);
begin
  if Skipping then Exit;
  NeedPivot('OrderByPivot');
  DoOrder(FRel.FTable + '.' + Col, Direction);
end;

procedure TModelQuery.DoWithPivotValue(const Col: string; const AValue: TDbValue);
begin
  if Skipping then Exit;
  DoWherePivot('AND', Col, '=', AValue);
  AddParams(FPivotValues, [Col, AValue]);
end;
