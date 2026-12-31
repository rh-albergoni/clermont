unit m0001_01_01_000002_create_cache_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateCacheTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateCacheTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('cache');
  Table.Str('key').Primary;
  Table.MediumText('value');
  Table.BigInteger('expiration').Index;

  Table := Schema.Create('cache_locks');
  Table.Str('key').Primary;
  Table.Str('owner');
  Table.BigInteger('expiration').Index;
end;

procedure TCreateCacheTable.Down;
begin
  Schema.DropIfExists('cache');
  Schema.DropIfExists('cache_locks');
end;

initialization
  RegisterMigration('0001_01_01_000002_create_cache_table', TCreateCacheTable);

end.
