unit m2026_12_31_100003_create_comments_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateCommentsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateCommentsTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('comments');
  Table.Id;
  Table.ForeignId('post_id').Constrained.CascadeOnDelete;
  Table.ForeignId('user_id').Constrained.CascadeOnDelete;
  Table.Text('body');
  Table.Timestamps;
end;

procedure TCreateCommentsTable.Down;
begin
  Schema.DropIfExists('comments');
end;

initialization
  RegisterMigration('2026_12_31_100003_create_comments_table', TCreateCommentsTable);

end.
