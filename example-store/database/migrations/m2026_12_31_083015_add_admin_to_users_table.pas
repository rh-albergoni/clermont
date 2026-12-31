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
  T: TBlueprint;
begin
  T := Schema.Table('users');
  T.Boolean('admin').Default(False).After('password');
end;

procedure TAddAdminToUsersTable.Down;
var
  T: TBlueprint;
begin
  T := Schema.Table('users');
  T.DropColumn('admin');
end;

initialization
  RegisterMigration('2026_12_31_083015_add_admin_to_users_table', TAddAdminToUsersTable);

end.
