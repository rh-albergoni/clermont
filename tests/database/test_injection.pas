{ Hostile names in every method that takes a column, table or relation, and parameter order
  in random nested queries. Needs a test MySQL in the DB_* variables. }
program test_injection;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Db.Driver, Clermont.Db, Clermont.Db.MySql, Clermont.Query, Clermont.Orm;

type
  TCustomer = class;
  TRole = class;
  TCustomer = class(TModel<TCustomer>)
  private FId: Int64; FName: string; FRoles: TCollection<TRole>;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Roles: TCollection<TRole> read FRoles;
  end;
  TRole = class(TModel<TRole>)
  private FId: Int64; FName: string;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

class procedure TCustomer.Configure(Model: TModelInfo); begin Model.Table('i_customers'); Model.Unguarded; Model.BelongsToMany('Roles', TRole).Table('i_customer_role'); end;
class procedure TRole.Configure(Model: TModelInfo); begin Model.Table('i_roles'); Model.Unguarded; end;

var
  Failures: Integer = 0;
  Commands: Integer = 0;

procedure Ok(Condition: Boolean; const Name: string; const Extra: string = '');
begin
  if Condition then WriteLn('ok    ', Name) else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;

procedure Account(const QueryExecuted: TQueryExecuted); begin Inc(Commands); end;

procedure Nothing(Rows: TJson); begin end;
function Table: TBuilder; begin Result := Db.Table('i_customers'); end;

{ Builds (and, for writes, executes) case Index with name Item }
procedure Scenario(Index: Integer; const Item: string);
var Builder: TBuilder; Query: TQuery<TCustomer>; Customer: TCustomer;
begin
  Builder := Table; Query := TCustomer.Query;
  case Index of
    0: Builder := Db.Table(Item);
    1: Builder.Where(Item, 1);
    2: Builder.Where('id', Item, 1);
    3: Builder.OrWhere(Item, '=', 1);
    4: Builder.WhereNot(Item, 1);
    5: Builder.WhereIn(Item, [1, 2]);
    6: Builder.WhereNotIn(Item, [1]);
    7: Builder.WhereNull(Item);
    8: Builder.WhereNotNull(Item);
    9: Builder.WhereBetween(Item, 1, 2);
    10: Builder.WhereBetweenColumns('id', [Item, 'name']);
    11: Builder.WhereColumn(Item, 'id');
    12: Builder.WhereColumn('id', Item, 'name');
    13: Builder.WhereColumn('id', '=', Item);
    14: Builder.WhereDate(Item, '2026-01-01');
    15: Builder.WhereYear(Item, 2026);
    16: Builder.WhereLike(Item, 'a%');
    17: Builder.WhereContains(Item, 'a');
    18: Builder.WhereJsonContains(Item, 1);
    19: Builder.WhereJsonLength(Item, 1);
    20: Builder.WhereJsonContainsKey(Item);
    21: Builder.WhereFullText([Item], 'a');
    22: Builder.WhereAny([Item, 'id'], '=', 1);
    23: Builder.WhereNullSafeEquals(Item, 1);
    24: Builder.WherePast(Item);
    25: Builder.WhereToday(Item);
    26: Builder.WhereValueBetween(1, [Item, 'id']);
    27: Builder.Select([Item]);
    28: Builder.AddSelect([Item]);
    29: Builder.SelectSub(Table.Select(['id']), Item);
    30: Builder.OrderBy(Item);
    31: Builder.OrderBy('id', Item);
    32: Builder.OrderByDesc(Item);
    33: Builder.Latest(Item);
    34: Builder.Reorder(Item);
    35: Builder.InOrderOf(Item, [1, 2]);
    36: Builder.GroupBy([Item]);
    37: Builder.Having(Item, '>', 1);
    38: Builder.Having('id', Item, 1);
    39: Builder.HavingBetween(Item, 1, 2);
    40: Builder.HavingNull(Item);
    41: Builder.Join(Item, 'i_customers.id', 'i_roles.id');
    42: Builder.Join('i_roles', Item, 'i_roles.id');
    43: Builder.Join('i_roles', 'i_customers.id', Item, 'i_roles.id');
    44: Builder.CrossJoin(Item);
    45: Builder.JoinSub(Table, Item, JoinOn('i_customers.id', 'x.id'));
    46: Builder.Join('i_roles', JoinOn('i_customers.id', 'i_roles.id').Where(Item, 1));
    47: Builder.Join('i_roles', JoinOn('i_customers.id', 'i_roles.id').WhereIn(Item, [1]));
    48: Builder := Db.FromSub(Table, Item);
    49: Builder.Count(Item);
    50: Builder.Sum(Item);
    51: Builder.Max(Item);
    52: Builder.Value(Item);
    53: Builder.Pluck(Item);
    54: Builder.Pluck('id', Item);
    55: Builder.Insert([Item, 1]);
    56: Builder.Insert([[Item, 1], [Item, 2]]);
    57: Builder.InsertOrIgnore([Item, 1]);
    58: Builder.InsertUsing([Item], Table.Select(['id']));
    59: Builder.Upsert([['id', 1, 'name', 'a']], ['id'], [Item]);
    60: Builder.Upsert([['id', 1, Item, 'a']], ['id']);
    61: Builder.Where('id', 1).Update([Item, 1]);
    62: Builder.Where('id', 1).Increment(Item);
    63: Builder.Where('id', 1).IncrementEach([Item, 1]);
    64: Builder.Where('id', 1).Update(Obj([Item, 1]));
    65: Builder.UpdateOrInsert([Item, 1], ['name', 'a']);
    66: Builder.ChunkById(10, Nothing, Item);
    67: Builder.CursorPaginate(5, '', Item);
    { model }
    70: Query.Where(Item, 1);
    71: Query.OrderBy(Item);
    72: Query.WhereHas(Item);
    73: Query.WithCount(Item);
    74: Query.WithSum('roles', Item);
    75: Query.WhereRelation('roles', Item, 1);
    76: Query.WhereRelation('roles', 'id', Item, 1);
    77: Query.Include(Item).Get;
    78: Query.Include('roles:id,' + Item).Get;
    79: Query.Has('roles', Item, 1);
    80: Query.Select([Item]);
    81: Query.WithAttributes([Item, 1]);
    82: TCustomer.Make([Item, 1]);
    83: TCustomer.FirstWhere(Item, 1);
    84: TCustomer.Upsert([['name', 'a']], ['id'], [Item]);
    85: TCustomer.UpdateOrCreate([Item, 1], ['name', 'b']);
    86: TCustomer.ResolveRouteBinding('1', Item);
    { pivot }
    90..95:
      begin
        Customer := TCustomer.Find(1);
        case Index of
          90: Customer.Related<TRole>('roles').WherePivot(Item, 1).Get;
          91: Customer.Related<TRole>('roles').OrderByPivot(Item).Get;
          92: Customer.Related<TRole>('roles').Attach(1, [Item, 1]);
          93: Customer.Related<TRole>('roles').UpdateExistingPivot(1, [Item, 1]);
          94: Customer.Related<TRole>('roles').WherePivotIn(Item, [1]).Get;
          95: Customer.Related<TRole>('roles').OrderByPivot('role_id', Item).Get;
        end;
        Exit;
      end;
  else
    raise Exception.Create('no case');
  end;
  if (Index < 49) then Builder.ToSql else if (Index >= 70) and (Index <= 81) then Query.ToSql;
