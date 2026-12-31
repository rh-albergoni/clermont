unit m0001_01_01_000001_create_password_reset_tokens_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreatePasswordResetTokensTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreatePasswordResetTokensTable.Up;
var
  T: TBlueprint;
begin
  T := Schema.Create('password_reset_tokens');
  T.Str('email').Primary;
  T.Str('token');
  T.Timestamp('created_at').Nullable;
end;

procedure TCreatePasswordResetTokensTable.Down;
begin
  Schema.DropIfExists('password_reset_tokens');
end;

initialization
  RegisterMigration('0001_01_01_000001_create_password_reset_tokens_table', TCreatePasswordResetTokensTable);

end.
