unit OrderConfirmed;

{$mode delphi}{$H+}

interface

uses
  Clermont.Mail, Order;

type
  TOrderConfirmed = class(TMailable)
  private
    FOrder: TOrder;
  public
    constructor Create(AOrder: TOrder); reintroduce;
    procedure Build; override;
  end;

implementation

uses
  SysUtils, Clermont.Support, OrderItem;

constructor TOrderConfirmed.Create(AOrder: TOrder);
begin
  inherited Create;
  FOrder := AOrder;
end;

{ Str.EscapeHtml(...) escapes outside text before it goes into the HTML }
procedure TOrderConfirmed.Build;
var
  Item: TOrderItem;
  Lines: string;
begin
  FOrder.Load('items').Load('items.product');
  Lines := '';
  for Item in FOrder.Items do
    Lines := Lines + '<li>' + IntToStr(Item.Quantity) + ' x ' + Str.EscapeHtml(Item.Product.Name) + ': ' +
      Number.Currency(Item.UnitPrice * Item.Quantity) + '</li>';
  Subject('Order #' + IntToStr(FOrder.Id) + ' received')
    .Html('<p>Hello, ' + Str.EscapeHtml(FOrder.Customer.Name) + '!</p><ul>' + Lines + '</ul><p>Total: ' + Number.Currency(FOrder.Total) + '</p>');
end;

end.
