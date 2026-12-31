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
  T: TBlueprint;
begin
  T := Schema.Create('categories');
  T.Id;
  T.Str('name', 60).Unique;
  T.Str('slug', 70).Unique;
  T.Timestamps;
end;

procedure TCreateCategoriesTable.Down;
begin
  Schema.DropIfExists('categories');
end;

initialization
  RegisterMigration('2026_12_31_083010_create_categories_table', TCreateCategoriesTable);

end.
