unit m2026_12_31_083014_create_order_items_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateOrderItemsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateOrderItemsTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('order_items');
  Table.Id;
  Table.ForeignId('order_id').Constrained.CascadeOnDelete;
  Table.ForeignId('product_id').Constrained;
  Table.UnsignedInteger('quantity');
  Table.Decimal('unit_price', 10, 2); { the price on the day of the sale }
  Table.Timestamps;
end;

procedure TCreateOrderItemsTable.Down;
begin
  Schema.DropIfExists('order_items');
end;

initialization
  RegisterMigration('2026_12_31_083014_create_order_items_table', TCreateOrderItemsTable);

end.