end;

procedure Names;
const
  Hostile: array[0..7] of string = ('id` = 1 or 1=1 -- ', 'id; drop table i_customers', 'id''', '1) union select 1 -- ', 'name->a'') or 1=1 -- ',
    'i_customers.id`', 'i'#0'd', 'a->"x');
var K, Hash, Before, Used: Integer; Blocked: Boolean; BadList: string;
begin
  BadList := ''; Used := 0;
  for K := 0 to 95 do
  begin
    if (K in [68, 69]) or (K in [87..89]) then Continue;
    for Hash := 0 to High(Hostile) do
    begin
      { 67: the name only goes to the URL. 82: Make ignores what is not a field, no SQL }
      if K in [67, 82] then Continue;
      Inc(Used);
      Before := Commands; Blocked := False;
      BeginScope;
      try
        try Scenario(K, Hostile[Hash]); except on E: EDb do ; on E: EAccessViolation do BadList := BadList + ' AV' + IntToStr(K); on E: Exception do Blocked := True; end;
        if not Blocked then BadList := BadList + Format(' %d/%d', [K, Hash])
        else if (K < 90) and (Commands > Before) and (K <> 77) and (K <> 78) then BadList := BadList + Format(' executed %d/%d', [K, Hash]);
      finally
        EndScope;
      end;
    end;
  end;
  Ok(BadList = '', IntToStr(Used) + ' uses of a hostile name blocked before the database', BadList);
end;

{ ---- parameter order: each column p_N is compared with the value N ---- }

var
  Next: Integer;

function NextId: Integer; begin Inc(Next); Result := Next; end;
function Cp(Index: Integer): string; begin Result := 'p_' + IntToStr(Index); end;

function Draw(Level: Integer): TBuilder;
var I, Value, Times: Integer;
begin
  Result := Db.Table('t' + IntToStr(Random(3)));
  Times := 1 + Random(6);
  for I := 1 to Times do
  begin
    Value := NextId;
    case Random(16) of
      0: Result.Where(Cp(Value), Value);
      1: Result.OrWhere(Cp(Value), '>', Value);
      2: Result.SelectRaw('p_' + IntToStr(Value) + ' = ?', [Value]);
      3: Result.HavingRaw('p_' + IntToStr(Value) + ' = ?', [Value]);
      4: Result.OrderByRaw('p_' + IntToStr(Value) + ' = ?', [Value]);
      5: Result.GroupByRaw('p_' + IntToStr(Value) + ' = ?', [Value]);
      6: Result.Join('u', JoinOn('u.id', 'x.id').Where(Cp(Value), Value));
      7: Result.WhereGroup.Where(Cp(Value), Value).OrWhereIn('p_' + IntToStr(Value), [Value]).EndGroup;
      8: Result.Having(Cp(Value), '<', Value);
      9: Result.WhereBetween(Cp(Value), Value, Value);
      10: if Level > 0 then Result.WhereExists(Draw(Level - 1));
      11: if Level > 0 then Result.WhereIn('z', Draw(Level - 1));
      12: if Level > 0 then Result.JoinSub(Draw(Level - 1), 's' + IntToStr(Value), JoinOn('a', 'b').Where(Cp(Value), Value));
      13: if Level > 0 then Result.SelectSub(Draw(Level - 1), 'c' + IntToStr(Value));
      14: if Level > 0 then Result.Union(Draw(Level - 1));
      15: if Level > 0 then Result.OrderBy(Draw(Level - 1));
    end;
  end;
end;

{ every "p_N <op> value" in the SQL with values must have value = N }
function Verify(const Text: string; out HowMany: Integer): Boolean;
var Index, Left, Right: Integer;
begin
  HowMany := 0; Result := True; Index := 1;
  while Index < Length(Text) - 2 do
  begin
    if (Text[Index] = 'p') and (Text[Index + 1] = '_') then
    begin
      Inc(Index, 2); Left := 0;
      while Text[Index] in ['0'..'9'] do begin Left := Left * 10 + Ord(Text[Index]) - 48; Inc(Index); end;
      while (Index <= Length(Text)) and not (Text[Index] in ['0'..'9', 'p']) do Inc(Index);
      Right := 0;
      while (Index <= Length(Text)) and (Text[Index] in ['0'..'9']) do begin Right := Right * 10 + Ord(Text[Index]) - 48; Inc(Index); end;
      if Left <> Right then Exit(False);
      Inc(HowMany);
    end
    else Inc(Index);
  end;
end;

procedure Sort;
var I, Index, Total, BadList: Integer; Builder: TBuilder; Sql, Faulty: string; Bindings: TDbValues; Marks, J: Integer;
begin
  RandSeed := 20261231; Total := 0; BadList := 0; Faulty := '';
  for I := 1 to 20000 do
  begin
    BeginScope;
    Next := 0;
    Builder := Draw(3);
    Sql := Builder.ToSql; Bindings := Builder.GetBindings;
    Marks := 0; for J := 1 to Length(Sql) do if Sql[J] = '?' then Inc(Marks);
    if (Marks <> Length(Bindings)) or not Verify(Builder.ToRawSql, Index) or (Builder.ToSql <> Sql) then begin Inc(BadList); if Faulty = '' then Faulty := Builder.ToRawSql; end
    else Inc(Total, Index);
    EndScope;
  end;
  Ok((BadList = 0) and (Total > 50000), 'parameter order in 20 thousand nested queries (' + IntToStr(Total) + ' comparisons)', IntToStr(BadList) + ' ' + Copy(Faulty, 1, 1500));
end;

begin
  Db.ConfigureFromEnv;
  BeginScope;
  Db.Statement('DROP TABLE IF EXISTS i_customers, i_roles, i_customer_role');
  Db.Statement('CREATE TABLE i_customers (id bigint auto_increment primary key, name varchar(80))');
  Db.Statement('CREATE TABLE i_roles (id bigint auto_increment primary key, name varchar(80))');
  Db.Statement('CREATE TABLE i_customer_role (customer_id bigint, role_id bigint)');
  TCustomer.New(['name', 'Anna']); TRole.New(['name', 'x']);
  Db.Listen(Account);
  Names;
  Sort;
  EndScope;
  ReleaseThreadScope;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then ExitCode := 1;
end.
