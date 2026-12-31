{ Query builder stress tests: expected SQL, parameter
  order, hostile names, pagination, pool and transactions. Needs a MySQL server in the DB_* variables. DROPS and recreates the v_* tables. }
program test_query_rev;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db, Clermont.Query, Clermont.Pagination;

type
  TAction = procedure;
  TRobot = class(TThread)
    Mode: Integer; Error: string;
    procedure Execute; override;
  end;
  { blows up in the middle of a read }
  TBomb = class(TDbSink)
    procedure Row(Cells: PDbCell); override;
  end;
  { kills its own connection after the first row }
  TCrash = class(TDbSink)
    Lines: Integer;
    procedure Row(Cells: PDbCell); override;
  end;

var
  Failures: Integer = 0;
  Times, Hooks: Integer;
  J: TJson;
  V: TDbValues;
  Page: string;

procedure Ok(C: Boolean; const N: string; const Extra: string = '');
begin
  if C then WriteLn('ok    ', N)
  else begin WriteLn('FAILURE ', N, '  ', Extra); Inc(Failures); end;
end;

{ compares ignoring backticks and case; the values replace each ? }
procedure Sql(Q: TQueryCore; const Expected: string);
var S: string;
begin
  S := LowerCase(StringReplace(Q.ToRawSql, '`', '', [rfReplaceAll]));
  Ok(S = LowerCase(Expected), Copy(Expected, 1, 90), #10'   got     ' + S + #10'   expected ' + LowerCase(Expected));
end;

{ runs and returns the error message; '' = passed }
function TryIt(A: TAction): string;
begin
  Result := '';
  try A(); except on E: Exception do Result := E.ClassName + ': ' + E.Message; end;
end;
procedure Run(A: TAction; const N: string);
var E: string;
begin
  E := TryIt(A);
  Ok(E = '', N, E);
end;

function T(const N: string): TBuilder; begin Result := Db.Table(N); end;

procedure ExpectedSql;
begin
  WriteLn('-- expected SQL');
  Sql(T('customers').Select(['anna', 'rob']), 'select anna, rob from customers');
  Sql(T('customers').Select(['anna as rob']), 'select anna as rob from customers');
  Sql(T('people as p').Select(['p.id']), 'select p.id from people as p');
  Sql(T('services').Join('translations AS t', 't.item_id', 'services.id'), 'select * from services inner join translations as t on t.item_id = services.id');
  Sql(T('public.customers'), 'select * from public.customers');
  Sql(T('customers').WhereDate('created_at', '>=', '2015-12-21').OrWhereMonth('created_at', 5), 'select * from customers where date(created_at) >= ''2015-12-21'' or month(created_at) = 5');
  Sql(T('customers').Where('id', 1).OrWhere('email', 'anna'), 'select * from customers where id = 1 or email = ''anna''');
  Sql(T('customers').WhereNot('name', 'anna').WhereNot('name', '<>', 'rob'), 'select * from customers where not (name = ''anna'') and not (name <> ''rob'')');
  Sql(T('customers').WhereNotGroup.Where('a', 1).OrWhere('b', 2).EndGroup.OrWhereNot('c', 3), 'select * from customers where not (a = 1 or b = 2) or not (c = 3)');
  Sql(T('customers').Where('admin', True).WhereIn('id', [1, 2, 3, 4]).OrWhereIn('id', [5]), 'select * from customers where admin = 1 and id in (1, 2, 3, 4) or id in (5)');
  Sql(T('customers').WhereIn('id', []).OrWhereNotIn('id', []), 'select * from customers where 0 = 1 or 1 = 1');
  Sql(T('customers').WhereColumn('first', 'last').OrWhereColumn('updated_at', '>', 'created_at'), 'select * from customers where first = last or updated_at > created_at');
  Sql(T('customers').WhereAny(['last_name', 'email'], 'like', '%Silva%').WhereNone(['a', 'b'], '=', 1),
    'select * from customers where (last_name like ''%Silva%'' or email like ''%Silva%'') and not (a = 1 or b = 1)');
  Sql(T('customers').WhereAll(['a', 'b'], '=', 1).OrWhereAll(['c', 'd'], '=', 2), 'select * from customers where (a = 1 and b = 1) or (c = 2 and d = 2)');
  Sql(T('customers').Where('id', 1).Union(T('customers').Where('id', 2)), '(select * from customers where id = 1) union (select * from customers where id = 2)');
  Sql(T('customers').Where('id', 1).Union(T('customers').Where('id', 2)).OrderByDesc('id').Limit(5).Offset(10),
    '(select * from customers where id = 1) union (select * from customers where id = 2) order by id desc limit 5 offset 10');
  Sql(T('customers').Select(['a']).Where('id', 1).UnionAll(T('caes').Select(['a']).Where('id', 2).OrderBy('a').Limit(1)),
    '(select a from customers where id = 1) union all (select a from caes where id = 2 order by a limit 1)');
  Sql(T('customers').WhereIn('id', T('customers').Select(['id']).Where('age', '>', 25).Limit(3)), 'select * from customers where id in (select id from customers where age > 25 limit 3)');
  Sql(T('customers').OrderBy('email').OrderByRaw('age ? desc', ['anna']), 'select * from customers order by email, age ''anna'' desc');
  Sql(T('customers').GroupBy(['email', 'id']), 'select * from customers group by email, id');
  Sql(T('customers').GroupByRaw('DATE(created_at), ? DESC', ['anna']), 'select * from customers group by date(created_at), ''anna'' desc');
  Sql(T('customers').SelectRaw('? as x', [1]).GroupByRaw('?', [2]).HavingRaw('x > ?', [3]).OrderByRaw('?', [4]).Where('y', 5),
    'select 1 as x from customers where y = 5 group by 2 having x > 3 order by 4');
  Sql(T('customers').Select(['email as their_email']).Having('their_email', '>', 1), 'select email as their_email from customers having their_email > 1');
  Sql(T('customers').Having('email', 1).OrHaving('email', 2), 'select * from customers having email = 1 or email = 2');
  Sql(T('orders').SelectRaw('sum(x) as total').GroupBy(['department']).HavingBetween('total', 1, 9).HavingNotNull('department'),
    'select sum(x) as total from orders group by department having total between 1 and 9 and department is not null');
  Sql(T('customers').Skip(5).Take(10), 'select * from customers limit 10 offset 5');
  Sql(T('customers').Take(0), 'select * from customers limit 0');
  Sql(T('customers').ForPage(0, 15), 'select * from customers limit 15');
  Sql(T('customers').ForPage(3, 15), 'select * from customers limit 15 offset 30');
  Sql(T('customers').Where('email', '=', 'anna').OrWhereGroup.Where('name', 'rob').Where('age', 25).EndGroup,
    'select * from customers where email = ''anna'' or (name = ''rob'' and age = 25)');
  Sql(T('customers').Where('email', 'anna').OrWhere('id', '=', T('customers').SelectRaw('max(id)').Where('email', 'rob')),
    'select * from customers where email = ''anna'' or id = (select max(id) from customers where email = ''rob'')');
  Sql(T('orders').WhereExists(T('products').WhereColumn('products.id', 'orders.id')).OrWhereNotExists(T('x').Where('y', 1)),
    'select * from orders where exists (select * from products where products.id = orders.id) or not exists (select * from x where y = 1)');
  Sql(T('customers').Join('contacts', 'customers.id', 'contacts.id').LeftJoin('photos', 'customers.id', 'photos.id'),
    'select * from customers inner join contacts on customers.id = contacts.id left join photos on customers.id = photos.id');
  Sql(T('customers').Join('contacts', JoinOn('customers.id', 'contacts.id').OrOn('customers.name', 'contacts.name').Where('contacts.a', 1).WhereIn('contacts.b', [2, 3])),
    'select * from customers inner join contacts on customers.id = contacts.id or customers.name = contacts.name and contacts.a = 1 and contacts.b in (2, 3)');
  Sql(T('customers').JoinSub(T('contacts').Where('x', 1), 'sub', JoinOn('customers.id', 'sub.id').Where('sub.y', 2)).Where('customers.z', 3),
    'select * from customers inner join (select * from contacts where x = 1) as sub on customers.id = sub.id and sub.y = 2 where customers.z = 3');
  Sql(T('customers').CrossJoin('sizes'), 'select * from customers cross join sizes');
  Sql(T('articles').SelectSub(T('b').Select(['leah']).Where('c', 1), 'sub').Where('d', 2),
    'select articles.*, (select leah from b where c = 1) as sub from articles where d = 2');
  Sql(Db.FromSub(T('visits').SelectRaw('max(last_seen_at) as l').Where('anna', 1), 'sessions').Where('rob', '<', 10),
    'select * from (select max(last_seen_at) as l from visits where anna = 1) as sessions where rob < 10');
  Sql(T('customers').Where('items->sku', '=', 'anna-rob'), 'select * from customers where json_unquote(json_extract(items, ''$."sku"'')) = ''anna-rob''');
  Sql(T('customers').Where('items->available', True), 'select * from customers where json_extract(items, ''$."available"'') = true');
  Sql(T('customers').WhereJsonContains('options->locales', 'en'), 'select * from customers where json_contains(options, ''"en"'', ''$."locales"'')');
  Sql(T('customers').WhereJsonDoesntContainKey('options->locales'), 'select * from customers where not ifnull(json_contains_path(options, ''one'', ''$."locales"''), 0)');
  Sql(T('customers').WhereJsonLength('options->a', '>', 0), 'select * from customers where json_length(options, ''$."a"'') > 0');
  Sql(T('customers').WhereNullSafeEquals('a', DbNull), 'select * from customers where a <=> null');
  Sql(T('customers').WhereValueBetween('2020', ['created_at', 'updated_at']), 'select * from customers where ''2020'' between created_at and updated_at');
  Sql(T('customers').Latest.Reorder('name', 'desc'), 'select * from customers order by name desc');
  Sql(T('customers').OrderBy(T('l').Select(['created_at']).WhereColumn('customer_id', 'customers.id').Where('x', 1).Limit(1)).Where('y', 2),
    'select * from customers where y = 2 order by (select created_at from l where customer_id = customers.id and x = 1 limit 1)');
  Sql(T('customers').When(False).Where('a', 1).Unless(False).Where('b', 2).When(False).WhereGroup.Where('c', 3).OrWhere('d', 4).EndGroup.Where('e', 5),
    'select * from customers where b = 2 and e = 5');
end;

{ every clause that takes a parameter at once, checked by the database }
procedure Sort;
var Q: TBuilder; S: string; P: TPaginator; L: TLengthAwarePaginator;
begin
  Q := T('v_a as a')
    .SelectRaw('? as one', [1])
    .SelectSub(T('v_b').SelectRaw('count(*) + ?', [2]).WhereColumn('v_b.a_id', 'a.id'), 'two')
    .SelectRaw('max(a.n) as n')
    .JoinSub(T('v_b').SelectRaw('a_id, ? as three', [3]).Where('id', '>', 0).Distinct, 's', JoinOn('s.a_id', 'a.id').Where('s.three', 3))
    .Where('a.id', '>', 0)
    .WhereIn('a.id', T('v_b').Select(['a_id']).Where('v', '<', 100))
    .GroupBy(['a.id']).GroupByRaw('a.n + ?', [4])
    .Having('n', '>', 0).HavingRaw('max(a.n) < ?', [1000])
    .Union(T('v_a').SelectRaw('?, ?, n', [7, 8]).Where('id', 1).Limit(1))
    .OrderByRaw('n + ?', [5]).Limit(50);
  J := Q.Get;
  Ok((J.Count = 4) and (J[0].Get('one').AsInt in [1, 7]), 'all clauses together', ObjectToJson(J));
  Ok(Q.Count = 4, 'count with union and having', IntToStr(Q.Count));
  Ok(Q.Exists, 'exists with union and having');
  L := Q.Paginate(3, 2);
  S := ObjectToJson(L);
  Ok((L.Total = 4) and (L.Count = 1), 'paginate with everything', S);
  P := Q.SimplePaginate(3, 1);
  Ok((P.Count = 3) and P.HasMorePages, 'simplePaginate with everything');
end;

procedure SelectAlias;
begin
  V := T('v_b').SelectRaw('sum(v) as total').GroupBy(['a_id']).OrderBy('a_id').Pluck('total');
  if (Length(V) <> 3) or (V[0].AsInt <> 30) then raise Exception.Create('pluck of an alias');
end;
procedure ValueAlias;
begin
  if T('v_b').SelectRaw('sum(v) as total').Value('total').AsInt <> 100 then raise Exception.Create('value of an alias');
end;
procedure PluckKeyAlias;
begin
  J := T('v_b').SelectRaw('a_id, sum(v) as total').GroupBy(['a_id']).Pluck('total', 'a_id');
  if ObjectToJson(J) <> '{"1":30,"2":30,"3":40}' then raise Exception.Create(ObjectToJson(J));
end;
procedure SortedDistinct;
begin
  if not T('v_a').Distinct.OrderBy('n').Exists then raise Exception.Create('exists');
  if not T('v_a').SelectRaw('n + 1 as m').OrderBy('m').Exists then raise Exception.Create('exists with an alias');
end;
procedure AliasInUpdate;
begin
  if T('v_a as a').Where('a.id', 1).Update(['n', 10]) <> 1 then raise Exception.Create('n');
  if T('v_a as a').Join('v_b as b', 'b.a_id', 'a.id').Where('b.id', 1).Update(['a.n', 11]) <> 1 then raise Exception.Create('join');
  if T('v_a').Where('id', 1).Value('n').AsInt <> 11 then raise Exception.Create('value');
  T('v_a').Insert(['id', 90, 'n', 1]);
  T('v_a').Insert(['id', 91, 'n', 1]);
  if T('v_a as a').Where('a.id', 90).Delete <> 1 then raise Exception.Create('delete');
  if T('v_a as a').LeftJoin('v_b as b', 'b.a_id', 'a.id').Where('a.id', 91).Delete <> 1 then raise Exception.Create('delete join');
end;
procedure DuplicateKey;
begin
  J := T('v_b').OrderBy('id').Pluck('v', 'a_id');
  if ObjectToJson(J) <> '{"1":20,"2":30,"3":40}' then raise Exception.Create(ObjectToJson(J));
end;

{ none of this may reach the database }
procedure Hostile;
const
  BadList: array[0..13] of string = ('a`', 'a; drop table v_a', 'a''', '`a`.`b`', 'a b', 'a-- ', 'a/**/', '', '.', 'a.', '.a', 'á', 'a'#0, 'a as b`');
var
  I, K: Integer; Q: TBuilder; Passed: string;
begin
  Passed := '';
  for I := 0 to High(BadList) do
    for K := 0 to 28 do
    begin
      Q := T('v_a');
      try
        case K of
          0: Q.Where(BadList[I], 1); 1: Q.OrWhereNull(BadList[I]); 2: Q.Select([BadList[I]]); 3: Q.OrderBy(BadList[I]); 4: Q.GroupBy([BadList[I]]);
          5: Q.Having(BadList[I], 1); 6: Q.Join(BadList[I], 'a.b', 'c.d'); 7: Q.Join('x', 'a.' + BadList[I], 'c.d'); 8: Q := T(BadList[I]);
          9: Q.WhereIn(BadList[I], [1]); 10: Q.WhereBetween(BadList[I], 1, 2); 11: Q.WhereColumn('a', BadList[I]); 12: Q.WhereDate(BadList[I], '2020-01-01');
          13: Q.WhereLike(BadList[I], 'x'); 14: Q.WhereJsonContains(BadList[I], 'x'); 15: Q.Where('a->' + BadList[I], 1); 16: Q.SelectSub(T('v_b'), BadList[I]);
          17: Q.JoinSub(T('v_b'), BadList[I], 'a.b', 'c.d'); 18: Q := Db.FromSub(T('v_b'), BadList[I]); 19: Q.Max(BadList[I]); 20: Q.Insert([BadList[I], 1]);
          21: Q.AllRows.Update([BadList[I], 1]); 22: Q.AllRows.Increment(BadList[I]); 23: Q.Upsert([['id', 1, 'n', 1]], ['id'], [BadList[I]]);
          24: Q.Pluck('id', BadList[I]); 25: Q.InsertUsing([BadList[I]], T('v_b')); 26: Q.CrossJoin(BadList[I]); 27: Q.WhereFullText([BadList[I]], 'x');
          28: Q.WhereValueBetween(1, ['a', BadList[I]]);
        end;
        { "a as b" is a valid alias in Select and Join; everything else must be rejected }
        Passed := Passed + Format(' [%d:%s]', [K, BadList[I]]);
      except
        on E: EQuery do ;
        on E: EDb do Passed := Passed + Format(' [database %d:%s:%s]', [K, BadList[I], E.Message]);
      end;
    end;
  Ok(Passed = '', 'hostile names rejected before the database', Passed);
  Passed := '';
  for I := 0 to High(BadList) do
    try T('v_a').Where('id', BadList[I], 1); Passed := Passed + ' ' + BadList[I]; except on E: EQuery do ; end;
  try T('v_a').OrderBy('id', 'desc, (select 1)'); Passed := Passed + ' order'; except on E: EQuery do ; end;
  Ok(Passed = '', 'hostile operators and directions rejected', Passed);
end;

procedure CursorHttp;
var
  C: TCursorPaginator; S, Errors: string; I, N: Integer;
const
  { tampered cursor bodies }
  Bodies: array[0..12] of string = ('[]', '1', '"x"', 'null', '{"id":1}', '{"_pointsToNextItems":false}', '{"id":null,"_pointsToNextItems":true}',
    '{"id":{"a":1},"_pointsToNextItems":true}', '{"id":1e999,"_pointsToNextItems":true}', '{"id":"abc","_pointsToNextItems":true}',
    '{"id":99999999999999999999999999,"_pointsToNextItems":true}', '{"id":-1.5e3,"_pointsToNextItems":"x"}', '{"id":"\ud800","_pointsToNextItems":true}');

  function B64(const T: string): string;
  const A = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
  var K: Integer; W: Cardinal; L: Integer;
  begin
    Result := ''; K := 1; L := Length(T);
    while K <= L do
    begin
      W := Ord(T[K]) shl 16;
      if K + 1 <= L then W := W or (Ord(T[K + 1]) shl 8);
      if K + 2 <= L then W := W or Ord(T[K + 2]);
      Result := Result + A[W shr 18 + 1] + A[(W shr 12) and 63 + 1];
      if K + 1 <= L then Result := Result + A[(W shr 6) and 63 + 1];
      if K + 2 <= L then Result := Result + A[W and 63 + 1];
      Inc(K, 3);
    end;
  end;

begin
  Errors := '';
  for I := 0 to High(Bodies) do
    try T('v_a').CursorPaginate(2, B64(Bodies[I]));
    except on E: EHttp do if E.Status <> 422 then Errors := Errors + ' ' + Bodies[I];
      on E: Exception do Errors := Errors + #10 + Bodies[I] + ' -> ' + E.ClassName + ': ' + E.Message; end;
  Ok(Errors = '', 'tampered cursor: first page or 422, never 500', Errors);
  Errors := '';
  for I := 0 to 1 do
    try T('v_d').OrderBy('moment').OrderBy('id').CursorPaginate(2, B64('{"moment":"' + Copy('abc'#$FF'x', 1 + I * 3, 3) + '","id":1,"_pointsToNextItems":true}'));
    except on E: EHttp do if E.Status <> 422 then Errors := Errors + ' ' + IntToStr(I);
      on E: Exception do Errors := Errors + #10 + E.ClassName + ': ' + E.Message; end;
  Ok(Errors = '', 'cursor with an impossible date or invalid bytes: 422', Errors);
  { backward direction with columns from another query: treated as the first page, in the right order }
  C := T('v_a').CursorPaginate(2, B64('{"other":1,"_pointsToNextItems":false}'));
  Ok(TJson(C.ItemList)[0].Get('id').AsInt = 1, 'cursor from another query does not reverse the page', ObjectToJson(C));
  { round trip }
  S := ''; N := 0; Page := '';
  repeat
    C := T('v_d').OrderByDesc('moment').OrderBy('id').CursorPaginate(2, S);
    for I := 0 to C.Count - 1 do Page := Page + TJson(C.ItemList)[I].Get('id').AsString + ',';
    S := C.NextCursor; Inc(N);
  until (S = '') or (N > 10);
  Ok(Page = '4,5,2,3,1,', 'cursor with fractional seconds neither repeats nor skips', Page);
end;

procedure HugePage;
begin
  if T('v_a').OrderBy('id').Paginate(16, High(Int64)).Count <> 0 then raise Exception.Create('went back to the first');
end;

procedure LongTime;
begin
  J := T('v_d').Where('id', 1).First;
  if J.Get('duration').AsString <> '30:15:10' then raise Exception.Create(J.Get('duration').AsString);
  T('v_d').Where('id', 2).Update(['duration', J.Get('duration').AsString]);
  J := T('v_d').Where('id', 3).First;
  if J.Get('duration').AsString <> '-01:00:00' then raise Exception.Create(J.Get('duration').AsString);
end;

procedure AlmostMidnight;
var D: TDateTime;
begin
  { sum of fractions: lands just short of the rollover }
  D := EncodeDate(2026, 12, 31) - 1e-11;
  T('v_d').Where('id', 5).Update(['moment', D]);
  if T('v_d').Where('id', 5).Value('moment').AsText <> '2026-12-31 00:00:00' then raise Exception.Create(T('v_d').Where('id', 5).Value('moment').AsText);
end;

procedure TBomb.Row(Cells: PDbCell); begin raise Exception.Create('halfway'); end;

procedure Blowup;
var B: TBomb; Before: TPoolStats;
begin
  B := TBomb.Create;
  try
    try T('v_a').Run(B); except on E: Exception do if E.Message <> 'halfway' then raise; end;
  finally B.Free; end;
  Before := Db.Stats;
  Ok(T('v_a').Count = 4, 'an error during a read does not affect the next query', IntToStr(Before.Open));
end;

procedure Kill;
var Other: TDatabase; Id: string;
begin
  Db.Disconnect;
  Id := Db.Scalar('select connection_id()').AsText;
  Other := TDatabase.Create;
  try
    Other.Configure(Db.Config);
    Other.Unprepared('kill ' + Id);
  finally Other.Free; end;
  Sleep(50);
end;
procedure AfterDrop;
begin
  Kill;
  if T('v_a').Count <> 4 then raise Exception.Create('count');
end;

procedure TCrash.Row(Cells: PDbCell);
var Other: TDatabase;
begin
  Inc(Lines);
  if Lines > 1 then Exit;
  Other := TDatabase.Create;
  try
    Other.Configure(Db.Config);
    Other.Unprepared('kill ' + IntToStr(CellToInt(Cells)));
  finally Other.Free; end;
end;
procedure CrashReading;
var Q: TCrash; E: string;
begin
  Q := TCrash.Create; E := '';
  try
    try Db.Fetch('select connection_id(), repeat(''x'', 200000) from v_a a, v_a b, v_a c, v_a d', nil, Q); except on X: EDbLost do E := 'dropped'; end;
    Ok((E = 'dropped') and (Q.Lines < 256), 'connection lost between rows: EDbLost', E + ' ' + IntToStr(Q.Lines));
  finally Q.Free; end;
  Ok((T('v_a').Count = 4) and (Db.Stats.Open = Db.Stats.Idle), 'and the bad connection does not return to the pool');
end;

{ ---- transactions ---- }
procedure Hook; begin Inc(Hooks); end;
procedure DeadlockHook; begin Inc(Hooks); raise EDbDeadlock.Create(1213, '', 'in the hook'); end;
procedure WithBadHook; begin Inc(Times); T('v_a').Where('id', 1).Increment('n'); Db.AfterCommit(DeadlockHook); end;
procedure WithRollback; begin Db.AfterCommit(Hook); raise Exception.Create('rollBack'); end;
procedure Internal; begin Db.AfterCommit(Hook); T('v_a').Where('id', 2).Update(['n', 77]); raise Exception.Create('internal'); end;
procedure Outer;
begin
  T('v_a').Where('id', 1).Update(['n', 55]);
  try Db.Transaction(Internal); except end;
  Db.AfterCommit(Hook);
end;
procedure Transactions;
var N, X: Int64;
begin
  N := T('v_a').Where('id', 1).Value('n').AsInt;
  Times := 0; Hooks := 0;
  try Db.Transaction(WithBadHook, 3); except on E: EDbDeadlock do ; end;
  X := T('v_a').Where('id', 1).Value('n').AsInt;
  Ok((Times = 1) and (X = N + 1), 'an error in AfterCommit does not repeat the committed transaction', Format('times %d, n %d -> %d', [Times, N, X]));
  Hooks := 0;
  try Db.Transaction(WithRollback); except end;
  Ok((Hooks = 0) and (Db.TransactionLevel = 0), 'AfterCommit discarded on rollback');
  Db.Transaction(Outer);
  Ok((Hooks = 1) and (T('v_a').Where('id', 1).Value('n').AsInt = 55) and (T('v_a').Where('id', 2).Value('n').AsInt = 20), 'a rolled back nested transaction drops only its own hooks', IntToStr(Hooks));
end;

procedure TRobot.Execute;
var Tx: TTransaction;
begin
  try
    BeginScope;
    try
      case Mode of
        0: begin Tx := Db.BeginTransaction; Sleep(600); Tx.Commit; end;
        1: if T('v_a').Count <> 4 then raise Exception.Create('count');
      end;
    finally
      EndScope;
    end;
  except
    on E: Exception do Error := E.ClassName + ': ' + E.Message;
  end;
  ReleaseThreadScope;
end;

procedure RunsOut;
var R: array[0..9] of TRobot; I, Full: Integer; Others: string;
begin
  for I := 0 to 9 do
  begin
    R[I] := TRobot.Create(True);
    R[I].Mode := Ord(I >= 4); { 4 hold all the connections }
  end;
  for I := 0 to 3 do R[I].Start;
  Sleep(150);
  for I := 4 to 9 do R[I].Start;
  Full := 0; Others := '';
  for I := 0 to 9 do
  begin
    R[I].WaitFor;
    if Pos('Database busy', R[I].Error) > 0 then Inc(Full) else Others := Others + R[I].Error;
    R[I].Free;
  end;
  Ok((Full = 6) and (Others = ''), 'pool exhausted: 503 after the wait', IntToStr(Full) + ' ' + Others);
  Ok((Db.Stats.Waiting = 0) and (T('v_a').Count = 4), 'and the pool recovers');
end;

procedure Traversals;
var R: TJson; N, S: Integer;
begin
  N := 0; S := 0;
  for R in T('v_b').Where('v', '>', 5).OrWhere('v', '<', 0).Lazy(2) do begin Inc(N); Inc(S, R.Get('v').AsInt); end;
  Ok((N = 4) and (S = 100), 'Lazy in batches with OrWhere', Format('%d %d', [N, S]));
  N := 0;
  for R in T('v_b').Limit(3).LazyById(2) do Inc(N);
  Ok(N = 3, 'Lazy respects the limit');
end;

procedure Prepare;
var C: TDbConfig;
begin
  C := DefaultDbConfig;
  C.Host := GetEnvironmentVariable('DB_HOST'); C.Port := StrToIntDef(GetEnvironmentVariable('DB_PORT'), 3306);
  C.Database := GetEnvironmentVariable('DB_DATABASE'); C.User := GetEnvironmentVariable('DB_USERNAME'); C.Password := GetEnvironmentVariable('DB_PASSWORD');
  C.MaxConns := 4; C.PoolTimeoutMs := 200;
  Db.Configure(C);
  Db.Statement('drop table if exists v_a'); Db.Statement('drop table if exists v_b'); Db.Statement('drop table if exists v_d');
  Db.Statement('create table v_a (id bigint primary key auto_increment, n int not null default 0)');
  Db.Statement('create table v_b (id bigint primary key auto_increment, a_id bigint, v int)');
  Db.Statement('create table v_d (id bigint primary key auto_increment, moment datetime(6), duration time)');
  T('v_a').Insert([['n', 10], ['n', 20], ['n', 30], ['n', 40]]);
  T('v_b').Insert([['a_id', 1, 'v', 10], ['a_id', 1, 'v', 20], ['a_id', 2, 'v', 30], ['a_id', 3, 'v', 40]]);
  Db.Statement('insert into v_d (moment, duration) values (''2026-01-01 10:00:00.123456'', ''30:15:10''), (''2026-01-01 10:00:00.123457'', null),' +
    ' (''2026-01-01 10:00:00.123457'', ''-01:00:00''), (''2026-01-01 10:00:00.999999'', null), (''2026-01-01 10:00:00.5'', null)');
end;

begin
  BeginScope;
  try
    Prepare;
    ExpectedSql;
    WriteLn('-- database');
    Run(Sort, 'query with everything');
    Run(SelectAlias, 'Pluck of a Select alias');
    Run(ValueAlias, 'Value of a Select alias');
    Run(PluckKeyAlias, 'Pluck with key and alias');
    Run(DuplicateKey, 'Pluck with a duplicate key: the last one wins');
    Run(SortedDistinct, 'Exists with Distinct or an alias in the order');
    Run(AliasInUpdate, 'Update and Delete on a table with an alias');
    T('v_a').Where('id', 1).Update(['n', 10]);
    Hostile;
    CursorHttp;
    Run(HugePage, 'page that does not fit in Int64');
    Run(LongTime, 'TIME above 24 hours and negative');
    Run(AlmostMidnight, 'date a hair before midnight');
    Blowup;
    Run(AfterDrop, 'recently dead connection is replaced without errors');
    Run(CrashReading, 'connection lost during a read');
    Transactions;
    RunsOut;
    Traversals;
  finally
    EndScope;
  end;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
