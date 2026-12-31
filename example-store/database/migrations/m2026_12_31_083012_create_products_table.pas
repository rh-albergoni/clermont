unit m2026_12_31_083012_create_products_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateProductsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateProductsTable.Up;
var
  T: TBlueprint;
begin
  T := Schema.Create('products');
  T.Id;
  T.Str('name', 120).Index;
  T.Str('sku', 30).Unique;
  T.Text('description').Nullable;
  T.Decimal('price', 10, 2);
  T.UnsignedInteger('stock').Default(0);   { unsigned: not even a bug can make the stock negative }
  T.Str('photo').Nullable;
  T.Timestamps;
  T.SoftDeletes;
end;

procedure TCreateProductsTable.Down;
begin
  Schema.DropIfExists('products');
end;

initialization
  RegisterMigration('2026_12_31_083012_create_products_table', TCreateProductsTable);

end.
