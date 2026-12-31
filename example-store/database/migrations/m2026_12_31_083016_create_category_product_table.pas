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
  T: TBlueprint;
begin
  T := Schema.Create('category_product');
  T.ForeignId('category_id').Constrained.CascadeOnDelete;
  T.ForeignId('product_id').Constrained.CascadeOnDelete;
  T.Primary(['category_id', 'product_id']);
end;

procedure TCreateCategoryProductTable.Down;
begin
  Schema.DropIfExists('category_product');
end;

initialization
  RegisterMigration('2026_12_31_083016_create_category_product_table', TCreateCategoryProductTable);

end.
