unit OrderResource;

{$mode delphi}{$H+}

interface

uses
  Clermont.Json, Clermont.Resources, Order;

type
  TOrderResource = class(TResource<TOrder>)
  protected
    function ToArray: TJson; override;
  end;

implementation

uses
  Clermont.Lang, CustomerResource, OrderItemResource;

function TOrderResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'status', StatusName(Model.Status),
    'status_text', Trans('store.status.' + StatusName(Model.Status)),
    'total', Model.Total,
    'tracking', When(Model.Tracking <> '', Model.Tracking),
    'customer', TCustomerResource.Make(WhenLoaded('customer')),
    'items', TOrderItemResource.Collection(WhenLoaded('items')),
    'created_at', Model.CreatedAt]);
end;

end.
