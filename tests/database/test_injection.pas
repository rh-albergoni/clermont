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
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Roles: TCollection<TRole> read FRoles;
  end;
  TRole = class(TModel<TRole>)
  private FId: Int64; FName: string;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

class procedure TCustomer.Configure(M: TModelInfo); begin M.Table('i_customers'); M.Unguarded; M.BelongsToMany('Roles', TRole).Table('i_customer_role'); end;
class procedure TRole.Configure(M: TModelInfo); begin M.Table('i_roles'); M.Unguarded; end;

var
  Failures: Integer = 0;
  Commands: Integer = 0;

procedure Ok(C: Boolean; const N: string; const Extra: string = '');
begin
  if C then WriteLn('ok    ', N) else begin WriteLn('FAILURE ', N, '  ', Extra); Inc(Failures); end;
end;

procedure Account(const E: TQueryExecuted); begin Inc(Commands); end;

procedure Nothing(Rows: TJson); begin end;
function T: TBuilder; begin Result := Db.Table('i_customers'); end;

{ Builds (and, for writes, executes) case K with name X }
procedure Scenario(K: Integer; const X: string);
var Q: TBuilder; M: TQuery<TCustomer>; C: TCustomer;
begin
  Q := T; M := TCustomer.Query;
  case K of
    0: Q := Db.Table(X);
    1: Q.Where(X, 1);
    2: Q.Where('id', X, 1);
    3: Q.OrWhere(X, '=', 1);
    4: Q.WhereNot(X, 1);
    5: Q.WhereIn(X, [1, 2]);
    6: Q.WhereNotIn(X, [1]);
    7: Q.WhereNull(X);
    8: Q.WhereNotNull(X);
    9: Q.WhereBetween(X, 1, 2);
    10: Q.WhereBetweenColumns('id', [X, 'name']);
    11: Q.WhereColumn(X, 'id');
    12: Q.WhereColumn('id', X, 'name');
    13: Q.WhereColumn('id', '=', X);
    14: Q.WhereDate(X, '2026-01-01');
    15: Q.WhereYear(X, 2026);
    16: Q.WhereLike(X, 'a%');
    17: Q.WhereContains(X, 'a');
    18: Q.WhereJsonContains(X, 1);
    19: Q.WhereJsonLength(X, 1);
    20: Q.WhereJsonContainsKey(X);
    21: Q.WhereFullText([X], 'a');
    22: Q.WhereAny([X, 'id'], '=', 1);
    23: Q.WhereNullSafeEquals(X, 1);
    24: Q.WherePast(X);
    25: Q.WhereToday(X);
    26: Q.WhereValueBetween(1, [X, 'id']);
    27: Q.Select([X]);
    28: Q.AddSelect([X]);
    29: Q.SelectSub(T.Select(['id']), X);
    30: Q.OrderBy(X);
    31: Q.OrderBy('id', X);
    32: Q.OrderByDesc(X);
    33: Q.Latest(X);
    34: Q.Reorder(X);
    35: Q.InOrderOf(X, [1, 2]);
    36: Q.GroupBy([X]);
    37: Q.Having(X, '>', 1);
    38: Q.Having('id', X, 1);
    39: Q.HavingBetween(X, 1, 2);
    40: Q.HavingNull(X);
    41: Q.Join(X, 'i_customers.id', 'i_roles.id');
    42: Q.Join('i_roles', X, 'i_roles.id');
    43: Q.Join('i_roles', 'i_customers.id', X, 'i_roles.id');
    44: Q.CrossJoin(X);
    45: Q.JoinSub(T, X, JoinOn('i_customers.id', 'x.id'));
    46: Q.Join('i_roles', JoinOn('i_customers.id', 'i_roles.id').Where(X, 1));
    47: Q.Join('i_roles', JoinOn('i_customers.id', 'i_roles.id').WhereIn(X, [1]));
    48: Q := Db.FromSub(T, X);
    49: Q.Count(X);
    50: Q.Sum(X);
    51: Q.Max(X);
    52: Q.Value(X);
    53: Q.Pluck(X);
    54: Q.Pluck('id', X);
    55: Q.Insert([X, 1]);
    56: Q.Insert([[X, 1], [X, 2]]);
    57: Q.InsertOrIgnore([X, 1]);
    58: Q.InsertUsing([X], T.Select(['id']));
    59: Q.Upsert([['id', 1, 'name', 'a']], ['id'], [X]);
    60: Q.Upsert([['id', 1, X, 'a']], ['id']);
    61: Q.Where('id', 1).Update([X, 1]);
    62: Q.Where('id', 1).Increment(X);
    63: Q.Where('id', 1).IncrementEach([X, 1]);
    64: Q.Where('id', 1).Update(Obj([X, 1]));
    65: Q.UpdateOrInsert([X, 1], ['name', 'a']);
    66: Q.ChunkById(10, Nothing, X);
    67: Q.CursorPaginate(5, '', X);
    { model }
    70: M.Where(X, 1);
    71: M.OrderBy(X);
    72: M.WhereHas(X);
    73: M.WithCount(X);
    74: M.WithSum('roles', X);
    75: M.WhereRelation('roles', X, 1);
    76: M.WhereRelation('roles', 'id', X, 1);
    77: M.Include(X).Get;
    78: M.Include('roles:id,' + X).Get;
    79: M.Has('roles', X, 1);
    80: M.Select([X]);
    81: M.WithAttributes([X, 1]);
    82: TCustomer.Make([X, 1]);
    83: TCustomer.FirstWhere(X, 1);
    84: TCustomer.Upsert([['name', 'a']], ['id'], [X]);
    85: TCustomer.UpdateOrCreate([X, 1], ['name', 'b']);
    86: TCustomer.ResolveRouteBinding('1', X);
    { pivot }
    90..95:
      begin
        C := TCustomer.Find(1);
        case K of
          90: C.Related<TRole>('roles').WherePivot(X, 1).Get;
          91: C.Related<TRole>('roles').OrderByPivot(X).Get;
          92: C.Related<TRole>('roles').Attach(1, [X, 1]);
          93: C.Related<TRole>('roles').UpdateExistingPivot(1, [X, 1]);
          94: C.Related<TRole>('roles').WherePivotIn(X, [1]).Get;
          95: C.Related<TRole>('roles').OrderByPivot('role_id', X).Get;
        end;
        Exit;
      end;
  else
    raise Exception.Create('no case');
  end;
  if (K < 49) then Q.ToSql else if (K >= 70) and (K <= 81) then M.ToSql;
