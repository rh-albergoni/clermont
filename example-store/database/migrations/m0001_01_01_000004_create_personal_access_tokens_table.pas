unit m0001_01_01_000004_create_personal_access_tokens_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreatePersonalAccessTokensTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreatePersonalAccessTokensTable.Up;
var
  T: TBlueprint;
begin
  T := Schema.Create('personal_access_tokens');
  T.Id;
  T.Morphs('tokenable');
  T.Text('name');
  T.Str('token', 64).Unique;
  T.Text('abilities').Nullable;
  T.Timestamp('last_used_at').Nullable;
  T.Timestamp('expires_at').Nullable.Index;
  T.Timestamps;
end;

procedure TCreatePersonalAccessTokensTable.Down;
begin
  Schema.DropIfExists('personal_access_tokens');
end;

initialization
  RegisterMigration('0001_01_01_000004_create_personal_access_tokens_table', TCreatePersonalAccessTokensTable);

end.
