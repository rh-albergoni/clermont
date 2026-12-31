unit m2026_12_31_083010_create_categories_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateCategoriesTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateCategoriesTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('categories');
  Table.Id;
  Table.Str('name', 60).Unique;
  Table.Str('slug', 70).Unique;
  Table.Timestamps;
end;

procedure TCreateCategoriesTable.Down;
begin
  Schema.DropIfExists('categories');
end;

initialization
  RegisterMigration('2026_12_31_083010_create_categories_table', TCreateCategoriesTable);

end.
