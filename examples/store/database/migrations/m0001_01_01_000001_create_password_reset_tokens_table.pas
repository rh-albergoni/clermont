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
  Table: TBlueprint;
begin
  Table := Schema.Create('password_reset_tokens');
  Table.Str('email').Primary;
  Table.Str('token');
  Table.Timestamp('created_at').Nullable;
end;

procedure TCreatePasswordResetTokensTable.Down;
begin
  Schema.DropIfExists('password_reset_tokens');
end;

initialization
  RegisterMigration('0001_01_01_000001_create_password_reset_tokens_table', TCreatePasswordResetTokensTable);

end.