end;

procedure Names;
const
  Hostile: array[0..7] of string = ('id` = 1 or 1=1 -- ', 'id; drop table i_customers', 'id''', '1) union select 1 -- ', 'name->a'') or 1=1 -- ',
    'i_customers.id`', 'i'#0'd', 'a->"x');
var K, H, Before, Used: Integer; Blocked: Boolean; BadList: string;
begin
  BadList := ''; Used := 0;
  for K := 0 to 95 do
  begin
    if (K in [68, 69]) or (K in [87..89]) then Continue;
    for H := 0 to High(Hostile) do
    begin
      { 67: the name only goes to the URL. 82: Make ignores what is not a field, no SQL }
      if K in [67, 82] then Continue;
      Inc(Used);
      Before := Commands; Blocked := False;
      BeginScope;
      try
        try Scenario(K, Hostile[H]); except on E: EDb do ; on E: EAccessViolation do BadList := BadList + ' AV' + IntToStr(K); on E: Exception do Blocked := True; end;
        if not Blocked then BadList := BadList + Format(' %d/%d', [K, H])
        else if (K < 90) and (Commands > Before) and (K <> 77) and (K <> 78) then BadList := BadList + Format(' executed %d/%d', [K, H]);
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

function N: Integer; begin Inc(Next); Result := Next; end;
function Cp(I: Integer): string; begin Result := 'p_' + IntToStr(I); end;

function Draw(Level: Integer): TBuilder;
var I, V, Times: Integer;
begin
  Result := Db.Table('t' + IntToStr(Random(3)));
  Times := 1 + Random(6);
  for I := 1 to Times do
  begin
    V := N;
    case Random(16) of
      0: Result.Where(Cp(V), V);
      1: Result.OrWhere(Cp(V), '>', V);
      2: Result.SelectRaw('p_' + IntToStr(V) + ' = ?', [V]);
      3: Result.HavingRaw('p_' + IntToStr(V) + ' = ?', [V]);
      4: Result.OrderByRaw('p_' + IntToStr(V) + ' = ?', [V]);
      5: Result.GroupByRaw('p_' + IntToStr(V) + ' = ?', [V]);
      6: Result.Join('u', JoinOn('u.id', 'x.id').Where(Cp(V), V));
      7: Result.WhereGroup.Where(Cp(V), V).OrWhereIn('p_' + IntToStr(V), [V]).EndGroup;
      8: Result.Having(Cp(V), '<', V);
      9: Result.WhereBetween(Cp(V), V, V);
      10: if Level > 0 then Result.WhereExists(Draw(Level - 1));
      11: if Level > 0 then Result.WhereIn('z', Draw(Level - 1));
      12: if Level > 0 then Result.JoinSub(Draw(Level - 1), 's' + IntToStr(V), JoinOn('a', 'b').Where(Cp(V), V));
      13: if Level > 0 then Result.SelectSub(Draw(Level - 1), 'c' + IntToStr(V));
      14: if Level > 0 then Result.Union(Draw(Level - 1));
      15: if Level > 0 then Result.OrderBy(Draw(Level - 1));
    end;
  end;
end;

{ every "p_N <op> value" in the SQL with values must have value = N }
function Verify(const S: string; out HowMany: Integer): Boolean;
var I, A, B: Integer;
begin
  HowMany := 0; Result := True; I := 1;
  while I < Length(S) - 2 do
  begin
    if (S[I] = 'p') and (S[I + 1] = '_') then
    begin
      Inc(I, 2); A := 0;
      while S[I] in ['0'..'9'] do begin A := A * 10 + Ord(S[I]) - 48; Inc(I); end;
      while (I <= Length(S)) and not (S[I] in ['0'..'9', 'p']) do Inc(I);
      B := 0;
      while (I <= Length(S)) and (S[I] in ['0'..'9']) do begin B := B * 10 + Ord(S[I]) - 48; Inc(I); end;
      if A <> B then Exit(False);
      Inc(HowMany);
    end
    else Inc(I);
  end;
end;

procedure Sort;
var I, K, Total, BadList: Integer; Q: TBuilder; S, Faulty: string; P: TDbValues; Marks, J: Integer;
begin
  RandSeed := 20261231; Total := 0; BadList := 0; Faulty := '';
  for I := 1 to 20000 do
  begin
    BeginScope;
    Next := 0;
    Q := Draw(3);
    S := Q.ToSql; P := Q.GetBindings;
    Marks := 0; for J := 1 to Length(S) do if S[J] = '?' then Inc(Marks);
    if (Marks <> Length(P)) or not Verify(Q.ToRawSql, K) or (Q.ToSql <> S) then begin Inc(BadList); if Faulty = '' then Faulty := Q.ToRawSql; end
    else Inc(Total, K);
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
