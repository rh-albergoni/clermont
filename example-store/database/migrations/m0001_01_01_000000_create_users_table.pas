unit m0001_01_01_000000_create_users_table;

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
  T: TBlueprint;
begin
  T := Schema.Create('users');
  T.Id;
  T.Str('name');
  T.Str('email').Unique;
  T.Timestamp('email_verified_at').Nullable;
  T.Str('password');
  T.RememberToken;
  T.Timestamps;
end;

procedure TCreateUsersTable.Down;
begin
  Schema.DropIfExists('users');
end;

initialization
  RegisterMigration('0001_01_01_000000_create_users_table', TCreateUsersTable);

end.
