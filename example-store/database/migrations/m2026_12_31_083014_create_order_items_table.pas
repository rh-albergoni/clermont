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
  T: TBlueprint;
begin
  T := Schema.Create('order_items');
  T.Id;
  T.ForeignId('order_id').Constrained.CascadeOnDelete;
  T.ForeignId('product_id').Constrained;
  T.UnsignedInteger('quantity');
  T.Decimal('unit_price', 10, 2);   { the price on the day of the sale }
  T.Timestamps;
end;

procedure TCreateOrderItemsTable.Down;
begin
  Schema.DropIfExists('order_items');
end;

initialization
  RegisterMigration('2026_12_31_083014_create_order_items_table', TCreateOrderItemsTable);

end.
