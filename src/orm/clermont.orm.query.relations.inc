{ TModelQuery: relations and pivot filters. Part of Clermont.Orm }

{ ---- link to the related table ---- }

{ This query is the one on the related table. Adds the joins and fixed conditions of the relation and returns the
  expression that must equal the parent key. The Where must already be closed (Enclose). }
function TModelQuery.Bind(R: TRelationDef; Existence: Boolean): string;
var
  D: TDbDialect;
  I: Integer;
  Sub: TModelQuery;
  P: TDbValues;
  Through: string;
  Rule: TRelationRule;
begin
  if R.FWithTrashed and (FTrashed = tmWithout) then FTrashed := tmWith;
  D := FDb.Dialect;
  case R.FKind of
    rkHasOne, rkHasMany, rkBelongsTo: Result := MarkTable + '.' + R.FTargetInfo.Props[R.FChildProp].Quoted;
    rkMorphOne, rkMorphMany:
      begin
        Result := MarkTable + '.' + R.FTargetInfo.Props[R.FChildProp].Quoted;
        DoWhere('AND', S.Table + '.' + R.FMorphType, '=', R.FMorphValue);
      end;
    rkHasOneThrough, rkHasManyThrough:
      begin
        Through := R.FQTable;
        S.Joins := S.Joins + ' INNER JOIN ' + R.FThroughInfo.QTable;
        if Through <> R.FThroughInfo.QTable then S.Joins := S.Joins + ' AS ' + Through;
        S.Joins := S.Joins + ' ON ' + Through + '.' + QuoteName(D, R.FSecondLocalKey) + ' = ' + MarkTable + '.' + QuoteName(D, R.FSecondKey);
        if R.FThroughInfo.FDeleted >= 0 then
          Cond('AND', Through + '.' + R.FThroughInfo.Props[R.FThroughInfo.FDeleted].Quoted + ' IS NULL');
        Result := Through + '.' + QuoteName(D, R.FForeignKey);
      end;
    rkBelongsToMany, rkMorphToMany, rkMorphedByMany:
      begin
        S.Joins := S.Joins + ' INNER JOIN ' + R.FQTable + ' ON ' + MarkTable + '.' +
          R.FTargetInfo.Props[R.FTargetInfo.FKey].Quoted + ' = ' + R.PivotCol(R.FRelatedKey);
        Result := R.PivotCol(R.FForeignKey);
        if R.FMorphValue <> '' then
        begin
          Cond('AND', R.PivotCol(R.FMorphType) + ' = ?');
          Param(R.FMorphValue);
        end;
      end;
  else
    R.Fail('this operation does not apply to MorphTo');
  end;
  for Rule in R.FRules do
    if Rule.Pivot then DoWhere('AND', R.FTable + '.' + Rule.Col, Rule.Op, Rule.Value)
    else DoWhere('AND', S.Table + '.' + Rule.Col, Rule.Op, Rule.Value);

  if R.FOfManySet then
  begin
    if not (R.FKind in [rkHasOne, rkMorphOne]) then R.Fail('LatestOfMany and OfMany apply to HasOne and MorphOne');
    { the chosen row is the first among those of the same parent }
    Sub := TModelQuery.CreateFor(R.FTarget);
    Sub.FTrashed := FTrashed;
    Sub.FIncludes := nil;
    Sub.S.QAlias := D.Quote('fw_of_many');
    Sub.Cond('AND', MarkTable + '.' + R.FTargetInfo.Props[R.FChildProp].Quoted + ' = ' + MarkOuter + '.' + R.FTargetInfo.Props[R.FChildProp].Quoted);
    if R.FKind = rkMorphOne then Sub.DoWhere('AND', R.FMorphType, '=', R.FMorphValue);
    for Rule in R.FRules do Sub.DoWhere('AND', Rule.Col, Rule.Op, Rule.Value);
    if R.FOfMany <> '' then
    begin
      Sub.DoWhereNull('AND', R.FOfMany, True);
      Sub.DoOrder(R.FOfMany, R.FOfManyDesc);
    end;
    Sub.DoOrder(R.FTargetInfo.KeyColumn, R.FOfManyDesc);
    Sub.S.Limit := 1;
    Sub.DoSelect([R.FTargetInfo.KeyColumn], False);
    Cond('AND', MarkTable + '.' + R.FTargetInfo.Props[R.FTargetInfo.FKey].Quoted + ' = (' + Embed(Sub, P) + ')');
    AddParams(S.WhereP, P);
  end;

  if Existence then Exit;
  for I := 0 to High(R.FOrders) do DoOrder(S.Table + '.' + R.FOrders[I].Col, R.FOrders[I].Desc);
end;

