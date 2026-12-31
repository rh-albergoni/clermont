{ Query builder and database. Needs a test MySQL server in the DB_* variables. DROPS and recreates the q_* tables. }
program test_query;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Clermont.Scope, Clermont.Nullable, Clermont.Json, Clermont.Contracts, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db, Clermont.Query, Clermont.Pagination;

type
  THelp = class
    Batches, Lines, Tries, After: Integer;
    procedure Batch(Root: TJson);
    procedure Line(Root: TJson);
    procedure Failure;
    procedure Deadlock;
    procedure Well;
    procedure Nested;
    procedure InnerFailure;
    procedure Account;
  end;
  TRobot = class(TThread)
    Mode, Number: Integer; Error: string;
    procedure Execute; override;
  end;

var
  Failures: Integer = 0;
  Queries: Integer = 0;
  SlowCount: Integer = 0;
  Last: string;
  Helper: THelp;

procedure Ok(Condition: Boolean; const Name: string; const Extra: string = '');
begin
  if Condition then WriteLn('ok    ', Name)
  else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;

{ compares the SQL with the values filled in }
procedure Sql(Query: TQueryCore; const Expected, Name: string);
var Text: string;
begin
  Text := StringReplace(Query.ToRawSql, '`', '', [rfReplaceAll]);
  Ok(Text = Expected, Name, #10'   got     ' + Text + #10'   expected ' + Expected);
end;

procedure Account(const QueryExecuted: TQueryExecuted); begin InterlockedIncrement(Queries); Last := QueryExecuted.ToRawSql; end;
procedure Slow(const QueryExecuted: TQueryExecuted); begin Inc(SlowCount); end;
procedure OnlyActive(Builder: TBuilder); begin Builder.Where('active', True); end;
function Table(const Name: string): TBuilder; begin Result := Db.Table(Name); end;
function Balance(Id: Integer): Int64; begin Result := Table('q_accounts').Where('id', Id).Value('balance').AsInt; end;

procedure THelp.Batch(Root: TJson); begin Inc(Batches); Inc(Lines, Root.Count); end;
procedure THelp.Line(Root: TJson); begin Inc(Lines); end;
procedure THelp.Account; begin Inc(After); end;
procedure THelp.Failure; begin Db.AfterCommit(Account); Table('q_accounts').Where('id', 1).Update(['balance', 999]); raise Exception.Create('x'); end;
procedure THelp.Well; begin Table('q_accounts').Where('id', 1).Update(['balance', 777]); Db.AfterCommit(Account); Ok(After = 0, 'AfterCommit waits for the commit'); end;
procedure THelp.Deadlock; begin Inc(Tries); if Tries < 3 then raise EDbDeadlock.Create(1213, '', 'simulated'); Well; end;
procedure THelp.InnerFailure; begin Table('q_accounts').Where('id', 2).Update(['balance', 5]); raise Exception.Create('inside'); end;
procedure THelp.Nested;
begin
  Table('q_accounts').Where('id', 1).Update(['balance', 42]);
  try Db.Transaction(InnerFailure); except end;
end;

procedure TRobot.Execute;
var I, First, Second: Integer; Tx: TTransaction; List: TJson;
begin
  try
    for I := 1 to Number do
    begin
      BeginScope;
      try
        case Mode of
          0: if Table('q_customers').Where('id', '>', 0).Limit(3).Get.Count <> 3 then raise Exception.Create('count');
          1:
            begin
              Tx := Db.BeginTransaction;
              First := 1 + Random(5); Second := 1 + Random(5);
              Table('q_accounts').WhereIn('id', [First, Second]).OrderBy('id').LockForUpdate.Get;
              Table('q_accounts').Where('id', First).Decrement('balance', 7);
              if Random(4) > 0 then
              begin
                Table('q_accounts').Where('id', Second).Increment('balance', 7);
                Tx.Commit;
              end; { otherwise: leaves halfway through and must roll back }
            end;
          2: Db.Select('select sleep(0.3)');
          3: for List in Table('q_customers').Lazy(100) do if List.Find('id').AsString = '250' then Break;
        end;
      finally EndScope; end;
    end;
  except on E: Exception do Error := E.ClassName + ': ' + E.Message; end;
  ReleaseThreadScope;
end;

function Run(Mode, Qty, Count: Integer): Integer;
var Robots: array of TRobot; I: Integer;
begin
  Result := 0; SetLength(Robots, Qty);
  for I := 0 to Qty - 1 do begin Robots[I] := TRobot.Create(True); Robots[I].Mode := Mode; Robots[I].Number := Count; Robots[I].Start; end;
  for I := 0 to Qty - 1 do begin Robots[I].WaitFor; if Robots[I].Error <> '' then begin Inc(Result); Last := Robots[I].Error; end; Robots[I].Free; end;
end;

procedure BuildSql;
var Builder: TBuilder; Flag: Boolean; Nullable: TNullable<Int64>;
begin
  Sql(Table('u').Where('a', 1).Where('b', '>', 2).OrWhere('c', 'like', 'x%'), 'SELECT * FROM u WHERE a = 1 AND b > 2 OR c LIKE ''x%''', 'where, operator and or');
  Sql(Table('u').Where(['a', 1, 'b', nil]).OrWhere(['c', 2]), 'SELECT * FROM u WHERE (a = 1 AND b IS NULL) OR (c = 2)', 'where with pairs');
  Nullable := nil; Sql(Table('u').Where('a', Nullable).Where('b', '<>', nil), 'SELECT * FROM u WHERE a IS NULL AND b IS NOT NULL', 'where with null');
  Sql(Table('u').WhereNot('a', 1).OrWhereNot('b', '>', 2), 'SELECT * FROM u WHERE NOT (a = 1) OR NOT (b > 2)', 'whereNot');
  Sql(Table('u').Where('k', 1).WhereAny(['a', 'b'], 'like', 'x%').WhereAll(['c', 'd'], '=', 1).WhereNone(['e', 'f'], '=', 2),
    'SELECT * FROM u WHERE k = 1 AND (a LIKE ''x%'' OR b LIKE ''x%'') AND (c = 1 AND d = 1) AND NOT (e = 2 OR f = 2)', 'whereAny/All/None');
  Sql(Table('u').WhereIn('a', [1, 2]).OrWhereNotIn('b', ['x']).WhereIn('c', []).WhereNotIn('d', []), 'SELECT * FROM u WHERE a IN (1, 2) OR b NOT IN (''x'') AND 0 = 1 AND 1 = 1', 'whereIn, notIn and empty lists');
  Sql(Table('u').WhereIn('a', Table('x').Select(['id']).Where('k', 9)).Where('z', 1), 'SELECT * FROM u WHERE a IN (SELECT id FROM x WHERE k = 9) AND z = 1', 'whereIn with a subquery');
  Sql(Table('u').WhereIn('a', ParseJson('[1,"b",2.5]')), 'SELECT * FROM u WHERE a IN (1, ''b'', 2.5, 2.5)', 'whereIn with JSON');
  Sql(Table('u').WhereNull('a').OrWhereNotNull('b'), 'SELECT * FROM u WHERE a IS NULL OR b IS NOT NULL', 'whereNull');
  Sql(Table('u').WhereBetween('a', 1, 5).OrWhereNotBetween('b', [2, 3]).WhereBetweenColumns('c', ['d', 'e']).WhereValueBetween(7, ['f', 'g']),
    'SELECT * FROM u WHERE a BETWEEN 1 AND 5 OR b NOT BETWEEN 2 AND 3 AND c BETWEEN d AND e AND 7 BETWEEN f AND g', 'between');
  Sql(Table('u').WhereDate('d', '2026-01-02').WhereMonth('d', '12').WhereDay('d', 31).WhereYear('d', '>=', 2020).WhereTime('d', '<', '11:20:45'),
    'SELECT * FROM u WHERE date(d) = ''2026-01-02'' AND month(d) = 12 AND day(d) = 31 AND year(d) >= 2020 AND time(d) < ''11:20:45''', 'date parts');
  Sql(Table('u').WhereDate('d', EncodeDate(2026, 5, 6)), 'SELECT * FROM u WHERE date(d) = ''2026-05-06''', 'whereDate with a date');
  Sql(Table('u').WhereToday('d'), 'SELECT * FROM u WHERE date(d) = ''' + FormatDateTime('yyyy-mm-dd', Now) + '''', 'whereToday');
  Sql(Table('u').WhereColumn('a', 'b').OrWhereColumn('c', '>', 'x.d'), 'SELECT * FROM u WHERE a = b OR c > x.d', 'whereColumn');
  Sql(Table('u').WhereExists(Table('p').WhereColumn('p.uid', 'u.id').Where('k', 3)).OrWhereNotExists(Table('z')).Where('f', 4),
    'SELECT * FROM u WHERE EXISTS (SELECT * FROM p WHERE p.uid = u.id AND k = 3) OR NOT EXISTS (SELECT * FROM z) AND f = 4', 'whereExists');
  Sql(Table('u').WhereLike('a', 'x%').WhereNotLike('b', 'y', True).WhereContains('c', '5%_\'), 'SELECT * FROM u WHERE a LIKE ''x%'' AND b NOT LIKE CAST(''y'' AS BINARY) AND c LIKE ''%5\\%\\_\\\\%''', 'whereLike');
  Sql(Table('u').WhereJsonContains('o->ling', 'en').WhereJsonContains('o->ling', ['en', 'de']).WhereJsonLength('o->ling', '>', 1).WhereJsonContainsKey('o->a->b').WhereJsonDoesntContain('t', 5),
    'SELECT * FROM u WHERE json_contains(o, ''"en"'', ''$."ling"'') AND json_contains(o, ''["en","de"]'', ''$."ling"'') AND json_length(o, ''$."ling"'') > 1 AND ifnull(json_contains_path(o, ''one'', ''$."a"."b"''), 0) AND NOT json_contains(t, ''5'', ''$'')', 'JSON');
  Sql(Table('u').Where('o->a->b', 'x').Where('o->l[0]', True).OrderBy('o->uf'), 'SELECT * FROM u WHERE json_unquote(json_extract(o, ''$."a"."b"'')) = ''x'' AND json_extract(o, ''$."l"[0]'') = true ORDER BY json_unquote(json_extract(o, ''$."uf"''))', 'JSON path in where');
  Sql(Table('u').WhereFullText(['a', 'b'], 'web dev').OrWhereFullText(['a'], '+x', 'boolean'), 'SELECT * FROM u WHERE MATCH (a, b) AGAINST (''web dev'' IN NATURAL LANGUAGE MODE) OR MATCH (a) AGAINST (''+x'' IN BOOLEAN MODE)', 'fullText');
  Sql(Table('u').Where('a', 1).WhereGroup.Where('b', 2).OrWhereGroup.Where('c', 3).Where('d', 4).EndGroup.EndGroup.OrWhereNotGroup.Where('e', 5).EndGroup,
    'SELECT * FROM u WHERE a = 1 AND (b = 2 OR (c = 3 AND d = 4)) OR NOT (e = 5)', 'nested groups');
  Sql(Table('u').When(False).Where('a', 1).When(True).Where('b', 2).Unless(True).OrderBy('x').When(False).WhereGroup.Where('c', 1).WhereGroup.Where('d', 1).EndGroup.EndGroup.Where('e', 3),
    'SELECT * FROM u WHERE b = 2 AND e = 3', 'when and unless, with groups too');
  Sql(Table('u').WhereRaw('x > ?', [5]).OrWhereRaw('y is null'), 'SELECT * FROM u WHERE (x > 5) OR (y is null)', 'whereRaw');
  Sql(Table('u').Where('a', '<', Table('i').SelectRaw('avg(v)').Where('w', 2)).Where(Table('m').Select(['kind']).Where('q', 8).Limit(1), '=', 'Pro'),
    'SELECT * FROM u WHERE a < (SELECT avg(v) FROM i WHERE w = 2) AND (SELECT kind FROM m WHERE q = 8 LIMIT 1) = ''Pro''', 'comparison with a subquery');
  Sql(Table('u').Where('a', Db.Raw('b + 1')).WhereNullSafeEquals('c', nil), 'SELECT * FROM u WHERE a = b + 1 AND c <=> NULL', 'raw as a value and nullSafe');
  Sql(Table('u').Select(['a', 'b as c', 'u.*']).AddSelect(['d']).SelectRaw('v * ? as t', [1.5]).Distinct, 'SELECT DISTINCT a, b AS c, u.*, d, v * 1.5 as t FROM u', 'select');
  Sql(Table('u').SelectSub(Table('p').SelectRaw('max(d)').WhereColumn('p.uid', 'u.id').Where('k', 1), 'last').Where('z', 2).OrderByDesc(Table('p').Select(['d']).Where('k', 3).Limit(1)),
    'SELECT u.*, (SELECT max(d) FROM p WHERE p.uid = u.id AND k = 1) AS last FROM u WHERE z = 2 ORDER BY (SELECT d FROM p WHERE k = 3 LIMIT 1) DESC', 'subquery in select and order');
  Sql(Table('u').Join('c', 'u.id', '=', 'c.uid').LeftJoin('o as x', 'u.id', 'x.uid').RightJoin('p', JoinOn('p.a', 'u.a').OrOn('p.b', 'u.b').Where('p.c', '>', 5)).CrossJoin('k').Where('z', 1),
    'SELECT * FROM u INNER JOIN c ON u.id = c.uid LEFT JOIN o AS x ON u.id = x.uid RIGHT JOIN p ON p.a = u.a OR p.b = u.b AND p.c > 5 CROSS JOIN k WHERE z = 1', 'joins');
  Sql(Table('u').Where('w', 9).JoinSub(Table('p').Select(['uid']).Where('k', 1).GroupBy(['uid']), 'lp', 'u.id', 'lp.uid').SelectRaw('? as s', [7]).JoinLateral(Table('q').WhereColumn('q.uid', 'u.id').Limit(3), 'lat'),
    'SELECT 7 as s FROM u INNER JOIN (SELECT uid FROM p WHERE k = 1 GROUP BY uid) AS lp ON u.id = lp.uid INNER JOIN LATERAL (SELECT * FROM q WHERE q.uid = u.id LIMIT 3) AS lat ON TRUE WHERE w = 9', 'joinSub and lateral: parameters in the right order');
  Sql(Table('u').Where('a', 1).Union(Table('v').Where('b', 2)).UnionAll(Table('w').Where('c', 3)).OrderBy('id').Limit(4), '(SELECT * FROM u WHERE a = 1) UNION (SELECT * FROM v WHERE b = 2) UNION ALL (SELECT * FROM w WHERE c = 3) ORDER BY id LIMIT 4', 'union');
  Sql(Table('u').OrderBy('a', 'desc').Latest.Oldest('b').OrderByRaw('c - ?', [1]), 'SELECT * FROM u ORDER BY a DESC, created_at DESC, b, c - 1', 'sort');
  Sql(Table('u').OrderBy('a').Reorder('b', 'desc'), 'SELECT * FROM u ORDER BY b DESC', 'reorder');
  Sql(Table('u').InRandomOrder(5), 'SELECT * FROM u ORDER BY RAND(5)', 'inRandomOrder');
  Sql(Table('u').InOrderOf('s', ['x', 'y']), 'SELECT * FROM u ORDER BY CASE WHEN s = ''x'' THEN 0 WHEN s = ''y'' THEN 1 ELSE 2 END', 'inOrderOf');
  Sql(Table('u').SelectRaw('count(*) n').GroupBy(['a', 'b']).Having('n', '>', 5).OrHavingBetween('n', 1, 2).HavingRaw('sum(x) > ?', [9]).Where('w', 0),
    'SELECT count(*) n FROM u WHERE w = 0 GROUP BY a, b HAVING n > 5 OR n BETWEEN 1 AND 2 AND sum(x) > 9', 'groupBy and having');
  Sql(Table('u').ForPage(3, 10), 'SELECT * FROM u LIMIT 10 OFFSET 20', 'forPage');
  Sql(Table('u').Skip(4), 'SELECT * FROM u LIMIT 9223372036854775807 OFFSET 4', 'offset without limit');
  Sql(Table('u').Tap(OnlyActive).Where('b', 1), 'SELECT * FROM u WHERE active = 1 AND b = 1', 'tap');
  Sql(Db.FromSub(Table('p').Where('a', 1), 'x').Where('b', 2), 'SELECT * FROM (SELECT * FROM p WHERE a = 1) AS x WHERE b = 2', 'fromSub');
  Sql(Table('database.u').Select(['database.u.id']), 'SELECT database.u.id FROM database.u', 'table with a database name');
  Builder := Table('u').Where('a', 1); Builder.Clone.Where('b', 2); Sql(Builder, 'SELECT * FROM u WHERE a = 1', 'clone leaves the original alone');
  Ok(Table('u').Where('a', 'x?').Where('b', 1).ToSql = 'SELECT * FROM `u` WHERE `a` = ? AND `b` = ?', 'toSql');

  { --- names and operators from outside --- }
  Flag := True;
  try Table('u').OrderBy('id; drop table x').ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').Where('id` = 1 or `x', 1).ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').Where('id', 'or 1=1 or', 1).ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').Where('o->a''b', 1).ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').Where('o->a"b', 1).ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').Where('o->l[0'') or 1=1]', 1).ToSql; Flag := False; except on EQuery do ; end;
  try Table('u; drop').ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').Select(['a as b`']).ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').Select(['count(*)']).ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').OrderBy('id', 'desc, x').ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').GroupBy(['a)']).ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').Join('x', 'u.id', 'x.id or 1=1').ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').Join('x y', 'u.id', 'x.id').ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').InsertGetId(['a`', 1]); Flag := False; except on EQuery do ; end;
  try Table('u').Where('id', 1).Update(['a` = 1 --', 1]); Flag := False; except on EQuery do ; end;
  try Table('u').AllRows.Increment('a', '1; drop'); Flag := False; except on EQuery do ; end;
  try Table('u').WhereFullText(['a) --'], 'x').ToSql; Flag := False; except on EQuery do ; end;
  try Table('u').WhereFullText(['a'], 'x', 'boolean) --').ToSql; Flag := False; except on EDb do ; end;
  Ok(Flag, 'injection through name, operator, direction and JSON path is rejected');
  Flag := False; try Table('u').WhereGroup.Where('a', 1).ToSql; except on EQuery do Flag := True; end; Ok(Flag, 'unclosed group raises');
  Flag := False; try Table('u').LockForUpdate.ToSql; except on EQuery do Flag := True; end; Ok(Flag, 'lock outside a transaction raises');
