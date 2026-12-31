unit m2026_12_31_083015_add_admin_to_users_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TAddAdminToUsersTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TAddAdminToUsersTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Table('users');
  Table.Boolean('admin').Default(False).After('password');
end;

procedure TAddAdminToUsersTable.Down;
var
  Table: TBlueprint;
begin
  Table := Schema.Table('users');
  Table.DropColumn('admin');
end;

initialization
  RegisterMigration('2026_12_31_083015_add_admin_to_users_table', TAddAdminToUsersTable);

end.
