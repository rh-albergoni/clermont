unit m2026_12_31_100005_create_post_tag_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreatePostTagTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreatePostTagTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('post_tag');
  Table.ForeignId('post_id').Constrained.CascadeOnDelete;
  Table.ForeignId('tag_id').Constrained.CascadeOnDelete;
  Table.Primary(['post_id', 'tag_id']);
end;

procedure TCreatePostTagTable.Down;
begin
  Schema.DropIfExists('post_tag');
end;

initialization
  RegisterMigration('2026_12_31_100005_create_post_tag_table', TCreatePostTagTable);

end.