end;

procedure Data;
var QCustomers, List: TJson; Id: Int64; I, Count: Integer; AwarePaginator: TLengthAwarePaginator; SP: TPaginator; CP: TCursorPaginator; Params: TDbValues; PreviousCursor: string; Flag: Boolean; Vals: TDbValues;
begin
  Ok(Table('q_customers').Insert(['name', 'Anna', 'uf', 'SP', 'votes', 10, 'balance', 10.5, 'options', '{"theme":"blue","ling":["en","pt"],"on":true}']), 'insert');
  Id := Table('q_customers').InsertGetId(['name', 'Beth', 'uf', 'RJ', 'votes', nil]); Ok(Id = 2, 'insertGetId', IntToStr(Id));
  Ok(Table('q_customers').Insert([['name', 'Carl', 'uf', 'SP', 'votes', 3], ['uf', 'MG', 'votes', 4, 'name', 'David']]) and (Table('q_customers').Count = 4) and (Table('q_customers').Find(4).Find('name').AsString = 'David'), 'insert of several rows, columns in a different order');
  Ok(Table('q_customers').Insert(ParseJson('[{"name":"Eva","votes":5},{"name":"Fred","votes":6.0}]')) and (Table('q_customers').Find(6).Find('votes').AsString = '6'), 'insert from JSON');
  Count := Table('q_customers').InsertOrIgnore([['id', 1, 'name', 'x'], ['id', 7, 'name', 'Gil']]); Ok((Count = 1) and (Table('q_customers').Find(1).Find('name').AsString = 'Anna'), 'insertOrIgnore', IntToStr(Count));
  Table('q_copy').InsertUsing(['id', 'name'], Table('q_customers').Select(['id', 'name']).Where('uf', 'SP').OrderBy('id')); Ok(Table('q_copy').Implode('name', ',') = 'Anna,Carl', 'insertUsing');
  Table('q_copy').Upsert([['id', 1, 'name', 'Anna 2', 'n', 1], ['id', 50, 'name', 'Fresh', 'n', 2]], ['id'], ['name']);
  Ok((Table('q_copy').Find(1).Find('name').AsString = 'Anna 2') and (Table('q_copy').Find(1).Find('n').Kind = jkNull) and (Table('q_copy').Find(50).Find('n').AsString = '2'), 'upsert of the given columns only');
  Table('q_copy').Upsert([['id', 1, 'name', 'Anna 3', 'n', 9]], ['id']); Ok(Table('q_copy').Find(1).Find('n').AsString = '9', 'upsert of all columns');

  Ok(Table('q_customers').Where('id', 1).Update(['votes', Db.Raw('votes * 2'), 'options->theme', 'verde', 'options->on', False]) = 1, 'update with raw and a JSON path');
  QCustomers := Table('q_customers').Find(1).Find('options'); Ok((Table('q_customers').Find(1).Find('votes').AsString = '20') and (QCustomers.Find('theme').AsString = 'verde') and (QCustomers.Find('on').Kind = jkBool) and not QCustomers.Find('on').AsBool, 'update values', QCustomers.AsString);
  Ok((Table('q_customers').WhereJsonContains('options->ling', 'pt').Count = 1) and (Table('q_customers').WhereJsonContains('options->ling', ['en', 'pt']).Count = 1) and (Table('q_customers').WhereJsonContains('options->ling', 'xx').Count = 0)
    and (Table('q_customers').WhereJsonLength('options->ling', 2).Count = 1) and (Table('q_customers').WhereJsonContainsKey('options->theme').Count = 1) and (Table('q_customers').Where('options->on', False).Count = 1) and (Table('q_customers').Where('options->theme', 'verde').Count = 1), 'JSON filters in the database');
  Ok((Table('q_customers').WhereLike('name', 'ANNA').Count = 1) and (Table('q_customers').WhereLike('name', 'ANNA', True).Count = 0) and (Table('q_customers').WhereLike('name', 'Anna', True).Count = 1), 'like with and without case sensitivity');
  Ok(Table('q_customers').WhereFullText(['name'], 'Carl').Count = 1, 'fullText in the database');
  Table('q_customers').UpdateOrInsert(['name', 'Hugo'], ['uf', 'BA']); Table('q_customers').UpdateOrInsert(['name', 'Hugo'], ['uf', 'CE']);
  Ok((Table('q_customers').Where('name', 'Hugo').Count = 1) and (Table('q_customers').Where('name', 'Hugo').Value('uf').AsText = 'CE'), 'updateOrInsert');
  Table('q_customers').Where('id', 2).Increment('votes'); Table('q_customers').Where('id', 2).Increment('votes', 4, ['uf', 'ES']); Table('q_customers').Where('id', 2).Decrement('votes', 2);
  Table('q_customers').Where('id', 2).IncrementEach(['votes', 10, 'balance', 1.25]);
  QCustomers := Table('q_customers').Find(2); Ok((QCustomers.Find('votes').AsString = '13') and (QCustomers.Find('uf').AsString = 'ES') and (QCustomers.Find('balance').AsString = '1.25'), 'increment, decrement and incrementEach', QCustomers.AsString);
  Flag := False; try Table('q_customers').Update(['uf', 'x']); except on EQuery do Flag := True; end; Ok(Flag, 'update without where is refused');
  Flag := False; try Table('q_customers').Delete; except on EQuery do Flag := True; end; Ok(Flag, 'delete without where is refused');
  Ok(Table('q_customers').Join('q_copy', 'q_customers.id', 'q_copy.id').Where('q_copy.n', 9).Update(['q_customers.uf', 'PR']) = 1, 'update with join');
  Ok(Table('q_copy').OrderByDesc('id').Limit(1).AllRows.Delete = 1, 'delete with order and limit');
  Ok(Table('q_customers').Join('q_copy', 'q_customers.id', 'q_copy.id').Where('q_copy.id', 3).Delete = 1, 'delete with join');
  Table('q_copy').Truncate; Ok(Table('q_copy').DoesntExist and not Table('q_copy').Exists, 'truncate, exists and doesntExist');

  { --- reading --- }
  Table('q_customers').AllRows.Delete; Db.Statement('alter table q_customers auto_increment = 1');
  Vals := nil;
  for I := 1 to 500 do Table('q_customers').Insert(['name', 'C' + IntToStr(I), 'uf', Copy('SPRJMG', 1 + (I mod 3) * 2, 2), 'votes', I mod 10, 'balance', I * 1.1, 'created_at', EncodeDate(2026, 1, 1) + I]);
  Ok((Table('q_customers').Sum('votes') = 2250) and (Table('q_customers').Max('votes').AsInt = 9) and (Table('q_customers').Min('id').AsInt = 1) and (Table('q_customers').Avg('votes') = 4.5) and (Table('q_customers').SumMoney('balance') = 137775), 'aggregates', CurrToStr(Table('q_customers').SumMoney('balance')));
  Ok((Table('q_customers').Distinct.Count('uf') = 3) and (Table('q_customers').Select(['uf']).Distinct.Count = 3) and (Table('q_customers').SelectRaw('uf').GroupBy(['uf']).Count = 3)
    and (Table('q_customers').Select(['id']).Where('id', '<', 3).Union(Table('q_customers').Select(['id']).Where('id', 9)).Count = 3), 'count with distinct, group by and union');
  Ok((Table('q_customers').Where('id', 5).Value('name').AsText = 'C5') and Table('q_customers').Where('id', 0).Value('name').IsNull and (Table('q_customers').Where('id', 5).SoleValue('name').AsText = 'C5'), 'value and soleValue');
  Params := Table('q_customers').Where('id', '<=', 3).OrderByDesc('id').Pluck('name'); Ok((Length(Params) = 3) and (Params[0].AsText = 'C3'), 'pluck');
  QCustomers := Table('q_customers').Where('id', '<=', 3).Pluck('name', 'id'); Ok(ObjectToJson(QCustomers) = '{"1":"C1","2":"C2","3":"C3"}', 'pluck with a key', ObjectToJson(QCustomers));
  Flag := False; try Table('q_customers').Where('id', 0).FirstOrFail; except on E: ERecordNotFound do Flag := E.Status = 404; end; Ok(Flag and (Table('q_customers').Where('id', 0).First = nil), 'first and firstOrFail (404)');
  Flag := False; try Table('q_customers').Sole; except on EMultipleRecordsFound do Flag := True; end; Ok(Flag and (Table('q_customers').Where('id', 9).Sole.Find('name').AsString = 'C9'), 'sole');
  PreviousCursor := Table('q_customers').Select(['id', 'name', 'balance', 'created_at']).Limit(2).ToJson;
  Ok(PreviousCursor = '[{"id":1,"name":"C1","balance":1.1,"created_at":"2026-01-02 00:00:00"},{"id":2,"name":"C2","balance":2.2,"created_at":"2026-01-03 00:00:00"}]', 'direct toJson', PreviousCursor);
  Table('q_customers').Chunk(200, Helper.Batch); Ok((Helper.Batches = 3) and (Helper.Lines = 500), 'chunk');
  Helper.Batches := 0; Helper.Lines := 0; Table('q_customers').OrderByDesc('name').Chunk(300, Helper.Batch); Ok((Helper.Batches = 2) and (Helper.Lines = 500), 'chunk with its own order');
  Helper.Lines := 0; Table('q_customers').Where('id', 1).OrWhere('id', '>', 490).ChunkById(3, Helper.Batch); Ok(Helper.Lines = 11, 'chunkById with or', IntToStr(Helper.Lines));
  Helper.Lines := 0; Table('q_customers').Limit(70).Each(Helper.Line, 50); Ok(Helper.Lines = 70, 'each respects limit', IntToStr(Helper.Lines));
  Count := 0; I := 0; for List in Table('q_customers').Lazy(64) do begin Inc(Count); if List.Find('id').AsString <> IntToStr(Count) then Inc(I); end; Ok((Count = 500) and (I = 0), 'lazy');
  Count := 0; for List in Table('q_customers').LazyByIdDesc(64) do begin Inc(Count); if Count = 100 then Break; end; Ok((Count = 100) and (List <> nil), 'lazyByIdDesc with break');
  for List in Table('q_customers').Lazy(64) do Table('q_customers').Where('id', 1).Exists; Ok(CurrentScope <> nil, 'scope is restored after lazy');

  AwarePaginator := Table('q_customers').OrderBy('id').Paginate(100, 2); Ok((AwarePaginator.Total = 500) and (AwarePaginator.LastPage = 5) and (AwarePaginator.Count = 100) and (AwarePaginator.FirstItem = 101) and (AwarePaginator.LastItem = 200) and AwarePaginator.HasMorePages, 'paginate');
  Ok(Table('q_customers').Paginate(10, 999).IsEmpty and (Table('q_customers').GroupBy(['uf']).Select(['uf']).Paginate(2).Total = 3), 'page past the end and total with group by');
  SP := Table('q_customers').OrderBy('id').SimplePaginate(100, 5); Ok((SP.Count = 100) and not SP.HasMorePages and Table('q_customers').SimplePaginate(100, 4).HasMorePages, 'simplePaginate');
  PreviousCursor := ''; Count := 0; I := 0;
  repeat
    CP := Table('q_customers').OrderByDesc('votes').OrderBy('id').CursorPaginate(77, PreviousCursor); Inc(Count, CP.Count); Inc(I); PreviousCursor := CP.NextCursor;
  until PreviousCursor = ''; Ok((Count = 500) and (I = 7), 'cursorPaginate to the end', IntToStr(Count) + ' ' + IntToStr(I));
  PreviousCursor := CP.PreviousCursor; CP := Table('q_customers').OrderByDesc('votes').OrderBy('id').CursorPaginate(77, PreviousCursor); QCustomers := TJson(CP.ItemList);
  Ok((CP.Count = 77) and (CP.NextCursor <> '') and (CP.PreviousCursor <> '') and (QCustomers[0].Find('id').AsString = '352') and (QCustomers[76].Find('id').AsString = '120'), 'backward cursor returns the right order', QCustomers[0].AsString);
  Ok(Table('q_customers').CursorPaginate(5, 'junk!!').Count = 5, 'invalid cursor = first page');
  Flag := False; try Table('q_customers').CursorPaginate(5, EncodeCursor(['id'], [DbNull], True)); except on E: EHttp do Flag := E.Status = 422; end; Ok(Flag, 'tampered cursor with null = 422');
  Ok(Table('q_customers').InRandomOrder.Limit(3).Get.Count = 3, 'random order');
