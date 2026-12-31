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
  Table: TBlueprint;
begin
  Table := Schema.Create('products');
  Table.Id;
  Table.Str('name', 120).Index;
  Table.Str('sku', 30).Unique;
  Table.Text('description').Nullable;
  Table.Decimal('price', 10, 2);
  Table.UnsignedInteger('stock').Default(0); { unsigned: not even a bug can make the stock negative }
  Table.Str('photo').Nullable;
  Table.Timestamps;
  Table.SoftDeletes;
end;

procedure TCreateProductsTable.Down;
begin
  Schema.DropIfExists('products');
end;

initialization
  RegisterMigration('2026_12_31_083012_create_products_table', TCreateProductsTable);

end.
