unit m2026_12_31_100004_create_tags_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateTagsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateTagsTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('tags');
  Table.Id;
  Table.Str('name', 50).Unique;
  Table.Timestamps;
end;

procedure TCreateTagsTable.Down;
begin
  Schema.DropIfExists('tags');
end;

initialization
  RegisterMigration('2026_12_31_100004_create_tags_table', TCreateTagsTable);

end.
