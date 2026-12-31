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
  Values: TDbValues;
  Page: string;

procedure Ok(Condition: Boolean; const Name: string; const Extra: string = '');
begin
  if Condition then WriteLn('ok    ', Name)
  else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;

{ compares ignoring backticks and case; the values replace each ? }
procedure Sql(Query: TQueryCore; const Expected: string);
var Text: string;
begin
  Text := LowerCase(StringReplace(Query.ToRawSql, '`', '', [rfReplaceAll]));
  Ok(Text = LowerCase(Expected), Copy(Expected, 1, 90), #10'   got     ' + Text + #10'   expected ' + LowerCase(Expected));
end;

{ runs and returns the error message; '' = passed }
function TryIt(Action: TAction): string;
begin
  Result := '';
  try Action(); except on E: Exception do Result := E.ClassName + ': ' + E.Message; end;
end;
procedure Run(Action: TAction; const Name: string);
var Text: string;
begin
  Text := TryIt(Action);
  Ok(Text = '', Name, Text);
end;

function Table(const Name: string): TBuilder; begin Result := Db.Table(Name); end;

procedure ExpectedSql;
begin
  WriteLn('-- expected SQL');
  Sql(Table('customers').Select(['anna', 'rob']), 'select anna, rob from customers');
  Sql(Table('customers').Select(['anna as rob']), 'select anna as rob from customers');
  Sql(Table('people as p').Select(['p.id']), 'select p.id from people as p');
  Sql(Table('services').Join('translations AS t', 't.item_id', 'services.id'), 'select * from services inner join translations as t on t.item_id = services.id');
  Sql(Table('public.customers'), 'select * from public.customers');
  Sql(Table('customers').WhereDate('created_at', '>=', '2015-12-21').OrWhereMonth('created_at', 5), 'select * from customers where date(created_at) >= ''2015-12-21'' or month(created_at) = 5');
  Sql(Table('customers').Where('id', 1).OrWhere('email', 'anna'), 'select * from customers where id = 1 or email = ''anna''');
  Sql(Table('customers').WhereNot('name', 'anna').WhereNot('name', '<>', 'rob'), 'select * from customers where not (name = ''anna'') and not (name <> ''rob'')');
  Sql(Table('customers').WhereNotGroup.Where('a', 1).OrWhere('b', 2).EndGroup.OrWhereNot('c', 3), 'select * from customers where not (a = 1 or b = 2) or not (c = 3)');
  Sql(Table('customers').Where('admin', True).WhereIn('id', [1, 2, 3, 4]).OrWhereIn('id', [5]), 'select * from customers where admin = 1 and id in (1, 2, 3, 4) or id in (5)');
  Sql(Table('customers').WhereIn('id', []).OrWhereNotIn('id', []), 'select * from customers where 0 = 1 or 1 = 1');
  Sql(Table('customers').WhereColumn('first', 'last').OrWhereColumn('updated_at', '>', 'created_at'), 'select * from customers where first = last or updated_at > created_at');
  Sql(Table('customers').WhereAny(['last_name', 'email'], 'like', '%Silva%').WhereNone(['a', 'b'], '=', 1),
    'select * from customers where (last_name like ''%Silva%'' or email like ''%Silva%'') and not (a = 1 or b = 1)');
  Sql(Table('customers').WhereAll(['a', 'b'], '=', 1).OrWhereAll(['c', 'd'], '=', 2), 'select * from customers where (a = 1 and b = 1) or (c = 2 and d = 2)');
  Sql(Table('customers').Where('id', 1).Union(Table('customers').Where('id', 2)), '(select * from customers where id = 1) union (select * from customers where id = 2)');
  Sql(Table('customers').Where('id', 1).Union(Table('customers').Where('id', 2)).OrderByDesc('id').Limit(5).Offset(10),
    '(select * from customers where id = 1) union (select * from customers where id = 2) order by id desc limit 5 offset 10');
  Sql(Table('customers').Select(['a']).Where('id', 1).UnionAll(Table('caes').Select(['a']).Where('id', 2).OrderBy('a').Limit(1)),
    '(select a from customers where id = 1) union all (select a from caes where id = 2 order by a limit 1)');
  Sql(Table('customers').WhereIn('id', Table('customers').Select(['id']).Where('age', '>', 25).Limit(3)), 'select * from customers where id in (select id from customers where age > 25 limit 3)');
  Sql(Table('customers').OrderBy('email').OrderByRaw('age ? desc', ['anna']), 'select * from customers order by email, age ''anna'' desc');
  Sql(Table('customers').GroupBy(['email', 'id']), 'select * from customers group by email, id');
  Sql(Table('customers').GroupByRaw('DATE(created_at), ? DESC', ['anna']), 'select * from customers group by date(created_at), ''anna'' desc');
  Sql(Table('customers').SelectRaw('? as x', [1]).GroupByRaw('?', [2]).HavingRaw('x > ?', [3]).OrderByRaw('?', [4]).Where('y', 5),
    'select 1 as x from customers where y = 5 group by 2 having x > 3 order by 4');
  Sql(Table('customers').Select(['email as their_email']).Having('their_email', '>', 1), 'select email as their_email from customers having their_email > 1');
  Sql(Table('customers').Having('email', 1).OrHaving('email', 2), 'select * from customers having email = 1 or email = 2');
  Sql(Table('orders').SelectRaw('sum(x) as total').GroupBy(['department']).HavingBetween('total', 1, 9).HavingNotNull('department'),
    'select sum(x) as total from orders group by department having total between 1 and 9 and department is not null');
  Sql(Table('customers').Skip(5).Take(10), 'select * from customers limit 10 offset 5');
  Sql(Table('customers').Take(0), 'select * from customers limit 0');
  Sql(Table('customers').ForPage(0, 15), 'select * from customers limit 15');
  Sql(Table('customers').ForPage(3, 15), 'select * from customers limit 15 offset 30');
  Sql(Table('customers').Where('email', '=', 'anna').OrWhereGroup.Where('name', 'rob').Where('age', 25).EndGroup,
    'select * from customers where email = ''anna'' or (name = ''rob'' and age = 25)');
  Sql(Table('customers').Where('email', 'anna').OrWhere('id', '=', Table('customers').SelectRaw('max(id)').Where('email', 'rob')),
    'select * from customers where email = ''anna'' or id = (select max(id) from customers where email = ''rob'')');
  Sql(Table('orders').WhereExists(Table('products').WhereColumn('products.id', 'orders.id')).OrWhereNotExists(Table('x').Where('y', 1)),
    'select * from orders where exists (select * from products where products.id = orders.id) or not exists (select * from x where y = 1)');
  Sql(Table('customers').Join('contacts', 'customers.id', 'contacts.id').LeftJoin('photos', 'customers.id', 'photos.id'),
    'select * from customers inner join contacts on customers.id = contacts.id left join photos on customers.id = photos.id');
  Sql(Table('customers').Join('contacts', JoinOn('customers.id', 'contacts.id').OrOn('customers.name', 'contacts.name').Where('contacts.a', 1).WhereIn('contacts.b', [2, 3])),
    'select * from customers inner join contacts on customers.id = contacts.id or customers.name = contacts.name and contacts.a = 1 and contacts.b in (2, 3)');
  Sql(Table('customers').JoinSub(Table('contacts').Where('x', 1), 'sub', JoinOn('customers.id', 'sub.id').Where('sub.y', 2)).Where('customers.z', 3),
    'select * from customers inner join (select * from contacts where x = 1) as sub on customers.id = sub.id and sub.y = 2 where customers.z = 3');
  Sql(Table('customers').CrossJoin('sizes'), 'select * from customers cross join sizes');
  Sql(Table('articles').SelectSub(Table('b').Select(['leah']).Where('c', 1), 'sub').Where('d', 2),
    'select articles.*, (select leah from b where c = 1) as sub from articles where d = 2');
  Sql(Db.FromSub(Table('visits').SelectRaw('max(last_seen_at) as l').Where('anna', 1), 'sessions').Where('rob', '<', 10),
    'select * from (select max(last_seen_at) as l from visits where anna = 1) as sessions where rob < 10');
  Sql(Table('customers').Where('items->sku', '=', 'anna-rob'), 'select * from customers where json_unquote(json_extract(items, ''$."sku"'')) = ''anna-rob''');
  Sql(Table('customers').Where('items->available', True), 'select * from customers where json_extract(items, ''$."available"'') = true');
  Sql(Table('customers').WhereJsonContains('options->locales', 'en'), 'select * from customers where json_contains(options, ''"en"'', ''$."locales"'')');
  Sql(Table('customers').WhereJsonDoesntContainKey('options->locales'), 'select * from customers where not ifnull(json_contains_path(options, ''one'', ''$."locales"''), 0)');
  Sql(Table('customers').WhereJsonLength('options->a', '>', 0), 'select * from customers where json_length(options, ''$."a"'') > 0');
  Sql(Table('customers').WhereNullSafeEquals('a', DbNull), 'select * from customers where a <=> null');
  Sql(Table('customers').WhereValueBetween('2020', ['created_at', 'updated_at']), 'select * from customers where ''2020'' between created_at and updated_at');
  Sql(Table('customers').Latest.Reorder('name', 'desc'), 'select * from customers order by name desc');
  Sql(Table('customers').OrderBy(Table('l').Select(['created_at']).WhereColumn('customer_id', 'customers.id').Where('x', 1).Limit(1)).Where('y', 2),
    'select * from customers where y = 2 order by (select created_at from l where customer_id = customers.id and x = 1 limit 1)');
  Sql(Table('customers').When(False).Where('a', 1).Unless(False).Where('b', 2).When(False).WhereGroup.Where('c', 3).OrWhere('d', 4).EndGroup.Where('e', 5),
    'select * from customers where b = 2 and e = 5');
end;

{ every clause that takes a parameter at once, checked by the database }
procedure Sort;
var Builder: TBuilder; Json: string; Paginator: TPaginator; AwarePaginator: TLengthAwarePaginator;
begin
  Builder := Table('v_a as a')
    .SelectRaw('? as one', [1])
    .SelectSub(Table('v_b').SelectRaw('count(*) + ?', [2]).WhereColumn('v_b.a_id', 'a.id'), 'two')
    .SelectRaw('max(a.n) as n')
    .JoinSub(Table('v_b').SelectRaw('a_id, ? as three', [3]).Where('id', '>', 0).Distinct, 's', JoinOn('s.a_id', 'a.id').Where('s.three', 3))
    .Where('a.id', '>', 0)
    .WhereIn('a.id', Table('v_b').Select(['a_id']).Where('v', '<', 100))
    .GroupBy(['a.id']).GroupByRaw('a.n + ?', [4])
    .Having('n', '>', 0).HavingRaw('max(a.n) < ?', [1000])
    .Union(Table('v_a').SelectRaw('?, ?, n', [7, 8]).Where('id', 1).Limit(1))
    .OrderByRaw('n + ?', [5]).Limit(50);
  J := Builder.Get;
  Ok((J.Count = 4) and (J[0].Get('one').AsInt in [1, 7]), 'all clauses together', ObjectToJson(J));
  Ok(Builder.Count = 4, 'count with union and having', IntToStr(Builder.Count));
  Ok(Builder.Exists, 'exists with union and having');
  AwarePaginator := Builder.Paginate(3, 2);
  Json := ObjectToJson(AwarePaginator);
  Ok((AwarePaginator.Total = 4) and (AwarePaginator.Count = 1), 'paginate with everything', Json);
  Paginator := Builder.SimplePaginate(3, 1);
  Ok((Paginator.Count = 3) and Paginator.HasMorePages, 'simplePaginate with everything');
end;

procedure SelectAlias;
begin
  Values := Table('v_b').SelectRaw('sum(v) as total').GroupBy(['a_id']).OrderBy('a_id').Pluck('total');
  if (Length(Values) <> 3) or (Values[0].AsInt <> 30) then raise Exception.Create('pluck of an alias');
end;
procedure ValueAlias;
begin
  if Table('v_b').SelectRaw('sum(v) as total').Value('total').AsInt <> 100 then raise Exception.Create('value of an alias');
end;
procedure PluckKeyAlias;
begin
  J := Table('v_b').SelectRaw('a_id, sum(v) as total').GroupBy(['a_id']).Pluck('total', 'a_id');
  if ObjectToJson(J) <> '{"1":30,"2":30,"3":40}' then raise Exception.Create(ObjectToJson(J));
end;
procedure SortedDistinct;
begin
  if not Table('v_a').Distinct.OrderBy('n').Exists then raise Exception.Create('exists');
  if not Table('v_a').SelectRaw('n + 1 as m').OrderBy('m').Exists then raise Exception.Create('exists with an alias');
end;
procedure AliasInUpdate;
begin
  if Table('v_a as a').Where('a.id', 1).Update(['n', 10]) <> 1 then raise Exception.Create('n');
  if Table('v_a as a').Join('v_b as b', 'b.a_id', 'a.id').Where('b.id', 1).Update(['a.n', 11]) <> 1 then raise Exception.Create('join');
  if Table('v_a').Where('id', 1).Value('n').AsInt <> 11 then raise Exception.Create('value');
  Table('v_a').Insert(['id', 90, 'n', 1]);
  Table('v_a').Insert(['id', 91, 'n', 1]);
  if Table('v_a as a').Where('a.id', 90).Delete <> 1 then raise Exception.Create('delete');
  if Table('v_a as a').LeftJoin('v_b as b', 'b.a_id', 'a.id').Where('a.id', 91).Delete <> 1 then raise Exception.Create('delete join');
end;
procedure DuplicateKey;
begin
  J := Table('v_b').OrderBy('id').Pluck('v', 'a_id');
  if ObjectToJson(J) <> '{"1":20,"2":30,"3":40}' then raise Exception.Create(ObjectToJson(J));
end;

{ none of this may reach the database }
procedure Hostile;
const
  BadList: array[0..13] of string = ('a`', 'a; drop table v_a', 'a''', '`a`.`b`', 'a b', 'a-- ', 'a/**/', '', '.', 'a.', '.a', 'á', 'a'#0, 'a as b`');
var
  I, K: Integer; Builder: TBuilder; Passed: string;
begin
  Passed := '';
  for I := 0 to High(BadList) do
    for K := 0 to 28 do
    begin
      Builder := Table('v_a');
      try
        case K of
          0: Builder.Where(BadList[I], 1); 1: Builder.OrWhereNull(BadList[I]); 2: Builder.Select([BadList[I]]); 3: Builder.OrderBy(BadList[I]); 4: Builder.GroupBy([BadList[I]]);
          5: Builder.Having(BadList[I], 1); 6: Builder.Join(BadList[I], 'a.b', 'c.d'); 7: Builder.Join('x', 'a.' + BadList[I], 'c.d'); 8: Builder := Table(BadList[I]);
          9: Builder.WhereIn(BadList[I], [1]); 10: Builder.WhereBetween(BadList[I], 1, 2); 11: Builder.WhereColumn('a', BadList[I]); 12: Builder.WhereDate(BadList[I], '2020-01-01');
          13: Builder.WhereLike(BadList[I], 'x'); 14: Builder.WhereJsonContains(BadList[I], 'x'); 15: Builder.Where('a->' + BadList[I], 1); 16: Builder.SelectSub(Table('v_b'), BadList[I]);
          17: Builder.JoinSub(Table('v_b'), BadList[I], 'a.b', 'c.d'); 18: Builder := Db.FromSub(Table('v_b'), BadList[I]); 19: Builder.Max(BadList[I]); 20: Builder.Insert([BadList[I], 1]);
          21: Builder.AllRows.Update([BadList[I], 1]); 22: Builder.AllRows.Increment(BadList[I]); 23: Builder.Upsert([['id', 1, 'n', 1]], ['id'], [BadList[I]]);
          24: Builder.Pluck('id', BadList[I]); 25: Builder.InsertUsing([BadList[I]], Table('v_b')); 26: Builder.CrossJoin(BadList[I]); 27: Builder.WhereFullText([BadList[I]], 'x');
          28: Builder.WhereValueBetween(1, ['a', BadList[I]]);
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
    try Table('v_a').Where('id', BadList[I], 1); Passed := Passed + ' ' + BadList[I]; except on E: EQuery do ; end;
  try Table('v_a').OrderBy('id', 'desc, (select 1)'); Passed := Passed + ' order'; except on E: EQuery do ; end;
  Ok(Passed = '', 'hostile operators and directions rejected', Passed);
end;

procedure CursorHttp;
var
  Paginator: TCursorPaginator; Text, Errors: string; I, Count: Integer;
const
  { tampered cursor bodies }
  Bodies: array[0..12] of string = ('[]', '1', '"x"', 'null', '{"id":1}', '{"_pointsToNextItems":false}', '{"id":null,"_pointsToNextItems":true}',
    '{"id":{"a":1},"_pointsToNextItems":true}', '{"id":1e999,"_pointsToNextItems":true}', '{"id":"abc","_pointsToNextItems":true}',
    '{"id":99999999999999999999999999,"_pointsToNextItems":true}', '{"id":-1.5e3,"_pointsToNextItems":"x"}', '{"id":"\ud800","_pointsToNextItems":true}');

  function B64(const Part: string): string;
  const Value = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
  var Index: Integer; Width: Cardinal; Size: Integer;
  begin
    Result := ''; Index := 1; Size := Length(Part);
    while Index <= Size do
    begin
      Width := Ord(Part[Index]) shl 16;
      if Index + 1 <= Size then Width := Width or (Ord(Part[Index + 1]) shl 8);
      if Index + 2 <= Size then Width := Width or Ord(Part[Index + 2]);
      Result := Result + Value[Width shr 18 + 1] + Value[(Width shr 12) and 63 + 1];
      if Index + 1 <= Size then Result := Result + Value[(Width shr 6) and 63 + 1];
      if Index + 2 <= Size then Result := Result + Value[Width and 63 + 1];
      Inc(Index, 3);
    end;
  end;

begin
  Errors := '';
  for I := 0 to High(Bodies) do
    try Table('v_a').CursorPaginate(2, B64(Bodies[I]));
    except on E: EHttp do if E.Status <> 422 then Errors := Errors + ' ' + Bodies[I];
      on E: Exception do Errors := Errors + #10 + Bodies[I] + ' -> ' + E.ClassName + ': ' + E.Message; end;
  Ok(Errors = '', 'tampered cursor: first page or 422, never 500', Errors);
  Errors := '';
  for I := 0 to 1 do
    try Table('v_d').OrderBy('moment').OrderBy('id').CursorPaginate(2, B64('{"moment":"' + Copy('abc'#$FF'x', 1 + I * 3, 3) + '","id":1,"_pointsToNextItems":true}'));
    except on E: EHttp do if E.Status <> 422 then Errors := Errors + ' ' + IntToStr(I);
      on E: Exception do Errors := Errors + #10 + E.ClassName + ': ' + E.Message; end;
  Ok(Errors = '', 'cursor with an impossible date or invalid bytes: 422', Errors);
  { backward direction with columns from another query: treated as the first page, in the right order }
  Paginator := Table('v_a').CursorPaginate(2, B64('{"other":1,"_pointsToNextItems":false}'));
  Ok(TJson(Paginator.ItemList)[0].Get('id').AsInt = 1, 'cursor from another query does not reverse the page', ObjectToJson(Paginator));
  { round trip }
  Text := ''; Count := 0; Page := '';
  repeat
    Paginator := Table('v_d').OrderByDesc('moment').OrderBy('id').CursorPaginate(2, Text);
    for I := 0 to Paginator.Count - 1 do Page := Page + TJson(Paginator.ItemList)[I].Get('id').AsString + ',';
    Text := Paginator.NextCursor; Inc(Count);
  until (Text = '') or (Count > 10);
  Ok(Page = '4,5,2,3,1,', 'cursor with fractional seconds neither repeats nor skips', Page);
end;

procedure HugePage;
begin
  if Table('v_a').OrderBy('id').Paginate(16, High(Int64)).Count <> 0 then raise Exception.Create('went back to the first');
end;

procedure LongTime;
begin
  J := Table('v_d').Where('id', 1).First;
  if J.Get('duration').AsString <> '30:15:10' then raise Exception.Create(J.Get('duration').AsString);
  Table('v_d').Where('id', 2).Update(['duration', J.Get('duration').AsString]);
  J := Table('v_d').Where('id', 3).First;
  if J.Get('duration').AsString <> '-01:00:00' then raise Exception.Create(J.Get('duration').AsString);
end;

procedure AlmostMidnight;
var Moment: TDateTime;
begin
  { sum of fractions: lands just short of the rollover }
  Moment := EncodeDate(2026, 12, 31) - 1e-11;
  Table('v_d').Where('id', 5).Update(['moment', Moment]);
  if Table('v_d').Where('id', 5).Value('moment').AsText <> '2026-12-31 00:00:00' then raise Exception.Create(Table('v_d').Where('id', 5).Value('moment').AsText);
end;

procedure TBomb.Row(Cells: PDbCell); begin raise Exception.Create('halfway'); end;

procedure Blowup;
var Broken: TBomb; Before: TPoolStats;
begin
  Broken := TBomb.Create;
  try
    try Table('v_a').Run(Broken); except on E: Exception do if E.Message <> 'halfway' then raise; end;
  finally Broken.Free; end;
  Before := Db.Stats;
  Ok(Table('v_a').Count = 4, 'an error during a read does not affect the next query', IntToStr(Before.Open));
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
  if Table('v_a').Count <> 4 then raise Exception.Create('count');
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
var Broken: TCrash; Text: string;
begin
  Broken := TCrash.Create; Text := '';
  try
    try Db.Fetch('select connection_id(), repeat(''x'', 200000) from v_a a, v_a b, v_a c, v_a d', nil, Broken); except on Failure: EDbLost do Text := 'dropped'; end;
    Ok((Text = 'dropped') and (Broken.Lines < 256), 'connection lost between rows: EDbLost', Text + ' ' + IntToStr(Broken.Lines));
  finally Broken.Free; end;
  Ok((Table('v_a').Count = 4) and (Db.Stats.Open = Db.Stats.Idle), 'and the bad connection does not return to the pool');
end;

{ ---- transactions ---- }
procedure Hook; begin Inc(Hooks); end;
procedure DeadlockHook; begin Inc(Hooks); raise EDbDeadlock.Create(1213, '', 'in the hook'); end;
procedure WithBadHook; begin Inc(Times); Table('v_a').Where('id', 1).Increment('n'); Db.AfterCommit(DeadlockHook); end;
procedure WithRollback; begin Db.AfterCommit(Hook); raise Exception.Create('rollBack'); end;
procedure Internal; begin Db.AfterCommit(Hook); Table('v_a').Where('id', 2).Update(['n', 77]); raise Exception.Create('internal'); end;
procedure Outer;
begin
  Table('v_a').Where('id', 1).Update(['n', 55]);
  try Db.Transaction(Internal); except end;
  Db.AfterCommit(Hook);
end;
procedure Transactions;
var Count, First: Int64;
begin
  Count := Table('v_a').Where('id', 1).Value('n').AsInt;
  Times := 0; Hooks := 0;
  try Db.Transaction(WithBadHook, 3); except on E: EDbDeadlock do ; end;
  First := Table('v_a').Where('id', 1).Value('n').AsInt;
  Ok((Times = 1) and (First = Count + 1), 'an error in AfterCommit does not repeat the committed transaction', Format('times %d, n %d -> %d', [Times, Count, First]));
  Hooks := 0;
  try Db.Transaction(WithRollback); except end;
  Ok((Hooks = 0) and (Db.TransactionLevel = 0), 'AfterCommit discarded on rollback');
  Db.Transaction(Outer);
  Ok((Hooks = 1) and (Table('v_a').Where('id', 1).Value('n').AsInt = 55) and (Table('v_a').Where('id', 2).Value('n').AsInt = 20), 'a rolled back nested transaction drops only its own hooks', IntToStr(Hooks));
end;

procedure TRobot.Execute;
var Tx: TTransaction;
begin
  try
    BeginScope;
    try
      case Mode of
        0: begin Tx := Db.BeginTransaction; Sleep(600); Tx.Commit; end;
        1: if Table('v_a').Count <> 4 then raise Exception.Create('count');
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
var Robots: array[0..9] of TRobot; I, Full: Integer; Others: string;
begin
  for I := 0 to 9 do
  begin
    Robots[I] := TRobot.Create(True);
    Robots[I].Mode := Ord(I >= 4); { 4 hold all the connections }
  end;
  for I := 0 to 3 do Robots[I].Start;
  Sleep(150);
  for I := 4 to 9 do Robots[I].Start;
  Full := 0; Others := '';
  for I := 0 to 9 do
  begin
    Robots[I].WaitFor;
    if Pos('Database busy', Robots[I].Error) > 0 then Inc(Full) else Others := Others + Robots[I].Error;
    Robots[I].Free;
  end;
  Ok((Full = 6) and (Others = ''), 'pool exhausted: 503 after the wait', IntToStr(Full) + ' ' + Others);
  Ok((Db.Stats.Waiting = 0) and (Table('v_a').Count = 4), 'and the pool recovers');
end;

procedure Traversals;
var Root: TJson; Count, Size: Integer;
begin
  Count := 0; Size := 0;
  for Root in Table('v_b').Where('v', '>', 5).OrWhere('v', '<', 0).Lazy(2) do begin Inc(Count); Inc(Size, Root.Get('v').AsInt); end;
  Ok((Count = 4) and (Size = 100), 'Lazy in batches with OrWhere', Format('%d %d', [Count, Size]));
  Count := 0;
  for Root in Table('v_b').Limit(3).LazyById(2) do Inc(Count);
  Ok(Count = 3, 'Lazy respects the limit');
end;

procedure Prepare;
var Settings: TDbConfig;
begin
  Settings := DefaultDbConfig;
  Settings.Host := GetEnvironmentVariable('DB_HOST'); Settings.Port := StrToIntDef(GetEnvironmentVariable('DB_PORT'), 3306);
  Settings.Database := GetEnvironmentVariable('DB_DATABASE'); Settings.User := GetEnvironmentVariable('DB_USERNAME'); Settings.Password := GetEnvironmentVariable('DB_PASSWORD');
  Settings.MaxConns := 4; Settings.PoolTimeoutMs := 200;
  Db.Configure(Settings);
  Db.Statement('drop table if exists v_a'); Db.Statement('drop table if exists v_b'); Db.Statement('drop table if exists v_d');
  Db.Statement('create table v_a (id bigint primary key auto_increment, n int not null default 0)');
  Db.Statement('create table v_b (id bigint primary key auto_increment, a_id bigint, v int)');
  Db.Statement('create table v_d (id bigint primary key auto_increment, moment datetime(6), duration time)');
  Table('v_a').Insert([['n', 10], ['n', 20], ['n', 30], ['n', 40]]);
  Table('v_b').Insert([['a_id', 1, 'v', 10], ['a_id', 1, 'v', 20], ['a_id', 2, 'v', 30], ['a_id', 3, 'v', 40]]);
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
    Table('v_a').Where('id', 1).Update(['n', 10]);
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
