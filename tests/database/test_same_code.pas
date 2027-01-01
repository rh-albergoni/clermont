{ The same code on SQLite and on MySQL, with the same answers. Run once for each: DB_CONNECTION=sqlite DB_DATABASE=/tmp/fw_schema.sqlite
  and DB_CONNECTION=mysql with the DB_* variables. DELETES everything in the database, whose name must start with fw_schema. }
program test_same_code;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, DateUtils, Clermont.Scope, Clermont.Json, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db.Sqlite, Clermont.Db,
  Clermont.Schema, Clermont.Query, Clermont.Db.Commands, Clermont.Db.Cli, Clermont.Cache.Database, Clermont.Schema.State;

type
  TProc = procedure;

  TWriter = class(TThread)
  protected
    procedure Execute; override;
  end;

var
  Checks, Failures: Integer;
  ThreadErrors: Integer = 0;

procedure Same(const Got, Expected, Name: string);
begin
  Inc(Checks);
  if Got = Expected then WriteLn('ok     ', Name)
  else
  begin
    Inc(Failures);
    WriteLn('FAILURE  ', Name);
    WriteLn('       got:      ', Got);
    WriteLn('       expected: ', Expected);
  end;
end;

procedure Check(Flag: Boolean; const Name: string);
begin
  if Flag then Same('', '', Name) else Same('False', 'True', Name);
end;

{ class of the error, or 'none' }
function ErrorOf(Proc: TProc): string;
begin
  Result := 'none';
  try
    Proc();
    Schema.Flush;
  except
    on E: Exception do Result := E.ClassName;
  end;
end;

function One(const Sql: string): string;
begin
  Result := Db.Scalar(Sql).AsText;
end;

function ListOf(const Values: TDbValues): string;
var
  Value: TDbValue;
begin
  Result := '';
  for Value in Values do
  begin
    if Result <> '' then Result := Result + ',';
    Result := Result + Value.AsText;
  end;
end;

function Names(Query: TBuilder): string;
begin
  Result := ListOf(Query.Pluck('name'));
end;

procedure Tables;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('customers');
  Table.Id;
  Table.Str('name', 40);
  Table.Str('email').Unique;
  Table.Decimal('credit', 10, 2).Default(0);
  Table.Boolean('active').Default(True);
  Table.Date('birth').Nullable;
  Table.DateTime('seen').Nullable;
  Table.DateTime('exact', 3).Nullable;
  Table.Json('options').Nullable;
  Table.Integer('votes').Default(0);
  Table.Enum('state', ['fresh', 'paid']).Default('fresh');
  Table.Text('about').Nullable;
  Table.Timestamps;
  Table.FullText(['name', 'about']);
  Table := Schema.Create('orders');
  Table.Id;
  Table.ForeignId('customer_id').Constrained.CascadeOnDelete;
  Table.Decimal('total', 12, 2);
  Table.Str('status', 20).Default('open');
  Table := Schema.Create('items');
  Table.Id;
  Table.ForeignId('order_id').Constrained.CascadeOnDelete;
  Table.Integer('qty');
  Schema.Flush;
  Db.Table('customers').Insert([
    ['name', 'José', 'email', 'jose@x.com', 'credit', 10.5, 'birth', '1990-05-01', 'seen', '2026-01-02T10:00:00', 'votes', 3, 'about', 'Likes pascal and old databases'],
    ['name', 'Álvaro', 'email', 'alvaro@x.com', 'credit', 20, 'birth', '1985-12-31', 'seen', '2026-01-03 00:00:00', 'votes', 5, 'about', 'Web developer, writes in Pascal'],
    ['name', 'Zeca', 'email', 'zeca@x.com', 'credit', 5.255, 'birth', nil, 'seen', nil, 'votes', 1, 'about', nil],
    ['name', 'beatriz', 'email', 'bia@x.com', 'credit', 0, 'birth', '2000-02-29', 'seen', '2025-12-31 23:59:59', 'votes', 9, 'about', '100% remote_work']]);
  Db.Table('orders').Insert([['customer_id', 1, 'total', 100], ['customer_id', 1, 'total', 50.5], ['customer_id', 2, 'total', 7], ['customer_id', 4, 'total', 1]]);
  Db.Table('items').Insert([['order_id', 1, 'qty', 2], ['order_id', 2, 'qty', 1]]);
