unit m2026_12_31_100000_create_users_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateUsersTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateUsersTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('users');
  Table.Id;
  Table.Str('name');
  Table.Str('email').Unique;
  Table.Str('password');
  Table.Timestamps;
end;

procedure TCreateUsersTable.Down;
begin
  Schema.DropIfExists('users');
end;

initialization
  RegisterMigration('2026_12_31_100000_create_users_table', TCreateUsersTable);

end.
