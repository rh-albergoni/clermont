{ Connects the unique and exists rules to the database (Clermont.Db). Just list this unit in your program. }
unit Clermont.Validation.Db;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Db, Clermont.Db.Driver, Clermont.Validation.Compile, Clermont.Validation;

{ how many distinct values of Column exist among Values, given the conditions }
function CountPresent(const Q: TPresenceQuery): Int64;

implementation

{ Names come from the rules, which the programmer writes; even so, only what looks like a name gets through }
function Name(const S: string): string;
var
  C: Char;
begin
  if (S = '') or (Length(S) > 64) then
    raise EValidationRule.Create('Invalid table or column name in validation: ' + S);
  for C in S do
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
      raise EValidationRule.Create('Invalid table or column name in validation: ' + S);
  Result := Db.Dialect.Quote(S);
end;

function CountPresent(const Q: TPresenceQuery): Int64;
var
  Sql, Column: string;
  P: TDbValues;
  N, I: Integer;

  procedure Param(const S: string);
  begin
    if N = Length(P) then SetLength(P, N * 2 + 8);
    P[N] := S;
    Inc(N);
  end;

  { (?, ?, ...). The count goes up to the next power of 2, repeating the last value:
    fewer distinct statements for the database to prepare }
  procedure List(const Values: array of string);
  var
    K, Size: Integer;
  begin
    if Length(Values) = 0 then raise EValidationRule.Create('Empty list in validation');
    Size := 1;
    while Size < Length(Values) do Size := Size * 2;
    Sql := Sql + ' (';
    for K := 0 to Size - 1 do
    begin
      if K > 0 then Sql := Sql + ',?' else Sql := Sql + '?';
      if K <= High(Values) then Param(Values[K]) else Param(Values[High(Values)]);
    end;
    Sql := Sql + ')';
  end;

begin
  P := nil;
  N := 0;
  if Length(Q.Values) = 0 then Exit(0);
  Column := Name(Q.Column);
  if Length(Q.Values) = 1 then
  begin
    Sql := 'SELECT 1 FROM ' + Name(Q.Table) + ' WHERE ' + Column + ' = ?';
    Param(Q.Values[0]);
  end
  else
  begin
    Sql := 'SELECT COUNT(DISTINCT ' + Column + ') FROM ' + Name(Q.Table) + ' WHERE ' + Column + ' IN';
    List(Q.Values);
  end;
  if Q.HasIgnore then
  begin
    Sql := Sql + ' AND ' + Name(Q.IgnoreColumn) + ' <> ?';
    Param(Q.IgnoreId);
  end;
  for I := 0 to High(Q.Wheres) do
  begin
    Sql := Sql + ' AND ' + Name(Q.Wheres[I].Column);
    case Q.Wheres[I].Op of
      whNull: Sql := Sql + ' IS NULL';
      whNotNull: Sql := Sql + ' IS NOT NULL';
      whEqual, whNot:
        begin
          if Q.Wheres[I].Op = whEqual then Sql := Sql + ' = ?' else Sql := Sql + ' <> ?';
          Param(Q.Wheres[I].Values[0]);
        end;
      whIn, whNotIn:
        begin
          if Q.Wheres[I].Op = whIn then Sql := Sql + ' IN' else Sql := Sql + ' NOT IN';
          List(Q.Wheres[I].Values);
        end;
    end;
  end;
  if Length(Q.Values) = 1 then Sql := Sql + ' LIMIT 1';
  SetLength(P, N);
  Result := Db.Scalar(Sql, P).AsInt;
end;

initialization
  PresenceVerifier := @CountPresent;

end.