{ pivot table columns, to match the parent and for Pivot[...] }
procedure TModelQuery.AddPivotCols(R: TRelationDef);
var
  C: string;
  Done: TStringArray;

  procedure Add(const Col: string);
  begin
    if ListHas(Done, Col) then Exit;
    AddName(Done, Col);
    S.Cols := S.Cols + ', ' + R.PivotCol(Col) + ' AS ' + FDb.Dialect.Quote('pivot_' + Col);
  end;

begin
  if R.FKind in [rkHasOneThrough, rkHasManyThrough] then
  begin
    if S.Cols = '' then S.Cols := DefaultCols;
    S.Cols := S.Cols + ', ' + R.FQTable + '.' + QuoteName(FDb.Dialect, R.FForeignKey) + ' AS ' + FDb.Dialect.Quote(ThroughCol);
    Exit;
  end;
  if not R.HasPivot then Exit;
  if S.Cols = '' then S.Cols := DefaultCols;
  Done := nil;
  Add(R.FForeignKey); { the first one is the one LoadRelated reads }
  Add(R.FRelatedKey);
  for C in R.FPivotCols do Add(C);
end;

{ query linked to one parent: the orders of a customer }
procedure TModelQuery.InitRelation(R: TRelationDef; Parent: TModelBase);
var
  Match: string;
  K: Integer;
begin
  FRel := R;
  FParent := Parent;
  if R.FKind = rkMorphTo then
  begin
    K := R.FParentProp;
    if Parent.IsNullAt(K) then Cond('AND', '0 = 1')
    else DoWhere('AND', FInfo.KeyColumn, '=', Parent.ValueAt(K, True));
    Exit;
  end;
  Match := Bind(R, False);
  { even with S.Joins still empty, MarkTable makes the column come out qualified }
  if Parent.IsNullAt(R.FParentProp) then Cond('AND', '0 = 1')
  else
  begin
    Cond('AND', Match + ' = ?');
    Param(Parent.ValueAt(R.FParentProp, True));
  end;
  FCrossed := R.HasPivot;
end;

{ query of the related records, linked to the outer table: base of Has and WithCount }
function TModelQuery.RelationSub(R: TRelationDef; Constraint: TModelQuery): TModelQuery;
var
  Match: string;
begin
  if Constraint <> nil then
  begin
    if not Constraint.FInfo.Cls.InheritsFrom(R.FTarget) and not R.FTarget.InheritsFrom(Constraint.FInfo.Cls) then
      R.Fail('the constraint is for ' + Constraint.FInfo.Cls.ClassName + ', and the relation is with ' + R.FTarget.ClassName);
    Result := TModelQuery(Constraint.CloneCore);
  end
  else
    Result := TModelQuery.CreateFor(R.FTarget);
  Result.Enclose;
  Match := Result.Bind(R, True);
  { same table as the parent: without another name, it would be compared with itself }
  if Result.S.QTable = S.QTable then Result.S.QAlias := FDb.Dialect.Quote('fw_rel' + IntToStr(Result.FNest + 1));
  Result.Cond('AND', Match + ' = ' + MarkOuter + '.' + FInfo.Props[R.FParentProp].Quoted);
end;

function TModelQuery.EmbedModel(Sub: TModelQuery; const Cols: string; out P: TDbValues): string;
begin
  Sub.S.Order := '';
  Sub.S.OrderP := nil;
  Sub.S.OrderCols := nil;
  Sub.S.Cols := '';
  Sub.S.ColsP := nil;
  Sub.S.Cols := Cols;
  Result := Embed(Sub, P);
  if FNest < Sub.FNest + 1 then FNest := Sub.FNest + 1;
end;

procedure TModelQuery.DoHas(const Bool, Relation: string; Constraint: TModelQuery; const Op: string; Times: Integer);
var
  R: TRelationDef;
  Name, Rest, Sql: string;
  Inner: TModelQuery;
  P: TDbValues;
  Absent: Boolean;
begin
  if Skipping then Exit;
  Name := SplitPath(Relation, Rest);
  R := FInfo.Relation(Name);
  if R.FKind = rkMorphTo then R.Fail('use WhereHasMorph, which takes the types');
  if R.FTargetInfo.Db <> FDb then R.Fail('the models use different connections');
  Absent := (Op = '<') and (Times = 1);
  if Rest <> '' then
  begin
    { "does not have a.b" = there is no a that has b }
    Inner := TModelQuery.CreateFor(R.FTarget);
    if Absent then Inner.DoHas('AND', Rest, Constraint, '>=', 1) else Inner.DoHas('AND', Rest, Constraint, Op, Times);
    if Absent then DoHas(Bool, Name, Inner, '<', 1) else DoHas(Bool, Name, Inner, '>=', 1);
    Exit;
  end;
  Inner := RelationSub(R, Constraint);
  if Absent or ((Op = '>=') and (Times = 1)) then
  begin
    Sql := 'EXISTS (' + EmbedModel(Inner, '1', P) + ')';
    if Absent then Sql := 'NOT ' + Sql;
    Cond(Bool, Sql);
    AddParams(S.WhereP, P);
    Exit;
  end;
  if (Op <> '=') and (Op <> '<') and (Op <> '>') and (Op <> '<=') and (Op <> '>=') and (Op <> '<>') and (Op <> '!=') then
    raise EModel.Create('Invalid operator in Has: ' + Op);
  Inner.S.Limit := -1;
  Cond(Bool, '(' + EmbedModel(Inner, 'COUNT(*)', P) + ') ' + Op + ' ' + IntToStr(Times));
  AddParams(S.WhereP, P);
