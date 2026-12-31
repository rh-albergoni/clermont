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
  Table: TBlueprint;
begin
  Table := Schema.Create('personal_access_tokens');
  Table.Id;
  Table.Morphs('tokenable');
  Table.Text('name');
  Table.Str('token', 64).Unique;
  Table.Text('abilities').Nullable;
  Table.Timestamp('last_used_at').Nullable;
  Table.Timestamp('expires_at').Nullable.Index;
  Table.Timestamps;
end;

procedure TCreatePersonalAccessTokensTable.Down;
begin
  Schema.DropIfExists('personal_access_tokens');
end;

initialization
  RegisterMigration('0001_01_01_000004_create_personal_access_tokens_table', TCreatePersonalAccessTokensTable);

end.
