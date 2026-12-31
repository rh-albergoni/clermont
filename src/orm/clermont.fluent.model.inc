{ Chainable methods that only exist with a model. See clermont.fluent.inc. }
{$ifdef FLUENT_DECL}
    QFN WithTrashed: QSELF;
    QFN OnlyTrashed: QSELF;
    QFN WithoutTrashed: QSELF;
    QFN WithoutGlobalScope(const Name: string): QSELF;
    QFN WithoutGlobalScopes: QSELF;
    { loads without N+1: 'orders', 'orders.items', 'orders:id,total' }
    QFN Include(const Relation: string): QSELF;
    QFN Include(const Relations: array of string): QSELF;
    { only the ones that match: Include('orders', TOrder.Where('paid', True).OrderBy('id')) }
    QFN Include(const Relation: string; Constraint: TModelQuery): QSELF;
    QFN IncludeOnly(const Relations: array of string): QSELF;
    { removes it from the default list (Model.Include) }
    QFN Without(const Relation: string): QSELF;
    QFN IncludeWhereHas(const Relation: string; Constraint: TModelQuery): QSELF;
    { orders_count column; 'orders as total' changes the name }
    QFN WithCount(const Relation: string): QSELF;
    QFN WithCount(const Relations: array of string): QSELF;
    QFN WithCount(const Relation: string; Constraint: TModelQuery): QSELF;
    QFN WithSum(const Relation, Col: string): QSELF;
    QFN WithSum(const Relation, Col: string; Constraint: TModelQuery): QSELF;
    QFN WithAvg(const Relation, Col: string): QSELF;
    QFN WithAvg(const Relation, Col: string; Constraint: TModelQuery): QSELF;
    QFN WithMin(const Relation, Col: string): QSELF;
    QFN WithMin(const Relation, Col: string; Constraint: TModelQuery): QSELF;
    QFN WithMax(const Relation, Col: string): QSELF;
    QFN WithMax(const Relation, Col: string; Constraint: TModelQuery): QSELF;
    QFN WithExists(const Relation: string): QSELF;
    QFN WithExists(const Relation: string; Constraint: TModelQuery): QSELF;
    QFN Has(const Relation: string): QSELF;
    QFN Has(const Relation, Op: string; Times: Integer): QSELF;
    QFN DoesntHave(const Relation: string): QSELF;
    { WhereHas('orders', TOrder.Where('total', '>', 100)) }
    QFN WhereHas(const Relation: string; Constraint: TModelQuery = nil): QSELF;
    QFN WhereHas(const Relation: string; Constraint: TModelQuery; const Op: string; Times: Integer): QSELF;
    QFN WhereDoesntHave(const Relation: string; Constraint: TModelQuery = nil): QSELF;
    QFN WhereRelation(const Relation, Col: string; const AValue: TDbValue): QSELF;
    QFN WhereRelation(const Relation, Col, Op: string; const AValue: TDbValue): QSELF;
    QFN WhereDoesntHaveRelation(const Relation, Col, Op: string; const AValue: TDbValue): QSELF;
    QFN WhereBelongsTo(Owner: TModelBase; const Relation: string = ''): QSELF;
    QFN WhereBelongsTo(Owners: TModelCollection; const Relation: string = ''): QSELF;
    QFN WhereAttachedTo(Model: TModelBase; const Relation: string = ''): QSELF;
    { Constraint applies to all the listed types }
    QFN WhereHasMorph(const Relation: string; const Types: array of TModelClass; Constraint: TModelQuery = nil): QSELF;
    QFN WhereDoesntHaveMorph(const Relation: string; const Types: array of TModelClass; Constraint: TModelQuery = nil): QSELF;
    QFN WhereMorphedTo(const Relation: string; Owner: TModelBase): QSELF;
    QFN WhereNotMorphedTo(const Relation: string; Owner: TModelBase): QSELF;
    QFN OrHas(const Relation: string): QSELF;
    QFN OrHas(const Relation, Op: string; Times: Integer): QSELF;
    QFN OrDoesntHave(const Relation: string): QSELF;
    QFN OrWhereHas(const Relation: string; Constraint: TModelQuery = nil): QSELF;
    QFN OrWhereHas(const Relation: string; Constraint: TModelQuery; const Op: string; Times: Integer): QSELF;
    QFN OrWhereDoesntHave(const Relation: string; Constraint: TModelQuery = nil): QSELF;
    QFN OrWhereRelation(const Relation, Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereRelation(const Relation, Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereDoesntHaveRelation(const Relation, Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereBelongsTo(Owner: TModelBase; const Relation: string = ''): QSELF;
    QFN OrWhereBelongsTo(Owners: TModelCollection; const Relation: string = ''): QSELF;
    QFN OrWhereAttachedTo(Model: TModelBase; const Relation: string = ''): QSELF;
    QFN OrWhereHasMorph(const Relation: string; const Types: array of TModelClass; Constraint: TModelQuery = nil): QSELF;
    QFN OrWhereDoesntHaveMorph(const Relation: string; const Types: array of TModelClass; Constraint: TModelQuery = nil): QSELF;
    QFN OrWhereMorphedTo(const Relation: string; Owner: TModelBase): QSELF;
    QFN OrWhereNotMorphedTo(const Relation: string; Owner: TModelBase): QSELF;
    QFN WhereKey(const Key: TDbValue): QSELF;
    QFN WhereKey(const Keys: array of TDbValue): QSELF;
    QFN WhereKeyNot(const Keys: array of TDbValue): QSELF;
    { filters by these values and uses them in New/Make of this query }
    QFN WithAttributes(const Pairs: array of TDbValue; AsConditions: Boolean = True): QSELF;
{$else}
QFN QCLS.WithTrashed: QSELF;
begin
  Result := QNEW;
  Result.DoTrashed(tmWith);
end;

QFN QCLS.OnlyTrashed: QSELF;
begin
  Result := QNEW;
  Result.DoTrashed(tmOnly);
end;

QFN QCLS.WithoutTrashed: QSELF;
begin
  Result := QNEW;
  Result.DoTrashed(tmWithout);
end;

QFN QCLS.WithoutGlobalScope(const Name: string): QSELF;
begin
  Result := QNEW;
  Result.DoWithoutScope(Name);
end;

QFN QCLS.WithoutGlobalScopes: QSELF;
begin
  Result := QNEW;
  Result.DoWithoutScope('*');
end;

QFN QCLS.Include(const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoInclude(Relation, nil);
end;

QFN QCLS.Include(const Relations: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoInclude(Relations);
end;

QFN QCLS.Include(const Relation: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoInclude(Relation, Constraint);
end;

QFN QCLS.IncludeOnly(const Relations: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoIncludeOnly(Relations);
end;

QFN QCLS.Without(const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoWithout(Relation);
end;

QFN QCLS.IncludeWhereHas(const Relation: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoIncludeWhereHas(Relation, Constraint);
end;

QFN QCLS.WithCount(const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, '*', 'count', nil);
end;

QFN QCLS.WithCount(const Relations: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoCounts(Relations);
end;

QFN QCLS.WithCount(const Relation: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, '*', 'count', Constraint);
end;

QFN QCLS.WithSum(const Relation, Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, Col, 'sum', nil);
end;

QFN QCLS.WithSum(const Relation, Col: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, Col, 'sum', Constraint);
end;

QFN QCLS.WithAvg(const Relation, Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, Col, 'avg', nil);
end;

QFN QCLS.WithAvg(const Relation, Col: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, Col, 'avg', Constraint);
end;

QFN QCLS.WithMin(const Relation, Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, Col, 'min', nil);
end;

QFN QCLS.WithMin(const Relation, Col: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, Col, 'min', Constraint);
end;

QFN QCLS.WithMax(const Relation, Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, Col, 'max', nil);
end;

QFN QCLS.WithMax(const Relation, Col: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, Col, 'max', Constraint);
end;

QFN QCLS.WithExists(const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, '*', 'exists', nil);
end;

QFN QCLS.WithExists(const Relation: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoAggregate(Relation, '*', 'exists', Constraint);
end;

QFN QCLS.Has(const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoHas('AND', Relation, nil, '>=', 1);
end;

QFN QCLS.Has(const Relation, Op: string; Times: Integer): QSELF;
begin
  Result := QNEW;
  Result.DoHas('AND', Relation, nil, Op, Times);
end;

QFN QCLS.DoesntHave(const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoHas('AND', Relation, nil, '<', 1);
end;

QFN QCLS.WhereHas(const Relation: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoHas('AND', Relation, Constraint, '>=', 1);
end;

QFN QCLS.WhereHas(const Relation: string; Constraint: TModelQuery; const Op: string; Times: Integer): QSELF;
begin
  Result := QNEW;
  Result.DoHas('AND', Relation, Constraint, Op, Times);
end;

QFN QCLS.WhereDoesntHave(const Relation: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoHas('AND', Relation, Constraint, '<', 1);
end;

QFN QCLS.WhereRelation(const Relation, Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereRelation('AND', Relation, Col, '=', AValue, False);
end;

QFN QCLS.WhereRelation(const Relation, Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereRelation('AND', Relation, Col, Op, AValue, False);
end;

QFN QCLS.WhereDoesntHaveRelation(const Relation, Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereRelation('AND', Relation, Col, Op, AValue, True);
end;

QFN QCLS.WhereBelongsTo(Owner: TModelBase; const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereBelongsTo('AND', Owner, Relation);
end;

QFN QCLS.WhereBelongsTo(Owners: TModelCollection; const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereBelongsTo('AND', Owners, Relation);
end;

QFN QCLS.WhereAttachedTo(Model: TModelBase; const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereAttachedTo('AND', Model, Relation);
end;

QFN QCLS.WhereHasMorph(const Relation: string; const Types: array of TModelClass; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoHasMorph('AND', Relation, Types, Constraint, False);
end;

QFN QCLS.WhereDoesntHaveMorph(const Relation: string; const Types: array of TModelClass; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoHasMorph('AND', Relation, Types, Constraint, True);
end;

QFN QCLS.WhereMorphedTo(const Relation: string; Owner: TModelBase): QSELF;
begin
  Result := QNEW;
  Result.DoMorphedTo('AND', Relation, Owner, False);
end;

QFN QCLS.WhereNotMorphedTo(const Relation: string; Owner: TModelBase): QSELF;
begin
  Result := QNEW;
  Result.DoMorphedTo('AND', Relation, Owner, True);
end;

QFN QCLS.OrHas(const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoHas('OR', Relation, nil, '>=', 1);
end;

QFN QCLS.OrHas(const Relation, Op: string; Times: Integer): QSELF;
begin
  Result := QNEW;
  Result.DoHas('OR', Relation, nil, Op, Times);
end;

QFN QCLS.OrDoesntHave(const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoHas('OR', Relation, nil, '<', 1);
end;

QFN QCLS.OrWhereHas(const Relation: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoHas('OR', Relation, Constraint, '>=', 1);
end;

QFN QCLS.OrWhereHas(const Relation: string; Constraint: TModelQuery; const Op: string; Times: Integer): QSELF;
begin
  Result := QNEW;
  Result.DoHas('OR', Relation, Constraint, Op, Times);
end;

QFN QCLS.OrWhereDoesntHave(const Relation: string; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoHas('OR', Relation, Constraint, '<', 1);
end;

QFN QCLS.OrWhereRelation(const Relation, Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereRelation('OR', Relation, Col, '=', AValue, False);
end;

QFN QCLS.OrWhereRelation(const Relation, Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereRelation('OR', Relation, Col, Op, AValue, False);
end;

QFN QCLS.OrWhereDoesntHaveRelation(const Relation, Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereRelation('OR', Relation, Col, Op, AValue, True);
end;

QFN QCLS.OrWhereBelongsTo(Owner: TModelBase; const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereBelongsTo('OR', Owner, Relation);
end;

QFN QCLS.OrWhereBelongsTo(Owners: TModelCollection; const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereBelongsTo('OR', Owners, Relation);
end;

QFN QCLS.OrWhereAttachedTo(Model: TModelBase; const Relation: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereAttachedTo('OR', Model, Relation);
end;

QFN QCLS.OrWhereHasMorph(const Relation: string; const Types: array of TModelClass; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoHasMorph('OR', Relation, Types, Constraint, False);
end;

QFN QCLS.OrWhereDoesntHaveMorph(const Relation: string; const Types: array of TModelClass; Constraint: TModelQuery): QSELF;
begin
  Result := QNEW;
  Result.DoHasMorph('OR', Relation, Types, Constraint, True);
end;

QFN QCLS.OrWhereMorphedTo(const Relation: string; Owner: TModelBase): QSELF;
begin
  Result := QNEW;
  Result.DoMorphedTo('OR', Relation, Owner, False);
end;

QFN QCLS.OrWhereNotMorphedTo(const Relation: string; Owner: TModelBase): QSELF;
begin
  Result := QNEW;
  Result.DoMorphedTo('OR', Relation, Owner, True);
end;

QFN QCLS.WhereKey(const Key: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereKey(Key);
end;

QFN QCLS.WhereKey(const Keys: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereKeys(Keys, False);
end;

QFN QCLS.WhereKeyNot(const Keys: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereKeys(Keys, True);
end;

QFN QCLS.WithAttributes(const Pairs: array of TDbValue; AsConditions: Boolean): QSELF;
begin
  Result := QNEW;
  Result.DoWithAttributes(Pairs, AsConditions);
end;

{$endif}
