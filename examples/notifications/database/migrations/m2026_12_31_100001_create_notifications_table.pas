unit m2026_12_31_100001_create_notifications_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateNotificationsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateNotificationsTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('notifications');
  Table.Uuid('id').Primary;
  Table.Str('type');
  Table.Morphs('notifiable');
  Table.Text('data');
  Table.Timestamp('read_at').Nullable;
  Table.Timestamps;
end;

procedure TCreateNotificationsTable.Down;
begin
  Schema.DropIfExists('notifications');
end;

initialization
  RegisterMigration('2026_12_31_100001_create_notifications_table', TCreateNotificationsTable);

end.
