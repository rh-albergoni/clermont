unit m2026_12_31_100002_create_posts_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreatePostsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreatePostsTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('posts');
  Table.Id;
  Table.ForeignId('user_id').Constrained.CascadeOnDelete;
  Table.Str('title');
  Table.Text('body');
  Table.Timestamps;
end;

procedure TCreatePostsTable.Down;
begin
  Schema.DropIfExists('posts');
end;

initialization
  RegisterMigration('2026_12_31_100002_create_posts_table', TCreatePostsTable);

end.
