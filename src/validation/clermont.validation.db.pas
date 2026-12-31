{ Connects the unique and exists rules to the database (Clermont.Db). Just list this unit in your program. }
unit Clermont.Validation.Db;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Db, Clermont.Db.Driver, Clermont.Validation.Compile, Clermont.Validation;

{ how many distinct values of Column exist among Values, given the conditions }
function CountPresent(const PresenceQuery: TPresenceQuery): Int64;

implementation

{ Names come from the rules, which the programmer writes; even so, only what looks like a name gets through }
function Name(const Text: string): string;
var
  Character: Char;
begin
  if (Text = '') or (Length(Text) > 64) then
    raise EValidationRule.Create('Invalid table or column name in validation: ' + Text);
  for Character in Text do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
      raise EValidationRule.Create('Invalid table or column name in validation: ' + Text);
  Result := Db.Dialect.Quote(Text);
end;

function CountPresent(const PresenceQuery: TPresenceQuery): Int64;
var
  Sql, Column: string;
  Params: TDbValues;
  Count, I: Integer;

  procedure Param(const Text: string);
  begin
    if Count = Length(Params) then SetLength(Params, Count * 2 + 8);
    Params[Count] := Text;
    Inc(Count);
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
  Params := nil;
  Count := 0;
  if Length(PresenceQuery.Values) = 0 then Exit(0);
  Column := Name(PresenceQuery.Column);
  if Length(PresenceQuery.Values) = 1 then
  begin
    Sql := 'SELECT 1 FROM ' + Name(PresenceQuery.Table) + ' WHERE ' + Column + ' = ?';
    Param(PresenceQuery.Values[0]);
  end
  else
  begin
    Sql := 'SELECT COUNT(DISTINCT ' + Column + ') FROM ' + Name(PresenceQuery.Table) + ' WHERE ' + Column + ' IN';
    List(PresenceQuery.Values);
  end;
  if PresenceQuery.HasIgnore then
  begin
    Sql := Sql + ' AND ' + Name(PresenceQuery.IgnoreColumn) + ' <> ?';
    Param(PresenceQuery.IgnoreId);
  end;
  for I := 0 to High(PresenceQuery.Wheres) do
  begin
    Sql := Sql + ' AND ' + Name(PresenceQuery.Wheres[I].Column);
    case PresenceQuery.Wheres[I].Op of
      whNull: Sql := Sql + ' IS NULL';
      whNotNull: Sql := Sql + ' IS NOT NULL';
      whEqual, whNot:
        begin
          if PresenceQuery.Wheres[I].Op = whEqual then Sql := Sql + ' = ?' else Sql := Sql + ' <> ?';
          Param(PresenceQuery.Wheres[I].Values[0]);
        end;
      whIn, whNotIn:
        begin
          if PresenceQuery.Wheres[I].Op = whIn then Sql := Sql + ' IN' else Sql := Sql + ' NOT IN';
          List(PresenceQuery.Wheres[I].Values);
        end;
    end;
  end;
  if Length(PresenceQuery.Values) = 1 then Sql := Sql + ' LIMIT 1';
  SetLength(Params, Count);
  Result := Db.Scalar(Sql, Params).AsInt;
end;

initialization
  PresenceVerifier := @CountPresent;

end.
