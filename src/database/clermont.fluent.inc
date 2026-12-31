{ Chainable methods of the query builder. Included by Clermont.Query (TBuilder) and Clermont.Orm
  (TQuery<T> and, as class methods, TModel<T>). The including unit defines:
    QFN = function or class function   QCLS = class   QSELF = returned type   QNEW = query used }
{$ifdef FLUENT_DECL}
    { Where('active', True)  Where('age', '>', 18)  Where('x', nil) = IS NULL }
    QFN Where(const Col: string; const AValue: TDbValue): QSELF;
    QFN Where(const Col, Op: string; const AValue: TDbValue): QSELF;
    { column compared with the result of a subquery }
    QFN Where(const Col, Op: string; Sub: TQueryCore): QSELF;
    { result of a subquery compared with a value }
    QFN Where(Sub: TQueryCore; const Op: string; const AValue: TDbValue): QSELF;
    { Where(['uf', 'SP', 'active', True]) }
    QFN Where(const Pairs: array of TDbValue): QSELF;
    QFN WhereNot(const Col: string; const AValue: TDbValue): QSELF;
    QFN WhereNot(const Col, Op: string; const AValue: TDbValue): QSELF;
    { any / all / none of the columns }
    QFN WhereAny(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
    QFN WhereAll(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
    QFN WhereNone(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
    QFN WhereIn(const Col: string; const Values: array of TDbValue): QSELF;
    QFN WhereIn(const Col: string; Sub: TQueryCore): QSELF;
    { JSON array from the request }
    QFN WhereIn(const Col: string; List: TJson): QSELF;
    QFN WhereNotIn(const Col: string; const Values: array of TDbValue): QSELF;
    QFN WhereNotIn(const Col: string; Sub: TQueryCore): QSELF;
    QFN WhereNotIn(const Col: string; List: TJson): QSELF;
    QFN WhereNull(const Col: string): QSELF;
    QFN WhereNotNull(const Col: string): QSELF;
    QFN WhereBetween(const Col: string; const Lowest, Highest: TDbValue): QSELF;
    QFN WhereBetween(const Col: string; const Range: array of TDbValue): QSELF;
    QFN WhereBetweenColumns(const Col: string; const Range: array of string): QSELF;
    QFN WhereNotBetween(const Col: string; const Lowest, Highest: TDbValue): QSELF;
    QFN WhereNotBetween(const Col: string; const Range: array of TDbValue): QSELF;
    QFN WhereNotBetweenColumns(const Col: string; const Range: array of string): QSELF;
    QFN WhereValueBetween(const AValue: TDbValue; const Range: array of string): QSELF;
    QFN WhereValueNotBetween(const AValue: TDbValue; const Range: array of string): QSELF;
    QFN WhereNullSafeEquals(const Col: string; const AValue: TDbValue): QSELF;
    QFN WhereDate(const Col: string; const AValue: TDbValue): QSELF;
    QFN WhereDate(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN WhereTime(const Col: string; const AValue: TDbValue): QSELF;
    QFN WhereTime(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN WhereDay(const Col: string; const AValue: TDbValue): QSELF;
    QFN WhereDay(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN WhereMonth(const Col: string; const AValue: TDbValue): QSELF;
    QFN WhereMonth(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN WhereYear(const Col: string; const AValue: TDbValue): QSELF;
    QFN WhereYear(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN WherePast(const Col: string): QSELF;
    QFN WhereFuture(const Col: string): QSELF;
    QFN WhereNowOrPast(const Col: string): QSELF;
    QFN WhereNowOrFuture(const Col: string): QSELF;
    QFN WhereToday(const Col: string): QSELF;
    QFN WhereBeforeToday(const Col: string): QSELF;
    QFN WhereAfterToday(const Col: string): QSELF;
    QFN WhereTodayOrBefore(const Col: string): QSELF;
    QFN WhereTodayOrAfter(const Col: string): QSELF;
    QFN WhereColumn(const Left, Right: string): QSELF;
    QFN WhereColumn(const Left, Op, Right: string): QSELF;
    { WhereExists(Db.Table('orders').WhereColumn('orders.customer_id', 'customers.id')) }
    QFN WhereExists(Sub: TQueryCore): QSELF;
    QFN WhereNotExists(Sub: TQueryCore): QSELF;
    QFN WhereLike(const Col, Text: string; CaseSensitive: Boolean = False): QSELF;
    QFN WhereNotLike(const Col, Text: string; CaseSensitive: Boolean = False): QSELF;
    { contains the text; % and _ typed by the user count as plain text }
    QFN WhereContains(const Col, Text: string): QSELF;
    QFN WhereJsonContains(const Col: string; const AValue: TDbValue): QSELF;
    QFN WhereJsonContains(const Col: string; const Values: array of TDbValue): QSELF;
    QFN WhereJsonDoesntContain(const Col: string; const AValue: TDbValue): QSELF;
    QFN WhereJsonDoesntContain(const Col: string; const Values: array of TDbValue): QSELF;
    QFN WhereJsonContainsKey(const Col: string): QSELF;
    QFN WhereJsonDoesntContainKey(const Col: string): QSELF;
    QFN WhereJsonLength(const Col: string; const AValue: TDbValue): QSELF;
    QFN WhereJsonLength(const Col, Op: string; const AValue: TDbValue): QSELF;
    { Mode: '' or 'boolean' }
    QFN WhereFullText(const Cols: array of string; const Text: string; const Mode: string = ''): QSELF;
    { SQL pasted as is: never concatenate data into it, use ? }
    QFN WhereRaw(const Sql: string): QSELF;
    QFN WhereRaw(const Sql: string; const Values: array of TDbValue): QSELF;
    { parentheses, instead of a closure: .WhereGroup.Where(...).OrWhere(...).EndGroup }
    QFN WhereGroup: QSELF;
    QFN WhereNotGroup: QSELF;
    QFN OrWhere(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhere(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhere(const Col, Op: string; Sub: TQueryCore): QSELF;
    QFN OrWhere(Sub: TQueryCore; const Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhere(const Pairs: array of TDbValue): QSELF;
    QFN OrWhereNot(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereNot(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereAny(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereAll(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereNone(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereIn(const Col: string; const Values: array of TDbValue): QSELF;
    QFN OrWhereIn(const Col: string; Sub: TQueryCore): QSELF;
    QFN OrWhereIn(const Col: string; List: TJson): QSELF;
    QFN OrWhereNotIn(const Col: string; const Values: array of TDbValue): QSELF;
    QFN OrWhereNotIn(const Col: string; Sub: TQueryCore): QSELF;
    QFN OrWhereNotIn(const Col: string; List: TJson): QSELF;
    QFN OrWhereNull(const Col: string): QSELF;
    QFN OrWhereNotNull(const Col: string): QSELF;
    QFN OrWhereBetween(const Col: string; const Lowest, Highest: TDbValue): QSELF;
    QFN OrWhereBetween(const Col: string; const Range: array of TDbValue): QSELF;
    QFN OrWhereBetweenColumns(const Col: string; const Range: array of string): QSELF;
    QFN OrWhereNotBetween(const Col: string; const Lowest, Highest: TDbValue): QSELF;
    QFN OrWhereNotBetween(const Col: string; const Range: array of TDbValue): QSELF;
    QFN OrWhereNotBetweenColumns(const Col: string; const Range: array of string): QSELF;
    QFN OrWhereValueBetween(const AValue: TDbValue; const Range: array of string): QSELF;
    QFN OrWhereValueNotBetween(const AValue: TDbValue; const Range: array of string): QSELF;
    QFN OrWhereNullSafeEquals(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereDate(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereDate(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereTime(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereTime(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereDay(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereDay(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereMonth(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereMonth(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereYear(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereYear(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrWherePast(const Col: string): QSELF;
    QFN OrWhereFuture(const Col: string): QSELF;
    QFN OrWhereNowOrPast(const Col: string): QSELF;
    QFN OrWhereNowOrFuture(const Col: string): QSELF;
    QFN OrWhereToday(const Col: string): QSELF;
    QFN OrWhereBeforeToday(const Col: string): QSELF;
    QFN OrWhereAfterToday(const Col: string): QSELF;
    QFN OrWhereTodayOrBefore(const Col: string): QSELF;
    QFN OrWhereTodayOrAfter(const Col: string): QSELF;
    QFN OrWhereColumn(const Left, Right: string): QSELF;
    QFN OrWhereColumn(const Left, Op, Right: string): QSELF;
    QFN OrWhereExists(Sub: TQueryCore): QSELF;
    QFN OrWhereNotExists(Sub: TQueryCore): QSELF;
    QFN OrWhereLike(const Col, Text: string; CaseSensitive: Boolean = False): QSELF;
    QFN OrWhereNotLike(const Col, Text: string; CaseSensitive: Boolean = False): QSELF;
    QFN OrWhereContains(const Col, Text: string): QSELF;
    QFN OrWhereJsonContains(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereJsonContains(const Col: string; const Values: array of TDbValue): QSELF;
    QFN OrWhereJsonDoesntContain(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereJsonDoesntContain(const Col: string; const Values: array of TDbValue): QSELF;
    QFN OrWhereJsonContainsKey(const Col: string): QSELF;
    QFN OrWhereJsonDoesntContainKey(const Col: string): QSELF;
    QFN OrWhereJsonLength(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrWhereJsonLength(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrWhereFullText(const Cols: array of string; const Text: string; const Mode: string = ''): QSELF;
    QFN OrWhereRaw(const Sql: string): QSELF;
    QFN OrWhereRaw(const Sql: string; const Values: array of TDbValue): QSELF;
    QFN OrWhereGroup: QSELF;
    QFN OrWhereNotGroup: QSELF;
    QFN EndGroup: QSELF;
    { applies the next method (or whole group) only if the condition is true: .When(Search <> '').WhereContains(...) }
    QFN When(Condition: Boolean): QSELF;
    QFN Unless(Condition: Boolean): QSELF;
    { 'name', 'table.column', 'column as alias', 'table.*' }
    QFN Select(const Cols: array of string): QSELF;
    QFN AddSelect(const Cols: array of string): QSELF;
    QFN SelectRaw(const Sql: string): QSELF;
    QFN SelectRaw(const Sql: string; const Values: array of TDbValue): QSELF;
    QFN SelectSub(Sub: TQueryCore; const Alias_: string): QSELF;
    QFN Distinct: QSELF;
    QFN Join(const Table, Left, Right: string): QSELF;
    QFN Join(const Table, Left, Op, Right: string): QSELF;
    { several conditions: Join('contacts', JoinOn('a.id', 'b.id').Where('b.active', True)) }
    QFN Join(const Table: string; On_: TJoinClause): QSELF;
    QFN JoinSub(Sub: TQueryCore; const Alias_, Left, Right: string): QSELF;
    QFN JoinSub(Sub: TQueryCore; const Alias_, Left, Op, Right: string): QSELF;
    QFN JoinSub(Sub: TQueryCore; const Alias_: string; On_: TJoinClause): QSELF;
    QFN LeftJoin(const Table, Left, Right: string): QSELF;
    QFN LeftJoin(const Table, Left, Op, Right: string): QSELF;
    QFN LeftJoin(const Table: string; On_: TJoinClause): QSELF;
    QFN LeftJoinSub(Sub: TQueryCore; const Alias_, Left, Right: string): QSELF;
    QFN LeftJoinSub(Sub: TQueryCore; const Alias_, Left, Op, Right: string): QSELF;
    QFN LeftJoinSub(Sub: TQueryCore; const Alias_: string; On_: TJoinClause): QSELF;
    QFN RightJoin(const Table, Left, Right: string): QSELF;
    QFN RightJoin(const Table, Left, Op, Right: string): QSELF;
    QFN RightJoin(const Table: string; On_: TJoinClause): QSELF;
    QFN RightJoinSub(Sub: TQueryCore; const Alias_, Left, Right: string): QSELF;
    QFN RightJoinSub(Sub: TQueryCore; const Alias_, Left, Op, Right: string): QSELF;
    QFN RightJoinSub(Sub: TQueryCore; const Alias_: string; On_: TJoinClause): QSELF;
    QFN CrossJoin(const Table: string): QSELF;
    QFN JoinLateral(Sub: TQueryCore; const Alias_: string): QSELF;
    QFN LeftJoinLateral(Sub: TQueryCore; const Alias_: string): QSELF;
    QFN Union(Other: TQueryCore): QSELF;
    QFN UnionAll(Other: TQueryCore): QSELF;
    QFN OrderBy(const Col: string): QSELF;
    { 'asc' or 'desc' }
    QFN OrderBy(const Col, Direction: string): QSELF;
    QFN OrderByDesc(const Col: string): QSELF;
    QFN OrderBy(Sub: TQueryCore): QSELF;
    QFN OrderByDesc(Sub: TQueryCore): QSELF;
    QFN OrderByRaw(const Sql: string): QSELF;
    QFN OrderByRaw(const Sql: string; const Values: array of TDbValue): QSELF;
    { by created_at, or by the given column }
    QFN Latest(const Col: string = ''): QSELF;
    QFN Oldest(const Col: string = ''): QSELF;
    QFN InRandomOrder(Seed: Int64 = 0): QSELF;
    QFN InOrderOf(const Col: string; const Values: array of TDbValue): QSELF;
    QFN Reorder: QSELF;
    QFN Reorder(const Col: string; const Direction: string = 'asc'): QSELF;
    QFN ReorderDesc(const Col: string): QSELF;
    QFN GroupBy(const Cols: array of string): QSELF;
    QFN GroupByRaw(const Sql: string): QSELF;
    QFN GroupByRaw(const Sql: string; const Values: array of TDbValue): QSELF;
    QFN Having(const Col: string; const AValue: TDbValue): QSELF;
    QFN Having(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN HavingRaw(const Sql: string): QSELF;
    QFN HavingRaw(const Sql: string; const Values: array of TDbValue): QSELF;
    QFN HavingBetween(const Col: string; const Lowest, Highest: TDbValue): QSELF;
    QFN HavingNull(const Col: string): QSELF;
    QFN HavingNotNull(const Col: string): QSELF;
    QFN OrHaving(const Col: string; const AValue: TDbValue): QSELF;
    QFN OrHaving(const Col, Op: string; const AValue: TDbValue): QSELF;
    QFN OrHavingRaw(const Sql: string): QSELF;
    QFN OrHavingRaw(const Sql: string; const Values: array of TDbValue): QSELF;
    QFN OrHavingBetween(const Col: string; const Left, Right: TDbValue): QSELF;
    QFN OrHavingNull(const Col: string): QSELF;
    QFN OrHavingNotNull(const Col: string): QSELF;
    QFN Limit(Number: Int64): QSELF;
    QFN Take(Number: Int64): QSELF;
    QFN Offset(Number: Int64): QSELF;
    QFN Skip(Number: Int64): QSELF;
    QFN ForPage(Page: Int64; PerPage: Integer = 15): QSELF;
    { only inside a transaction }
    QFN LockForUpdate: QSELF;
    QFN SharedLock: QSELF;
    { allows Update/Delete on the whole table }
    QFN AllRows: QSELF;
{$else}
QFN QCLS.Where(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhere('AND', Col, '=', AValue);
end;

QFN QCLS.Where(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhere('AND', Col, Op, AValue);
end;

QFN QCLS.Where(const Col, Op: string; Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoWhereSub('AND', Col, Op, Sub);
end;

QFN QCLS.Where(Sub: TQueryCore; const Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoSubWhere('AND', Sub, Op, AValue);
end;

QFN QCLS.Where(const Pairs: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWherePairs('AND', Pairs);
end;

QFN QCLS.WhereNot(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNot('AND', Col, '=', AValue);
end;

QFN QCLS.WhereNot(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNot('AND', Col, Op, AValue);
end;

QFN QCLS.WhereAny(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereMany('AND', Cols, Op, AValue, 'OR', False);
end;

QFN QCLS.WhereAll(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereMany('AND', Cols, Op, AValue, 'AND', False);
end;

QFN QCLS.WhereNone(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereMany('AND', Cols, Op, AValue, 'OR', True);
end;

QFN QCLS.WhereIn(const Col: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereIn('AND', Col, Values, False);
end;

QFN QCLS.WhereIn(const Col: string; Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoWhereInSub('AND', Col, Sub, False);
end;

QFN QCLS.WhereIn(const Col: string; List: TJson): QSELF;
begin
  Result := QNEW;
  Result.DoWhereInJson('AND', Col, List, False);
end;

QFN QCLS.WhereNotIn(const Col: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereIn('AND', Col, Values, True);
end;

QFN QCLS.WhereNotIn(const Col: string; Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoWhereInSub('AND', Col, Sub, True);
end;

QFN QCLS.WhereNotIn(const Col: string; List: TJson): QSELF;
begin
  Result := QNEW;
  Result.DoWhereInJson('AND', Col, List, True);
end;

QFN QCLS.WhereNull(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNull('AND', Col, False);
end;

QFN QCLS.WhereNotNull(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNull('AND', Col, True);
end;

QFN QCLS.WhereBetween(const Col: string; const Lowest, Highest: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoBetween('AND', Col, Lowest, Highest, False);
end;

QFN QCLS.WhereBetween(const Col: string; const Range: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoBetween('AND', Col, Range, False);
end;

QFN QCLS.WhereBetweenColumns(const Col: string; const Range: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoBetweenColumns('AND', Col, Range, False);
end;

QFN QCLS.WhereNotBetween(const Col: string; const Lowest, Highest: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoBetween('AND', Col, Lowest, Highest, True);
end;

QFN QCLS.WhereNotBetween(const Col: string; const Range: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoBetween('AND', Col, Range, True);
end;

QFN QCLS.WhereNotBetweenColumns(const Col: string; const Range: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoBetweenColumns('AND', Col, Range, True);
end;

QFN QCLS.WhereValueBetween(const AValue: TDbValue; const Range: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoValueBetween('AND', AValue, Range, False);
end;

QFN QCLS.WhereValueNotBetween(const AValue: TDbValue; const Range: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoValueBetween('AND', AValue, Range, True);
end;

QFN QCLS.WhereNullSafeEquals(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoNullSafe('AND', Col, AValue);
end;

QFN QCLS.WhereDate(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('AND', dpDate, Col, '=', AValue);
end;

QFN QCLS.WhereDate(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('AND', dpDate, Col, Op, AValue);
end;

QFN QCLS.WhereTime(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('AND', dpTime, Col, '=', AValue);
end;

QFN QCLS.WhereTime(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('AND', dpTime, Col, Op, AValue);
end;

QFN QCLS.WhereDay(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('AND', dpDay, Col, '=', AValue);
end;

QFN QCLS.WhereDay(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('AND', dpDay, Col, Op, AValue);
end;

QFN QCLS.WhereMonth(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('AND', dpMonth, Col, '=', AValue);
end;

QFN QCLS.WhereMonth(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('AND', dpMonth, Col, Op, AValue);
end;

QFN QCLS.WhereYear(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('AND', dpYear, Col, '=', AValue);
end;

QFN QCLS.WhereYear(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('AND', dpYear, Col, Op, AValue);
end;

QFN QCLS.WherePast(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNow('AND', Col, '<');
end;

QFN QCLS.WhereFuture(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNow('AND', Col, '>');
end;

QFN QCLS.WhereNowOrPast(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNow('AND', Col, '<=');
end;

QFN QCLS.WhereNowOrFuture(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNow('AND', Col, '>=');
end;

QFN QCLS.WhereToday(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereToday('AND', Col, '=');
end;

QFN QCLS.WhereBeforeToday(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereToday('AND', Col, '<');
end;

QFN QCLS.WhereAfterToday(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereToday('AND', Col, '>');
end;

QFN QCLS.WhereTodayOrBefore(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereToday('AND', Col, '<=');
end;

QFN QCLS.WhereTodayOrAfter(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereToday('AND', Col, '>=');
end;

QFN QCLS.WhereColumn(const Left, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereColumn('AND', Left, '=', Right);
end;

QFN QCLS.WhereColumn(const Left, Op, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereColumn('AND', Left, Op, Right);
end;

QFN QCLS.WhereExists(Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoExists('AND', Sub, False);
end;

QFN QCLS.WhereNotExists(Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoExists('AND', Sub, True);
end;

QFN QCLS.WhereLike(const Col, Text: string; CaseSensitive: Boolean): QSELF;
begin
  Result := QNEW;
  Result.DoLike('AND', Col, Text, False, CaseSensitive);
end;

QFN QCLS.WhereNotLike(const Col, Text: string; CaseSensitive: Boolean): QSELF;
begin
  Result := QNEW;
  Result.DoLike('AND', Col, Text, True, CaseSensitive);
end;

QFN QCLS.WhereContains(const Col, Text: string): QSELF;
begin
  Result := QNEW;
  Result.DoContains('AND', Col, Text);
end;

QFN QCLS.WhereJsonContains(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonContains('AND', Col, AValue, False);
end;

QFN QCLS.WhereJsonContains(const Col: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonContains('AND', Col, Values, False);
end;

QFN QCLS.WhereJsonDoesntContain(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonContains('AND', Col, AValue, True);
end;

QFN QCLS.WhereJsonDoesntContain(const Col: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonContains('AND', Col, Values, True);
end;

QFN QCLS.WhereJsonContainsKey(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoJsonKey('AND', Col, False);
end;

QFN QCLS.WhereJsonDoesntContainKey(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoJsonKey('AND', Col, True);
end;

QFN QCLS.WhereJsonLength(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonLength('AND', Col, '=', AValue);
end;

QFN QCLS.WhereJsonLength(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonLength('AND', Col, Op, AValue);
end;

QFN QCLS.WhereFullText(const Cols: array of string; const Text: string; const Mode: string): QSELF;
begin
  Result := QNEW;
  Result.DoFullText('AND', Cols, Text, Mode);
end;

QFN QCLS.WhereRaw(const Sql: string): QSELF;
begin
  Result := QNEW;
  Result.DoRaw('AND', Sql, []);
end;

QFN QCLS.WhereRaw(const Sql: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoRaw('AND', Sql, Values);
end;

QFN QCLS.WhereGroup: QSELF;
begin
  Result := QNEW;
  Result.DoGroup('AND', False);
end;

QFN QCLS.WhereNotGroup: QSELF;
begin
  Result := QNEW;
  Result.DoGroup('AND', True);
end;

QFN QCLS.OrWhere(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhere('OR', Col, '=', AValue);
end;

QFN QCLS.OrWhere(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhere('OR', Col, Op, AValue);
end;

QFN QCLS.OrWhere(const Col, Op: string; Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoWhereSub('OR', Col, Op, Sub);
end;

QFN QCLS.OrWhere(Sub: TQueryCore; const Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoSubWhere('OR', Sub, Op, AValue);
end;

QFN QCLS.OrWhere(const Pairs: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWherePairs('OR', Pairs);
end;

QFN QCLS.OrWhereNot(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNot('OR', Col, '=', AValue);
end;

QFN QCLS.OrWhereNot(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNot('OR', Col, Op, AValue);
end;

QFN QCLS.OrWhereAny(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereMany('OR', Cols, Op, AValue, 'OR', False);
end;

QFN QCLS.OrWhereAll(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereMany('OR', Cols, Op, AValue, 'AND', False);
end;

QFN QCLS.OrWhereNone(const Cols: array of string; const Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereMany('OR', Cols, Op, AValue, 'OR', True);
end;

QFN QCLS.OrWhereIn(const Col: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereIn('OR', Col, Values, False);
end;

QFN QCLS.OrWhereIn(const Col: string; Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoWhereInSub('OR', Col, Sub, False);
end;

QFN QCLS.OrWhereIn(const Col: string; List: TJson): QSELF;
begin
  Result := QNEW;
  Result.DoWhereInJson('OR', Col, List, False);
end;

QFN QCLS.OrWhereNotIn(const Col: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereIn('OR', Col, Values, True);
end;

QFN QCLS.OrWhereNotIn(const Col: string; Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoWhereInSub('OR', Col, Sub, True);
end;

QFN QCLS.OrWhereNotIn(const Col: string; List: TJson): QSELF;
begin
  Result := QNEW;
  Result.DoWhereInJson('OR', Col, List, True);
end;

QFN QCLS.OrWhereNull(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNull('OR', Col, False);
end;

QFN QCLS.OrWhereNotNull(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNull('OR', Col, True);
end;

QFN QCLS.OrWhereBetween(const Col: string; const Lowest, Highest: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoBetween('OR', Col, Lowest, Highest, False);
end;

QFN QCLS.OrWhereBetween(const Col: string; const Range: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoBetween('OR', Col, Range, False);
end;

QFN QCLS.OrWhereBetweenColumns(const Col: string; const Range: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoBetweenColumns('OR', Col, Range, False);
end;

QFN QCLS.OrWhereNotBetween(const Col: string; const Lowest, Highest: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoBetween('OR', Col, Lowest, Highest, True);
end;

QFN QCLS.OrWhereNotBetween(const Col: string; const Range: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoBetween('OR', Col, Range, True);
end;

QFN QCLS.OrWhereNotBetweenColumns(const Col: string; const Range: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoBetweenColumns('OR', Col, Range, True);
end;

QFN QCLS.OrWhereValueBetween(const AValue: TDbValue; const Range: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoValueBetween('OR', AValue, Range, False);
end;

QFN QCLS.OrWhereValueNotBetween(const AValue: TDbValue; const Range: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoValueBetween('OR', AValue, Range, True);
end;

QFN QCLS.OrWhereNullSafeEquals(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoNullSafe('OR', Col, AValue);
end;

QFN QCLS.OrWhereDate(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('OR', dpDate, Col, '=', AValue);
end;

QFN QCLS.OrWhereDate(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('OR', dpDate, Col, Op, AValue);
end;

QFN QCLS.OrWhereTime(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('OR', dpTime, Col, '=', AValue);
end;

QFN QCLS.OrWhereTime(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('OR', dpTime, Col, Op, AValue);
end;

QFN QCLS.OrWhereDay(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('OR', dpDay, Col, '=', AValue);
end;

QFN QCLS.OrWhereDay(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('OR', dpDay, Col, Op, AValue);
end;

QFN QCLS.OrWhereMonth(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('OR', dpMonth, Col, '=', AValue);
end;

QFN QCLS.OrWhereMonth(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('OR', dpMonth, Col, Op, AValue);
end;

QFN QCLS.OrWhereYear(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('OR', dpYear, Col, '=', AValue);
end;

QFN QCLS.OrWhereYear(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoWhereDate('OR', dpYear, Col, Op, AValue);
end;

QFN QCLS.OrWherePast(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNow('OR', Col, '<');
end;

QFN QCLS.OrWhereFuture(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNow('OR', Col, '>');
end;

QFN QCLS.OrWhereNowOrPast(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNow('OR', Col, '<=');
end;

QFN QCLS.OrWhereNowOrFuture(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereNow('OR', Col, '>=');
end;

QFN QCLS.OrWhereToday(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereToday('OR', Col, '=');
end;

QFN QCLS.OrWhereBeforeToday(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereToday('OR', Col, '<');
end;

QFN QCLS.OrWhereAfterToday(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereToday('OR', Col, '>');
end;

QFN QCLS.OrWhereTodayOrBefore(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereToday('OR', Col, '<=');
end;

QFN QCLS.OrWhereTodayOrAfter(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereToday('OR', Col, '>=');
end;

QFN QCLS.OrWhereColumn(const Left, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereColumn('OR', Left, '=', Right);
end;

QFN QCLS.OrWhereColumn(const Left, Op, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoWhereColumn('OR', Left, Op, Right);
end;

QFN QCLS.OrWhereExists(Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoExists('OR', Sub, False);
end;

QFN QCLS.OrWhereNotExists(Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoExists('OR', Sub, True);
end;

QFN QCLS.OrWhereLike(const Col, Text: string; CaseSensitive: Boolean): QSELF;
begin
  Result := QNEW;
  Result.DoLike('OR', Col, Text, False, CaseSensitive);
end;

QFN QCLS.OrWhereNotLike(const Col, Text: string; CaseSensitive: Boolean): QSELF;
begin
  Result := QNEW;
  Result.DoLike('OR', Col, Text, True, CaseSensitive);
end;

QFN QCLS.OrWhereContains(const Col, Text: string): QSELF;
begin
  Result := QNEW;
  Result.DoContains('OR', Col, Text);
end;

QFN QCLS.OrWhereJsonContains(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonContains('OR', Col, AValue, False);
end;

QFN QCLS.OrWhereJsonContains(const Col: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonContains('OR', Col, Values, False);
end;

QFN QCLS.OrWhereJsonDoesntContain(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonContains('OR', Col, AValue, True);
end;

QFN QCLS.OrWhereJsonDoesntContain(const Col: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonContains('OR', Col, Values, True);
end;

QFN QCLS.OrWhereJsonContainsKey(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoJsonKey('OR', Col, False);
end;

QFN QCLS.OrWhereJsonDoesntContainKey(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoJsonKey('OR', Col, True);
end;

QFN QCLS.OrWhereJsonLength(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonLength('OR', Col, '=', AValue);
end;

QFN QCLS.OrWhereJsonLength(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoJsonLength('OR', Col, Op, AValue);
end;

QFN QCLS.OrWhereFullText(const Cols: array of string; const Text: string; const Mode: string): QSELF;
begin
  Result := QNEW;
  Result.DoFullText('OR', Cols, Text, Mode);
end;

QFN QCLS.OrWhereRaw(const Sql: string): QSELF;
begin
  Result := QNEW;
  Result.DoRaw('OR', Sql, []);
end;

QFN QCLS.OrWhereRaw(const Sql: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoRaw('OR', Sql, Values);
end;

QFN QCLS.OrWhereGroup: QSELF;
begin
  Result := QNEW;
  Result.DoGroup('OR', False);
end;

QFN QCLS.OrWhereNotGroup: QSELF;
begin
  Result := QNEW;
  Result.DoGroup('OR', True);
end;

QFN QCLS.EndGroup: QSELF;
begin
  Result := QNEW;
  Result.DoEndGroup;
end;

QFN QCLS.When(Condition: Boolean): QSELF;
begin
  Result := QNEW;
  Result.DoWhen(Condition);
end;

QFN QCLS.Unless(Condition: Boolean): QSELF;
begin
  Result := QNEW;
  Result.DoWhen(not Condition);
end;

QFN QCLS.Select(const Cols: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoSelect(Cols, False);
end;

QFN QCLS.AddSelect(const Cols: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoSelect(Cols, True);
end;

QFN QCLS.SelectRaw(const Sql: string): QSELF;
begin
  Result := QNEW;
  Result.DoSelectRaw(Sql, []);
end;

QFN QCLS.SelectRaw(const Sql: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoSelectRaw(Sql, Values);
end;

QFN QCLS.SelectSub(Sub: TQueryCore; const Alias_: string): QSELF;
begin
  Result := QNEW;
  Result.DoSelectSub(Sub, Alias_);
end;

QFN QCLS.Distinct: QSELF;
begin
  Result := QNEW;
  Result.DoDistinct;
end;

QFN QCLS.Join(const Table, Left, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoin('INNER', Table, Left, '=', Right);
end;

QFN QCLS.Join(const Table, Left, Op, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoin('INNER', Table, Left, Op, Right);
end;

QFN QCLS.Join(const Table: string; On_: TJoinClause): QSELF;
begin
  Result := QNEW;
  Result.DoJoinClause('INNER', Table, On_);
end;

QFN QCLS.JoinSub(Sub: TQueryCore; const Alias_, Left, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoinSub('INNER', Sub, Alias_, JoinOn(Left, Right));
end;

QFN QCLS.JoinSub(Sub: TQueryCore; const Alias_, Left, Op, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoinSub('INNER', Sub, Alias_, JoinOn(Left, Op, Right));
end;

QFN QCLS.JoinSub(Sub: TQueryCore; const Alias_: string; On_: TJoinClause): QSELF;
begin
  Result := QNEW;
  Result.DoJoinSub('INNER', Sub, Alias_, On_);
end;

QFN QCLS.LeftJoin(const Table, Left, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoin('LEFT', Table, Left, '=', Right);
end;

QFN QCLS.LeftJoin(const Table, Left, Op, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoin('LEFT', Table, Left, Op, Right);
end;

QFN QCLS.LeftJoin(const Table: string; On_: TJoinClause): QSELF;
begin
  Result := QNEW;
  Result.DoJoinClause('LEFT', Table, On_);
end;

QFN QCLS.LeftJoinSub(Sub: TQueryCore; const Alias_, Left, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoinSub('LEFT', Sub, Alias_, JoinOn(Left, Right));
end;

QFN QCLS.LeftJoinSub(Sub: TQueryCore; const Alias_, Left, Op, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoinSub('LEFT', Sub, Alias_, JoinOn(Left, Op, Right));
end;

QFN QCLS.LeftJoinSub(Sub: TQueryCore; const Alias_: string; On_: TJoinClause): QSELF;
begin
  Result := QNEW;
  Result.DoJoinSub('LEFT', Sub, Alias_, On_);
end;

QFN QCLS.RightJoin(const Table, Left, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoin('RIGHT', Table, Left, '=', Right);
end;

QFN QCLS.RightJoin(const Table, Left, Op, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoin('RIGHT', Table, Left, Op, Right);
end;

QFN QCLS.RightJoin(const Table: string; On_: TJoinClause): QSELF;
begin
  Result := QNEW;
  Result.DoJoinClause('RIGHT', Table, On_);
end;

QFN QCLS.RightJoinSub(Sub: TQueryCore; const Alias_, Left, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoinSub('RIGHT', Sub, Alias_, JoinOn(Left, Right));
end;

QFN QCLS.RightJoinSub(Sub: TQueryCore; const Alias_, Left, Op, Right: string): QSELF;
begin
  Result := QNEW;
  Result.DoJoinSub('RIGHT', Sub, Alias_, JoinOn(Left, Op, Right));
end;

QFN QCLS.RightJoinSub(Sub: TQueryCore; const Alias_: string; On_: TJoinClause): QSELF;
begin
  Result := QNEW;
  Result.DoJoinSub('RIGHT', Sub, Alias_, On_);
end;

QFN QCLS.CrossJoin(const Table: string): QSELF;
begin
  Result := QNEW;
  Result.DoCrossJoin(Table);
end;

QFN QCLS.JoinLateral(Sub: TQueryCore; const Alias_: string): QSELF;
begin
  Result := QNEW;
  Result.DoLateral('INNER', Sub, Alias_);
end;

QFN QCLS.LeftJoinLateral(Sub: TQueryCore; const Alias_: string): QSELF;
begin
  Result := QNEW;
  Result.DoLateral('LEFT', Sub, Alias_);
end;

QFN QCLS.Union(Other: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoUnion(Other, False);
end;

QFN QCLS.UnionAll(Other: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoUnion(Other, True);
end;

QFN QCLS.OrderBy(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoOrder(Col, False);
end;

QFN QCLS.OrderBy(const Col, Direction: string): QSELF;
begin
  Result := QNEW;
  Result.DoOrder(Col, Direction);
end;

QFN QCLS.OrderByDesc(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoOrder(Col, True);
end;

QFN QCLS.OrderBy(Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoOrderSub(Sub, False);
end;

QFN QCLS.OrderByDesc(Sub: TQueryCore): QSELF;
begin
  Result := QNEW;
  Result.DoOrderSub(Sub, True);
end;

QFN QCLS.OrderByRaw(const Sql: string): QSELF;
begin
  Result := QNEW;
  Result.DoOrderRaw(Sql, []);
end;

QFN QCLS.OrderByRaw(const Sql: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoOrderRaw(Sql, Values);
end;

QFN QCLS.Latest(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoLatest(Col, True);
end;

QFN QCLS.Oldest(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoLatest(Col, False);
end;

QFN QCLS.InRandomOrder(Seed: Int64): QSELF;
begin
  Result := QNEW;
  Result.DoRandom(Seed);
end;

QFN QCLS.InOrderOf(const Col: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoInOrderOf(Col, Values);
end;

QFN QCLS.Reorder: QSELF;
begin
  Result := QNEW;
  Result.DoReorder;
end;

QFN QCLS.Reorder(const Col: string; const Direction: string): QSELF;
begin
  Result := QNEW;
  Result.DoReorder(Col, Direction);
end;

QFN QCLS.ReorderDesc(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoReorder(Col, 'desc');
end;

QFN QCLS.GroupBy(const Cols: array of string): QSELF;
begin
  Result := QNEW;
  Result.DoGroupBy(Cols);
end;

QFN QCLS.GroupByRaw(const Sql: string): QSELF;
begin
  Result := QNEW;
  Result.DoGroupByRaw(Sql, []);
end;

QFN QCLS.GroupByRaw(const Sql: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoGroupByRaw(Sql, Values);
end;

QFN QCLS.Having(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoHaving('AND', Col, '=', AValue);
end;

QFN QCLS.Having(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoHaving('AND', Col, Op, AValue);
end;

QFN QCLS.HavingRaw(const Sql: string): QSELF;
begin
  Result := QNEW;
  Result.DoHavingRaw('AND', Sql, []);
end;

QFN QCLS.HavingRaw(const Sql: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoHavingRaw('AND', Sql, Values);
end;

QFN QCLS.HavingBetween(const Col: string; const Lowest, Highest: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoHavingBetween('AND', Col, Lowest, Highest);
end;

QFN QCLS.HavingNull(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoHavingNull('AND', Col, False);
end;

QFN QCLS.HavingNotNull(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoHavingNull('AND', Col, True);
end;

QFN QCLS.OrHaving(const Col: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoHaving('OR', Col, '=', AValue);
end;

QFN QCLS.OrHaving(const Col, Op: string; const AValue: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoHaving('OR', Col, Op, AValue);
end;

QFN QCLS.OrHavingRaw(const Sql: string): QSELF;
begin
  Result := QNEW;
  Result.DoHavingRaw('OR', Sql, []);
end;

QFN QCLS.OrHavingRaw(const Sql: string; const Values: array of TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoHavingRaw('OR', Sql, Values);
end;

QFN QCLS.OrHavingBetween(const Col: string; const Left, Right: TDbValue): QSELF;
begin
  Result := QNEW;
  Result.DoHavingBetween('OR', Col, Left, Right);
end;

QFN QCLS.OrHavingNull(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoHavingNull('OR', Col, False);
end;

QFN QCLS.OrHavingNotNull(const Col: string): QSELF;
begin
  Result := QNEW;
  Result.DoHavingNull('OR', Col, True);
end;

QFN QCLS.Limit(Number: Int64): QSELF;
begin
  Result := QNEW;
  Result.DoLimit(Number);
end;

QFN QCLS.Take(Number: Int64): QSELF;
begin
  Result := QNEW;
  Result.DoLimit(Number);
end;

QFN QCLS.Offset(Number: Int64): QSELF;
begin
  Result := QNEW;
  Result.DoOffset(Number);
end;

QFN QCLS.Skip(Number: Int64): QSELF;
begin
  Result := QNEW;
  Result.DoOffset(Number);
end;

QFN QCLS.ForPage(Page: Int64; PerPage: Integer): QSELF;
begin
  Result := QNEW;
  Result.DoForPage(Page, PerPage);
end;

QFN QCLS.LockForUpdate: QSELF;
begin
  Result := QNEW;
  Result.DoLock(True);
end;

QFN QCLS.SharedLock: QSELF;
begin
  Result := QNEW;
  Result.DoLock(False);
end;

QFN QCLS.AllRows: QSELF;
begin
  Result := QNEW;
  Result.DoAllRows;
end;

{$endif}
