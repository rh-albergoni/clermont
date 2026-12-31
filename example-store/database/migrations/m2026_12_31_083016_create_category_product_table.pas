unit m2026_12_31_083016_create_category_product_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateCategoryProductTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateCategoryProductTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('category_product');
  Table.ForeignId('category_id').Constrained.CascadeOnDelete;
  Table.ForeignId('product_id').Constrained.CascadeOnDelete;
  Table.Primary(['category_id', 'product_id']);
end;

procedure TCreateCategoryProductTable.Down;
begin
  Schema.DropIfExists('category_product');
end;

initialization
  RegisterMigration('2026_12_31_083016_create_category_product_table', TCreateCategoryProductTable);

end.