end;

{ empty query of the model at the end of "a.b.c" }
function RelatedOf(Info: TModelInfo; const Path: string): TModelClass;
var
  R: TRelationDef;
  Rest: string;
begin
  R := Info.Relation(SplitPath(Path, Rest));
  if R.FTarget = nil then R.Fail('use WhereHasMorph, which takes the types');
  if Rest = '' then Result := R.FTarget else Result := RelatedOf(R.FTargetInfo, Rest);
end;

procedure TModelQuery.DoWhereRelation(const Bool, Relation, Col, Op: string; const V: TDbValue; Negate: Boolean);
var
  C: TModelQuery;
begin
  if Skipping then Exit;
  C := TModelQuery.CreateFor(RelatedOf(FInfo, Relation));
  C.DoWhere('AND', Col, Op, V);
  if Negate then DoHas(Bool, Relation, C, '<', 1) else DoHas(Bool, Relation, C, '>=', 1);
end;

{ BelongsTo relation that leads to this class }
function BelongsRelation(Info: TModelInfo; Cls: TClass; const Name: string): TRelationDef;
var
  R: TRelationDef;
begin
  if Name <> '' then
  begin
    Result := Info.Relation(Name);
    if Result.FKind <> rkBelongsTo then Result.Fail('WhereBelongsTo needs a BelongsTo relation');
    Exit;
  end;
  Result := nil;
  for R in Info.Relations do
    if (R.FKind = rkBelongsTo) and Cls.InheritsFrom(R.FTarget) then
    begin
      if Result <> nil then raise EModel.CreateFmt('%s has more than one relation with %s: pass the name', [Info.Cls.ClassName, Cls.ClassName]);
      Result := R;
    end;
  if Result = nil then raise EModel.CreateFmt('%s does not belong to %s', [Info.Cls.ClassName, Cls.ClassName]);
  Result.Resolve;
end;

procedure TModelQuery.DoWhereBelongsTo(const Bool: string; Owner: TModelBase; const Relation: string);
var
  R: TRelationDef;
begin
  if Skipping then Exit;
  if Owner = nil then raise EModel.Create('WhereBelongsTo without the owner');
  R := BelongsRelation(FInfo, Owner.ClassType, Relation);
  DoWhere(Bool, R.FForeignKey, '=', Owner.GetAttribute(R.FLocalKey));
end;

procedure TModelQuery.DoWhereBelongsTo(const Bool: string; Owners: TModelCollection; const Relation: string);
var
  R: TRelationDef;
begin
  if Skipping then Exit;
  R := BelongsRelation(FInfo, Owners.ItemClass, Relation);
  DoWhereIn(Bool, R.FForeignKey, Owners.Pluck(R.FLocalKey), False);
end;

procedure TModelQuery.DoWhereAttachedTo(const Bool: string; Model: TModelBase; const Relation: string);
var
  R: TRelationDef;
  C: TModelQuery;
begin
  if Skipping then Exit;
  if Relation <> '' then R := FInfo.Relation(Relation)
  else
  begin
    for R in FInfo.Relations do
      if R.HasPivot and Model.InheritsFrom(R.FTarget) then Break;
    if (FInfo.Relations = nil) or not R.HasPivot or not Model.InheritsFrom(R.FTarget) then
      raise EModel.CreateFmt('%s has no to-many relation with %s', [FInfo.Cls.ClassName, Model.ClassName]);
  end;
  C := TModelQuery.CreateFor(TModelClass(Model.ClassType));
  C.DoWhereKey(Model.KeyValue);
  DoHas(Bool, R.FName, C, '>=', 1);
end;

procedure TModelQuery.DoHasMorph(const Bool, Relation: string; const Types: array of TModelClass; Constraint: TModelQuery; Negate: Boolean);
var
  R: TRelationDef;
  Cls: TModelClass;
  Other: TModelInfo;
  C: TModelQuery;
  P: TDbValues;
  Sql: string;