end;

{ ---------- values ---------- }

procedure DuplicateEmail; begin Db.Table('customers').Insert(['name', 'x', 'email', 'JOSÉ@x.com']); end;
procedure LongName; begin Db.Table('customers').Insert(['name', StringOfChar('a', 41), 'email', 'l@x.com']); end;
procedure BadDate; begin Db.Table('customers').Where('id', 1).Update(['birth', 'yesterday']); end;
procedure BadNumber; begin Db.Table('customers').Where('id', 1).Update(['votes', 'many']); end;
procedure BigNumber; begin Db.Table('customers').Where('id', 1).Update(['votes', Int64(3000000000)]); end;
procedure BigDecimal; begin Db.Table('customers').Where('id', 1).Update(['credit', 100000000]); end;
procedure BadState; begin Db.Table('customers').Where('id', 1).Update(['state', 'lost']); end;
procedure BadText; begin Db.Table('customers').Where('id', 1).Update(['about', #255#254]); end;
procedure Orphan; begin Db.Table('orders').Insert(['customer_id', 999, 'total', 1]); end;
procedure NoName; begin Db.Table('customers').Insert(['email', 'n@x.com']); end;

procedure Values;
var
  Row: TJson;
  Moment: TDateTime;
begin
  Same(ErrorOf(@DuplicateEmail), 'EDbDuplicate', 'duplicate, ignoring case and accents');
  Same(ErrorOf(@Orphan), 'EDbForeignKey', 'foreign key');
  Same(ErrorOf(@LongName), 'EDb', 'text longer than the column');
  Same(ErrorOf(@BadDate), 'EDb', 'invalid date');
  Same(ErrorOf(@BadNumber), 'EDb', 'text in an integer');
  Same(ErrorOf(@BigNumber), 'EDb', 'integer out of range');
  Same(ErrorOf(@BigDecimal), 'EDb', 'decimal out of range');
  Same(ErrorOf(@BadState), 'EDb', 'value outside the enum');
  Same(ErrorOf(@BadText), 'EDb', 'invalid UTF-8');
  Same(ErrorOf(@NoName), 'EDb', 'NOT NULL without a value');
  Row := Db.Table('customers').Where('id', 1).Select(['name', 'credit', 'birth', 'seen', 'votes', 'active']).First;
  Same(Row.AsString, '{"name":"José","credit":10.50,"birth":"1990-05-01","seen":"2026-01-02 10:00:00","votes":3,"active":1}', 'row as JSON');
  Same(One('SELECT credit FROM customers WHERE id = 3'), '5.26', 'decimal rounded to the column');
  Moment := EncodeDateTime(2026, 3, 4, 5, 6, 7, 891);
  Db.Table('customers').Where('id', 3).Update(['seen', Moment, 'exact', Moment, 'birth', Moment, 'votes', 2.6]);
  Same(Db.Table('customers').Where('id', 3).Select(['seen', 'exact', 'birth', 'votes']).First.AsString,
    '{"seen":"2026-03-04 05:06:08","exact":"2026-03-04 05:06:07.891","birth":"2026-03-04","votes":3}', 'dates and numbers rounded to the column');
  Check(Db.Table('customers').Where('exact', Moment).Count = 1, 'date with a fraction compared');
  Db.Table('customers').Where('id', 3).Update(['seen', nil, 'exact', nil, 'birth', nil, 'votes', 1]);
  { the text is compared as a date }
  Check(Db.Table('customers').Where('seen', '2026-01-02T10:00:00').Count = 1, 'date with T compared');
  Check(Db.Table('customers').Where('seen', '2026-01-03').Count = 1, 'day compared with a date and time');
  Check(Db.Table('customers').Where('birth', EncodeDate(1990, 5, 1)).Count = 1, 'TDateTime compared with a day');
  Check(Db.Table('customers').WhereBetween('seen', '2026-01-01', '2026-01-03').Count = 2, 'dates in between');
  Check(Db.Table('customers').WhereIn('birth', ['1990-05-01', '2000-02-29T00:00:00']).Count = 2, 'dates in a list');
  Check(Db.Table('customers').Where('credit', '>', '9').Count = 2, 'number as text compared as a number');
  Check((Db.Table('customers').WhereYear('seen', 2026).Count = 2) and (Db.Table('customers').WhereMonth('birth', 2).Count = 1) and
    (Db.Table('customers').WhereDay('seen', '31').Count = 1) and (Db.Table('customers').WhereTime('seen', '>=', '10:00:00').Count = 2) and
    (Db.Table('customers').WhereDate('seen', '2026-01-02').Count = 1), 'parts of a date');
end;

{ ---------- queries ---------- }

procedure Queries;
var
  Before, After: string;
  Json: TJson;
begin
  Same(Names(Db.Table('customers').OrderBy('name')), 'Álvaro,beatriz,José,Zeca', 'order ignores case and accents');
  Same(Names(Db.Table('customers').Where('name', 'JOSE')), 'José', 'equal ignores case and accents');
  Same(Names(Db.Table('customers').WhereLike('name', '%OSE')), 'José', 'LIKE ignores case and accents');
  Same(Names(Db.Table('customers').WhereLike('name', 'b%', True)), 'beatriz', 'LIKE with case');
  Check((Db.Table('customers').WhereLike('name', 'B%', True).Count = 0) and (Db.Table('customers').WhereNotLike('name', 'B%', True).Count = 4) and
    (Db.Table('customers').Where('name', 'like binary', 'Z__a').Count = 1), 'LIKE with case: no match and negation');
  Check((Db.Table('customers').WhereContains('about', '0% r').Count = 1) and (Db.Table('customers').WhereContains('about', 'e_w').Count = 1) and
    (Db.Table('customers').WhereContains('about', 's_p').Count = 0), 'LIKE with % and _ taken literally');
  Check((Db.Table('customers').Where('email', 'regexp', '^(jose|bia)@').Count = 2) and (Db.Table('customers').Where('email', 'not rlike', '^Z').Count = 3), 'REGEXP');
  Same(Names(Db.Table('customers').WhereFullText(['name', 'about'], 'pascal').OrderBy('id')), 'José,Álvaro', 'full-text');
  Same(Names(Db.Table('customers').WhereFullText(['name', 'about'], '+pascal -web', 'boolean')), 'José', 'full-text, boolean');
  Same(Names(Db.Table('customers').WhereFullText(['name', 'about'], 'develop*', 'boolean')), 'Álvaro', 'full-text, prefix');
  Same(Names(Db.Table('customers').WhereFullText(['name', 'about'], '"old databases"', 'boolean')), 'José', 'full-text, phrase');

  Same(Names(Db.Table('customers').Select(['name', 'votes']).Where('votes', '>', 4).Union(Db.Table('customers').Select(['name', 'votes']).Where('id', 1))
    .OrderByRaw('votes * ? desc', [2]).Limit(2)), 'beatriz,Álvaro', 'UNION sorted by an expression');
  Check(Db.Table('customers').Where('id', 1).UnionAll(Db.Table('customers').Where('id', '<', 3).OrderByDesc('id').Limit(1)).Count = 2, 'UNION ALL with its own limit');
  Same(Names(Db.Table('customers').Select(['name']).SelectRaw('votes * 2 as twice').Where('id', '>', 0).OrWhere('id', 0).Having('twice', '>', 5).OrderBy('id')),
    'José,Álvaro,beatriz', 'HAVING without GROUP BY');
  Same(ListOf(Db.Table('orders').Select(['customer_id']).SelectRaw('sum(total) as total').GroupBy(['customer_id']).Having('total', '>', 5).OrderBy('customer_id').Pluck('customer_id')),
    '1,2', 'HAVING with GROUP BY');
  Check(Db.Table('orders').Sum('total') = 158.5, 'sum');

  Before := Names(Db.Table('customers').InRandomOrder(7));
  After := Names(Db.Table('customers').InRandomOrder(7));
  Check((Before = After) and (Length(Before) = Length(Names(Db.Table('customers').InRandomOrder))), 'random order with a seed repeats');

  Db.Table('customers').Where('id', 1).Update(['options', '{"theme":"dark","tags":["a","b"],"on":true,"n":5,"deep":{"x":"Y"}}']);
  Check((Db.Table('customers').Where('options->theme', 'dark').Count = 1) and (Db.Table('customers').Where('options->on', True).Count = 1) and
    (Db.Table('customers').Where('options->on', False).Count = 0) and (Db.Table('customers').Where('options->n', '>', 4).Count = 1) and
    (Db.Table('customers').Where('options->deep->x', 'Y').Count = 1), 'JSON path in where');
  Check((Db.Table('customers').WhereJsonContains('options->tags', 'a').Count = 1) and (Db.Table('customers').WhereJsonContains('options->tags', ['a', 'b']).Count = 1) and
    (Db.Table('customers').WhereJsonContains('options->tags', ['a', 'z']).Count = 0) and (Db.Table('customers').WhereJsonLength('options->tags', 2).Count = 1) and
    (Db.Table('customers').WhereJsonContainsKey('options->deep->x').Count = 1) and (Db.Table('customers').WhereJsonContainsKey('options->deep->z').Count = 0), 'JSON contains, length and key');
  Db.Table('customers').Where('id', 1).Update(['options->theme', 'light', 'options->on', False]);
  Json := ParseJson(One('SELECT options FROM customers WHERE id = 1'));
  Check((Json.Get('theme').AsString = 'light') and (Json.Get('on').Kind = jkBool) and (Json.Get('n').AsInt = 5), 'JSON path in update');

  Same(One('SELECT CONCAT(name, ''-'', votes) FROM customers WHERE id = 1'), 'José-3', 'CONCAT');
  Same(One('SELECT CONCAT_WS(''/'', name, NULL, IF(votes > 2, ''many'', ''few'')) FROM customers WHERE id = 1'), 'José/many', 'CONCAT_WS and IF');
  Same(One('SELECT DATE_FORMAT(seen, ''%d/%m/%Y %H:%i'') FROM customers WHERE id = 1'), '02/01/2026 10:00', 'DATE_FORMAT');
  Same(One('SELECT YEAR(seen) + MONTH(seen) + DAY(seen) + HOUR(seen) FROM customers WHERE id = 1'), '2039', 'YEAR, MONTH, DAY and HOUR');
  Same(One('SELECT UPPER(name) FROM customers WHERE id = 1') + One('SELECT CHAR_LENGTH(name) FROM customers WHERE id = 1'), 'JOSÉ4', 'UPPER and CHAR_LENGTH');
  Check((One('SELECT DATEDIFF(''2026-03-01'', ''2026-02-01'')') = '28') and (Abs(Db.Scalar('SELECT NOW()').AsDateTime - LocalTimeToUniversal(Now)) < 1 / 24 / 60), 'DATEDIFF and NOW');
end;

{ ---------- writing ---------- }

procedure Writes;
var
  Id: Int64;
begin
  Check(Db.Table('orders').Join('customers', 'customers.id', '=', 'orders.customer_id').Where('customers.name', 'jose').Where('orders.total', '>', 60)
    .Update(['orders.status', 'big', 'orders.total', Db.Raw('orders.total + customers.votes')]) = 1, 'UPDATE with JOIN: rows');
  Same(ListOf(Db.Table('orders').OrderBy('id').Pluck('total')) + '|' + ListOf(Db.Table('orders').Where('status', 'big').Pluck('id')), '103.00,50.50,7.00,1.00|1', 'UPDATE with JOIN');
  Check(Db.Table('orders as o').LeftJoin('items as i', 'i.order_id', '=', 'o.id').WhereNull('i.id').Where('o.total', '>', 1).Update(['status', 'empty']) = 1, 'UPDATE with LEFT JOIN');
  Check(Db.Table('orders').Where('id', '>', 0).OrderByDesc('total').Limit(1).Update(['status', 'top']) = 1, 'UPDATE with ORDER BY and LIMIT');
  Same(ListOf(Db.Table('orders').OrderBy('id').Pluck('status')), 'top,open,empty,open', 'the right rows changed');
  Check(Db.Table('orders').Join('customers', 'customers.id', '=', 'orders.customer_id').Where('customers.name', 'beatriz').Delete = 1, 'DELETE with JOIN');
  Check(Db.Table('orders').Where('id', '>', 0).OrderBy('id', 'desc').Limit(1).Delete = 1, 'DELETE with LIMIT');

  { the unique key is email, whatever is given as key }
  Db.Table('customers').Upsert([['name', 'Zeca B', 'email', 'zeca@x.com', 'votes', 8], ['name', 'Rui', 'email', 'rui@x.com', 'votes', 1]], ['email'], ['name', 'votes']);
  Same(Db.Table('customers').WhereIn('email', ['zeca@x.com', 'rui@x.com']).OrderBy('id').Pluck('votes', 'name').AsString, '{"Zeca B":8,"Rui":1}', 'Upsert');
  Check(Db.Table('customers').InsertOrIgnore([['name', 'x', 'email', 'rui@x.com'], ['name', 'Lia', 'email', 'lia@x.com']]) = 1, 'InsertOrIgnore');
  Id := Db.Table('customers').InsertGetId(['name', 'Eva', 'email', 'eva@x.com']);
  Check((Id > 0) and (Db.Table('customers').Where('id', Id).Value('name').AsText = 'Eva'), 'InsertGetId');
  Check(Db.Table('customers').Where('id', Id).Update(['name', 'Eva']) = 1, 'updating to the same value counts the row');
  Db.Table('customers').Where('id', Id).Increment('votes', 4);
  Check(Db.Table('customers').Where('id', Id).Value('votes').AsInt = 4, 'Increment');

  Db.BeginTransaction;
  Db.Table('customers').Where('id', Id).Delete;
  Db.BeginTransaction;
  Db.Table('customers').AllRows.Delete;
  Db.Rollback;
  Check(Db.Table('customers').Count > 3, 'inner transaction undone');
  Db.Rollback;
  Check(Db.Table('customers').Where('id', Id).Exists, 'outer transaction undone');
  Db.Table('items').Truncate;
  Check((Db.Table('items').Count = 0) and (Db.Table('items').InsertGetId(['order_id', 1, 'qty', 1]) = 1), 'Truncate starts the numbers again');
end;

{ ---------- changes to tables ---------- }

procedure NullToRequired;
begin
  Schema.Table('customers').Str('about').Change;
end;

procedure DropKeyColumn;
begin
  Schema.Table('orders').DropColumn('customer_id');
end;

procedure InsertOrphan;
begin
  Db.Table('orders').Insert(['customer_id', 777, 'total', 1]);
end;

function Column(const Table, Name: string): string;
var
  Info: TColumnInfo;
begin
  Result := '';
  for Info in Schema.GetColumns(Table) do
    if Info.Name = Name then
    begin
      Result := Info.FullType;
      if Info.Nullable then Result := Result + ' null';
      if Info.HasDefault then Result := Result + ' default ' + Info.Default;
    end;
end;

function Indexes(const Table: string): string;
var
  Info: TIndexInfo;
  Col: string;
begin
  Result := '';
  for Info in Schema.GetIndexes(Table) do
  begin
    if Info.Primary then Continue;
    Result := Result + Info.Name + '(';
    for Col in Info.Columns do Result := Result + Col + ' ';
    Result := Trim(Result) + ') ';
  end;
  Result := Trim(Result);
end;

function Foreigns(const Table: string): string;
var
  Info: TForeignKeyInfo;
begin
  Result := '';
  for Info in Schema.GetForeignKeys(Table) do
    Result := Result + Info.Name + ':' + Info.Columns[0] + '>' + Info.ForeignTable + '.' + Info.ForeignColumns[0] + ' ' + Info.OnDelete + ' ';
  Result := Trim(Result);
end;

procedure Alters;
var
  Table: TBlueprint;
  Customers, Orders, Items: Int64;
begin
  Customers := Db.Table('customers').Count;
  Orders := Db.Table('orders').Count;
  Items := Db.Table('items').Count;
  Schema.Statement('CREATE VIEW best AS SELECT name FROM customers WHERE votes > 4');

  { the parent table changes with children pointing to it: no row may be lost }
  Table := Schema.Table('customers');
  Table.Str('name', 80).Nullable.Default('nobody').Change;
  Table.Str('nickname', 30);
  Table.Integer('level');
  Table.DateTime('joined').UseCurrent;
  Table.Integer('double_votes').StoredAs('votes * 2');
  Table.DropColumn('exact');
  Schema.Flush;
  Same(Column('customers', 'name') + '|' + Column('customers', 'nickname') + '|' + Column('customers', 'level') + '|' + Column('customers', 'exact'),
    'varchar(80) null default nobody|varchar(30)|int|', 'columns changed, added and dropped');
  Check((Db.Table('customers').Count = Customers) and (Db.Table('orders').Count = Orders) and (Db.Table('items').Count = Items) and (Orders > 0) and (Items > 0),
    'no row lost, here or in the tables that point to it');
  Same(Db.Table('customers').Where('id', 1).Select(['name', 'nickname', 'level', 'double_votes', 'credit']).First.AsString,
    '{"name":"José","nickname":"","level":0,"double_votes":6,"credit":10.50}', 'values kept, and the new ones filled in');
  Check(Db.Table('customers').WhereNull('joined').Count = 0, 'current date in the rows that existed');
  Same(Names(Db.Table('best').Where('name', 'Álvaro')), 'Álvaro', 'the view goes on working');
  Same(ErrorOf(@DuplicateEmail), 'EDb', 'NOT NULL column without a default is required');
  Same(ErrorOf(@InsertOrphan), 'EDbForeignKey', 'keys are enforced again');
  Same(ErrorOf(@NullToRequired), 'EDb', 'a column with NULL cannot become required');
  Check(Db.Table('customers').Count = Customers, 'an error halfway loses nothing');

  Same(Foreigns('orders'), 'orders_customer_id_foreign:customer_id>customers.id cascade', 'foreign key listed');
  Same(Indexes('orders'), 'orders_customer_id_foreign(customer_id)', 'the foreign key is indexed');
  Same(ErrorOf(@DropKeyColumn), 'EDb', 'a column in a foreign key cannot be dropped');
  Schema.Table('orders').DropForeign(['customer_id']);
  Schema.Flush;
  Same(Foreigns('orders'), '', 'foreign key dropped');
  Db.Table('orders').Insert(['customer_id', 777, 'total', 1]);
  Db.Table('orders').Where('customer_id', 777).Delete;
  Schema.Table('orders').Foreign('customer_id', 'my_key').References('id').On('customers').RestrictOnDelete;
  Schema.Flush;
  Same(Foreigns('orders'), 'my_key:customer_id>customers.id restrict', 'foreign key added, with a name of its own');
  Same(ErrorOf(@InsertOrphan), 'EDbForeignKey', 'and enforced');

  Table := Schema.Table('orders');
  Table.Index(['status', 'total']);
  Table.Index(['total'], 'by_total');
  Schema.Flush;
  Schema.Table('orders').RenameIndex('by_total', 'by_value');
  Schema.Table('orders').RenameColumn('status', 'state');
  Schema.Table('orders').DropColumn('total');
  Schema.Flush;
  Check((Pos('orders_status_total_index(state)', Indexes('orders')) > 0) and (Pos('by_value', Indexes('orders')) = 0), 'indexes follow the columns');
  Table := Schema.Table('orders');
  Table.DropIndex('orders_status_total_index');
  Table.DropForeign('my_key');
  Table.DropColumn('customer_id');
  Schema.Flush;

  Table := Schema.Create('pairs');
  Table.Integer('a');
  Table.Integer('b');
  Table.DateTime('touched').Nullable.UseCurrentOnUpdate;
  Schema.Flush;
  Db.Table('pairs').Insert([['a', 1, 'b', 1], ['a', 1, 'b', 2]]);
  Schema.Table('pairs').Primary(['a', 'b']);
  Schema.Flush;
  Check((Db.Table('pairs').InsertOrIgnore([['a', 1, 'b', 2]]) = 0) and (Db.Table('pairs').Count = 2), 'primary key added');
  Schema.Table('pairs').DropPrimary;
  Schema.Flush;
  Check(Db.Table('pairs').InsertOrIgnore([['a', 1, 'b', 2]]) = 1, 'primary key dropped');
  Db.Table('pairs').Where('b', 1).Update(['a', 5]);
  Check((Db.Table('pairs').WhereNotNull('touched').Count = 1), 'UseCurrentOnUpdate');

  Schema.Rename('pairs', 'couples');
  Check(Schema.HasTable('couples') and not Schema.HasTable('pairs') and Schema.HasColumn('couples', 'a'), 'Rename');
end;

{ ---------- threads, cache and dump ---------- }

procedure TWriter.Execute;
var
  I: Integer;
begin
  BeginScope;
  try
    try
      for I := 1 to 50 do
      begin
        Db.Table('counters').Where('id', 1).Increment('n');
        Db.BeginTransaction;
        Db.Table('counters').Insert(['n', Db.Table('counters').Where('id', 1).LockForUpdate.Value('n').AsInt]);
        Db.Commit;
      end;
    except
      on E: Exception do
      begin
        InterLockedIncrement(ThreadErrors);
        WriteLn('  ', E.ClassName, ': ', E.Message);
      end;
    end;
  finally
    EndScope;
  end;
end;

procedure Threads;
var
  Writers: array[1..8] of TWriter;
  Table: TBlueprint;
  I: Integer;
begin
  Table := Schema.Create('counters');
  Table.Id;
  Table.Integer('n');
  Schema.Flush;
  Db.Table('counters').Insert(['n', 0]);
  for I := 1 to 8 do Writers[I] := TWriter.Create(False);
  for I := 1 to 8 do
  begin
    Writers[I].WaitFor;
    Writers[I].Free;
  end;
  Check((ThreadErrors = 0) and (Db.Table('counters').Where('id', 1).Value('n').AsInt = 400) and (Db.Table('counters').Count = 401), '8 threads writing');
end;

procedure Dump;
var
  FileName, Before: string;
begin
  FileName := GetTempDir + 'fw_same_code.sql';
  Before := Column('customers', 'name') + Indexes('customers') + Foreigns('items');
  DumpSchemaTo(Schema, FileName, '');
  Schema.DropAllViews;
  Schema.DropAllTables;
  Check(Length(Schema.GetTables) = 0, 'DropAllTables');
  Db.Reserve;
  LoadSchemaFrom(Schema, FileName);
  Same(Column('customers', 'name') + Indexes('customers') + Foreigns('items'), Before, 'schema:dump and back');
  DeleteFile(FileName);
end;

begin
  if Copy(ExtractFileName(GetEnvironmentVariable('DB_DATABASE')), 1, 9) <> 'fw_schema' then
  begin
    WriteLn('This test wipes the database: use a DB_DATABASE that starts with fw_schema');
    Halt(2);
  end;
  Db.ConfigureFromEnv;
  BeginScope;
  try
    Schema.DropAllViews;
    Schema.DropAllTables;
    Schema.Flush;
    Tables;
    Values;
    Queries;
    Writes;
    Alters;
    Threads;
    Dump;
  except
    on E: Exception do
    begin
      if E is EDb then WriteLn('       SQL: ', EDb(E).Sql);
      Same(E.ClassName + ': ' + E.Message, '', 'no unexpected error');
    end;
  end;
  EndScope;
  WriteLn(Checks, ' checks, ', Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