end;

procedure Transactions;
var Tx, Tx2: TTransaction; Flag: Boolean; I, J: Integer; Json: TJson; Other: TDatabase; Cfg: TDbConfig;
begin
  for I := 1 to 5 do Table('q_accounts').Insert(['id', I, 'balance', 1000]);
  BeginScope; Tx := Db.BeginTransaction; Table('q_accounts').Where('id', 1).Update(['balance', 0]); Ok((Db.TransactionLevel = 1) and Db.InTransaction, 'inside the transaction'); EndScope;
  Ok((Balance(1) = 1000) and not Db.InTransaction, 'rolls back on its own without a commit');
  Db.BeginTransaction; Table('q_accounts').Where('id', 1).Update(['balance', 1]); Db.RollBack; Ok(Balance(1) = 1000, 'rollBack manual');
  Db.BeginTransaction; Table('q_accounts').Where('id', 1).Update(['balance', 1]);
  Tx2 := Db.BeginTransaction; Table('q_accounts').Where('id', 2).Update(['balance', 1]); Tx2.Rollback; Db.Commit;
  Ok(Table('q_accounts').Sum('balance') = 4001, 'nested: only the inner one rolls back');
  Helper.After := 0; Flag := False; try Db.Transaction(Helper.Failure); except Flag := True; end; Ok(Flag and (Balance(1) = 1) and (Helper.After = 0), 'exception rolls back, propagates and discards afterCommit');
  Db.Transaction(Helper.Deadlock, 5); Ok((Helper.Tries = 3) and (Balance(1) = 777) and (Helper.After = 1), 'retries on deadlock and runs afterCommit');
  Db.Transaction(Helper.Nested); Ok((Balance(1) = 42) and (Balance(2) = 1000), 'transaction inside a transaction');
  Db.AfterCommit(Helper.Account); Ok(Helper.After = 2, 'afterCommit outside a transaction runs right away');

  Cfg := Db.Config; Cfg.MaxConns := 2; Other := Db.AddConnection('other', Cfg);
  Db.BeginTransaction; Table('q_accounts').Where('id', 1).Update(['balance', 5]);
  Ok((Db.Connection('other').Table('q_accounts').Where('id', 1).Value('balance').AsInt = 42) and not Other.InTransaction, 'another connection does not see the transaction');
  Other.BeginTransaction; Other.Table('q_accounts').Where('id', 3).Update(['balance', 3]); Db.RollBack; Other.Commit;
  Ok((Balance(1) = 42) and (Balance(3) = 3), 'transactions on two databases at once');
  Flag := False; try Db.Connection('nothing'); except on EDb do Flag := True; end; Ok(Flag, 'unknown connection raises an error');

  { split reads and writes: the server is the same, so count the open connections per pool }
  Cfg.ReadHosts := '127.0.0.1, localhost'; Cfg.Sticky := True; Other := Db.AddConnection('replica', Cfg);
  DbBeginRequest; Other.Table('q_accounts').Count; Other.Table('q_accounts').Count; Ok(Other.Stats.Open = 2, 'reads alternate between replicas', IntToStr(Other.Stats.Open));
  Other.Table('q_accounts').Where('id', 3).Update(['balance', 1000]); Ok(Other.Stats.Open = 3, 'writes use the primary server');
  I := Other.Stats.Open; for J := 1 to 5 do Ok(Other.Table('q_accounts').Where('id', 3).Value('balance').AsInt = 1000, 'sticky reads from the primary'); Ok(Other.Stats.Open = I, 'sticky does not open another one');

  Db.WhenQueryingForLongerThan(50, Slow); DbBeginRequest; Db.Select('select sleep(0.03)'); I := SlowCount; Db.Select('select sleep(0.03)'); Db.Select('select sleep(0.03)');
  Ok((I = 0) and (SlowCount = 1), 'whenQueryingForLongerThan fires once'); DbBeginRequest; Db.Select('select sleep(0.06)'); Ok(SlowCount = 2, 'and resets on the next request');

  Table('q_accounts').AllRows.Update(['balance', 1000]);
  I := Run(1, 12, 300); Ok((I = 0) and (Table('q_accounts').Sum('balance') = 5000), '3600 transfers in 12 threads: total intact', Last);
  I := Run(0, 16, 500); Ok((I = 0) and (Db.Stats.Open <= 4) and (Db.Stats.Waiting = 0), '16 threads on 4 connections', Last);
  I := Run(3, 8, 20); Ok(I = 0, 'lazy with break in 8 threads', Last);
  Ok(Db.Stats.Idle = Db.Stats.Open, 'all connections were returned');
  I := Run(2, 24, 1); Ok((I > 0) and (I < 20) and (Pos('Database busy', Last) > 0), 'pool exhausted: waits, then 503', IntToStr(I) + ' ' + Last);
  Ok((Db.Stats.Waiting = 0) and (Table('q_customers').Count = 500), 'pool recovers');
  Json := Db.Select('select id from information_schema.processlist where user = substring_index(current_user(), ''@'', 1) and db = database() and id <> connection_id()');
  for I := 0 to Json.Count - 1 do try Db.Execute('kill ' + Json[I].Find('id').AsString); except end;
  Sleep(1200); I := 0; for J := 1 to 8 do try Table('q_customers').Count; except Inc(I); end; Ok(I = 0, 'dead idle connections are replaced without errors');
  Flag := False; BeginScope; try Db.BeginTransaction; Db.Execute('kill connection_id()'); except on E: EDb do Flag := True; end;
  try Table('q_accounts').Where('id', 1).Update(['balance', 5]); Flag := False; except on E: EDbLost do ; end; EndScope;
  Ok(Flag and (Balance(1) <> 5), 'a drop mid-transaction writes nothing outside it');
  Flag := False; try Db.Select('select x from q_accounts'); except on E: EDb do Flag := (E.Sql = 'select x from q_accounts') and (E.Code = 1054); end; Ok(Flag, 'database error includes the SQL');
  Ok(not DbRuleCheck('q_customers,name', 'C1', True) and DbRuleCheck('q_customers,name', 'unguarded', True) and DbRuleCheck('q_customers,name,1', 'C1', True)
    and DbRuleCheck('q_customers,name,C1,name', 'C1', True) and DbRuleCheck('q_customers,id', '1', False), 'unique and exists rules');
