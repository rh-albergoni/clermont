unit OrderItemResource;

{$mode delphi}{$H+}

interface

uses
  Clermont.Json, Clermont.Resources, OrderItem;

type
  TOrderItemResource = class(TResource<TOrderItem>)
  protected
    function ProductName: TJsonValue;
    function ToArray: TJson; override;
  end;

implementation

function TOrderItemResource.ProductName: TJsonValue;
begin
  Result := Model.Product.Name;
end;

function TOrderItemResource.ToArray: TJson;
begin
  Result := Obj([
    'product_id', Model.ProductId,
    'product', WhenLoadedDo('product', ProductName),
    'quantity', Model.Quantity,
    'unit_price', Model.UnitPrice,
    'subtotal', Model.UnitPrice * Model.Quantity]);
end;

end.
