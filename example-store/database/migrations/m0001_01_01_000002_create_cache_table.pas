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
  T: TBlueprint;
begin
  T := Schema.Create('cache');
  T.Str('key').Primary;
  T.MediumText('value');
  T.BigInteger('expiration').Index;

  T := Schema.Create('cache_locks');
  T.Str('key').Primary;
  T.Str('owner');
  T.BigInteger('expiration').Index;
end;

procedure TCreateCacheTable.Down;
begin
  Schema.DropIfExists('cache');
  Schema.DropIfExists('cache_locks');
end;

initialization
  RegisterMigration('0001_01_01_000002_create_cache_table', TCreateCacheTable);

end.