begin
  if Skipping then Exit;
  R := FInfo.Relation(Relation);
  if R.FKind <> rkMorphTo then R.Fail('WhereHasMorph needs MorphTo');
  if Length(Types) = 0 then R.Fail('pass the types');
  DoGroup(Bool, False);
  for Cls in Types do
  begin
    Other := InfoOf(Cls);
    if Constraint = nil then C := TModelQuery.CreateFor(Cls)
    else
    begin
      C := TModelQuery(Constraint.CloneCore);
      { the constraint was written for one of the types; the same columns apply to the others }
      C.FInfo := Other;
      C.S.Table := Other.TableName;
      C.S.QTable := Other.QTable;
    end;
    C.Enclose;
    if Other.QTable = S.QTable then C.S.QAlias := FDb.Dialect.Quote('fw_rel' + IntToStr(C.FNest + 1));
    C.Cond('AND', MarkTable + '.' + Other.Props[Other.FKey].Quoted + ' = ' + MarkOuter + '.' + FInfo.Props[R.FParentProp].Quoted);
    DoGroup('OR', False);
    DoWhere('AND', R.FMorphType, '=', MorphNameOf(Cls));
    Sql := 'EXISTS (' + EmbedModel(C, '1', P) + ')';
    if Negate then Sql := 'NOT ' + Sql;
    Cond('AND', Sql);
    AddParams(S.WhereP, P);
    DoEndGroup;
  end;
  DoEndGroup;
end;

procedure TModelQuery.DoMorphedTo(const Bool, Relation: string; Owner: TModelBase; Negate: Boolean);
var
  R: TRelationDef;
begin
  if Skipping then Exit;
  R := FInfo.Relation(Relation);
  if R.FKind <> rkMorphTo then R.Fail('WhereMorphedTo needs MorphTo');
  DoGroup(Bool, Negate);
  DoWhere('AND', R.FMorphType, '=', MorphNameOf(Owner.ClassType));
  DoWhere('AND', R.FMorphId, '=', Owner.KeyValue);
  DoEndGroup;
end;

procedure TModelQuery.DoAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
var
  R: TRelationDef;
  Name, A, Expr: string;
  Inner: TModelQuery;
  P: TDbValues;
begin
  if Skipping then Exit;
  SplitAlias(Relation, Name, A);
  R := FInfo.Relation(Name);
  if R.FKind = rkMorphTo then R.Fail('counting does not apply to MorphTo');
  Inner := RelationSub(R, Constraint);
  if A = '' then
  begin
    A := R.FSnake + '_' + Fn;
    if (Col <> '*') then A := A + '_' + SnakeCase(Copy(Col, LastDelimiter('.', Col) + 1, MaxInt));
  end;
  if S.Cols = '' then S.Cols := DefaultCols;
  if Fn = 'exists' then
  begin
    Expr := 'EXISTS (' + EmbedModel(Inner, '1', P) + ')';
    AddName(FBools, A);
  end
  else
  begin
    Inner.S.Limit := -1;
    if Col = '*' then Expr := '*'
    else
    begin
      Expr := Inner.OwnColumn(Col);
      if Expr = '' then Expr := Inner.Q(Col) else Expr := MarkTable + '.' + Copy(Expr, 2, MaxInt);
    end;
    Expr := '(' + EmbedModel(Inner, UpperCase(Fn) + '(' + Expr + ')', P) + ')';
  end;
  S.Cols := S.Cols + ', ' + Expr + ' AS ' + QuoteName(FDb.Dialect, A);
  AddParams(S.ColsP, P);
end;

procedure TModelQuery.DoCounts(const Relations: array of string);
var
  N: string;
begin
  if Skipping then Exit;
  for N in Relations do DoAggregate(N, '*', 'count', nil);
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

procedure TModelQuery.AddPivotRule(const Col, Op: string; const V: TDbValue);
var
  N: Integer;
begin
  N := Length(FPivotRules);
  SetLength(FPivotRules, N + 1);
  FPivotRules[N].Col := Col;
  FPivotRules[N].Op := Op;
  FPivotRules[N].Value := V;
end;

procedure TModelQuery.DoWherePivot(const Bool, Col, Op: string; const V: TDbValue);
begin
  if Skipping then Exit;
  NeedPivot('WherePivot');
  DoWhere(Bool, FRel.FTable + '.' + Col, Op, V);
  if Bool = 'AND' then AddPivotRule(Col, Op, V) else FPivotComplex := True;
end;

procedure TModelQuery.DoWherePivotIn(const Col: string; const V: array of TDbValue; Negate: Boolean);
begin
  if Skipping then Exit;
  NeedPivot('WherePivotIn');
  DoWhereIn('AND', FRel.FTable + '.' + Col, V, Negate);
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

procedure TModelQuery.DoWithPivotValue(const Col: string; const V: TDbValue);
begin
  if Skipping then Exit;
  DoWherePivot('AND', Col, '=', V);
  AddParams(FPivotValues, [Col, V]);
end;