end;

procedure CurrentUrl; begin end;
function Path: string; begin Result := 'http://x.com/customers'; end;
function FromQuery(const Name: string): string; begin if Name = 'page' then Result := '3' else Result := ''; end;
function WholeQuery: string; begin Result := 'sort=name&page=3&q=a%20b'; end;

procedure Pages;
var Json, List: TJson; AwarePaginator: TLengthAwarePaginator; Text: string; I: Integer;
begin
  CurrentPathResolver := Path; QueryValueResolver := FromQuery; QueryStringResolver := WholeQuery;
  Json := ParseJson(ObjectToJson(Table('q_customers').OrderBy('id').Paginate(15)));
  Text := ''; for I := 0 to Json.Count - 1 do Text := Text + Json.Find('data').Key + ' '; Text := ''; List := Json.First; while List <> nil do begin Text := Text + List.Key + ' '; List := List.Next; end;
  Ok(Text = 'current_page data first_page_url from last_page last_page_url links next_page_url path per_page prev_page_url to total ', 'paginate keys and order', Text);
  Ok((Json.Find('current_page').AsString = '3') and (Json.Find('from').AsString = '31') and (Json.Find('to').AsString = '45') and (Json.Find('last_page').AsString = '34')
    and (Json.Find('next_page_url').AsString = 'http://x.com/customers?page=4') and (Json.Find('path').AsString = 'http://x.com/customers'), 'paginate values');
  { verified list: 34 pages, on page 3 }
  Text := ''; List := Json.Find('links').First; while List <> nil do begin Text := Text + List.Find('label').AsString + '|'; List := List.Next; end;
  Ok(Text = '&laquo; Previous|1|2|3|4|5|6|7|8|9|10|...|33|34|Next &raquo;|', 'links near the start', Text);
  AwarePaginator := Table('q_customers').Paginate(15, 20); Text := ''; List := ParseJson(ObjectToJson(AwarePaginator)).Find('links').First; while List <> nil do begin Text := Text + List.Find('label').AsString + '|'; List := List.Next; end;
  Ok(Text = '&laquo; Previous|1|2|...|17|18|19|20|21|22|23|...|33|34|Next &raquo;|', 'links in the middle', Text);
  AwarePaginator := Table('q_customers').Paginate(15, 30); Text := ''; List := ParseJson(ObjectToJson(AwarePaginator)).Find('links').First; while List <> nil do begin Text := Text + List.Find('label').AsString + '|'; List := List.Next; end;
  Ok(Text = '&laquo; Previous|1|2|...|25|26|27|28|29|30|31|32|33|34|Next &raquo;|', 'links near the end', Text);
  Text := Table('q_customers').Paginate(15).WithQueryString.Appends('x', 'é 1').Fragment('list').NextPageUrl; Ok(Text = 'http://x.com/customers?sort=name&q=a%20b&x=%C3%A9%201&page=4#list', 'withQueryString, appends and fragment', Text);
  Text := ObjectToJson(Table('q_customers').Select(['id']).Where('id', 0).Paginate(15, 1));
  Ok(Text = '{"current_page":1,"data":[],"first_page_url":"http://x.com/customers?page=1","from":null,"last_page":1,"last_page_url":"http://x.com/customers?page=1","links":[{"url":null,"label":"&laquo; Previous","page":null,"active":false},{"url":"http://x.com/customers?page=1","label":"1","page":1,"active":true},{"url":null,"label":"Next &raquo;","page":null,"active":false}],"next_page_url":null,"path":"http://x.com/customers","per_page":15,"prev_page_url":null,"to":null,"total":0}', 'empty paginate', Text);
  Text := ObjectToJson(Table('q_customers').Select(['id']).OrderBy('id').SimplePaginate(2, 1));
  Ok(Text = '{"current_page":1,"current_page_url":"http://x.com/customers?page=1","data":[{"id":1},{"id":2}],"first_page_url":"http://x.com/customers?page=1","from":1,"next_page_url":"http://x.com/customers?page=2","path":"http://x.com/customers","per_page":2,"prev_page_url":null,"to":2}', 'simplePaginate', Text);
  Text := ObjectToJson(Table('q_customers').Select(['id']).OrderBy('id').CursorPaginate(2));
  // cursor = base64url of {"id":2,"_pointsToNextItems":true}
  Ok(Text = '{"data":[{"id":1},{"id":2}],"path":"http://x.com/customers","per_page":2,"next_cursor":"eyJpZCI6MiwiX3BvaW50c1RvTmV4dEl0ZW1zIjp0cnVlfQ","next_page_url":"http://x.com/customers?cursor=eyJpZCI6MiwiX3BvaW50c1RvTmV4dEl0ZW1zIjp0cnVlfQ","prev_cursor":null,"prev_page_url":null}', 'cursorPaginate', Text);
  CurrentPathResolver := nil; QueryValueResolver := nil; QueryStringResolver := nil;
end;

var
  Cfg: TDbConfig;
begin
  SetMultiByteConversionCodePage(CP_UTF8);
  Randomize;
  Db.ConfigureFromEnv; Cfg := Db.Config; Cfg.MaxConns := 4; Cfg.PoolTimeoutMs := 1000; Db.Configure(Cfg);
  Helper := THelp.Create;
  BeginScope;
  Db.Statement('DROP TABLE IF EXISTS q_customers, q_copy, q_accounts');
  Db.Statement('CREATE TABLE q_customers (id bigint auto_increment primary key, name varchar(100) not null, uf char(2), votes int, balance decimal(15,2), options json, created_at datetime, fulltext(name))');
  Db.Statement('CREATE TABLE q_copy (id bigint primary key, name varchar(100), n int)');
  Db.Statement('CREATE TABLE q_accounts (id int primary key, balance bigint not null)');
  BuildSql;
  Data;
  Transactions;
  Pages;
  Db.Listen(Account); Table('q_accounts').Where('id', 1).Get; Ok((Queries = 1) and (Last = 'SELECT * FROM `q_accounts` WHERE `id` = 1'), 'listen', Last);
  EndScope;
  Helper.Free;
  ReleaseThreadScope;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
