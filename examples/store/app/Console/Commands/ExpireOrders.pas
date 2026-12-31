unit ExpireOrders;

{$mode delphi}{$H+}

interface

uses
  Clermont.Console, OrderService;

type
  TExpireOrders = class(TCommand)
  private
    FOrders: TOrderService;
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  published
    property Orders: TOrderService read FOrders write FOrders;
  end;

implementation

uses
  SysUtils, Clermont.Support, Order;

function TExpireOrders.Signature: string;
begin
  Result := 'orders:expire {--hours=48 : How long an order waits for payment}';
end;

function TExpireOrders.Description: string;
begin
  Result := 'Cancel unpaid orders and return their items to stock';
end;

function TExpireOrders.Handle: Integer;
var
  Order: TOrder;
  Total: Integer;
begin
  Total := 0;
  for Order in TOrder.Where('status', 'pending').Where('created_at', '<', Carbon.Now.SubHours(StrToIntDef(Option('hours'), 48))).Get do
  begin
    Orders.Cancel(Order);
    Inc(Total);
  end;
  Info(IntToStr(Total) + ' order(s) expired.');
  Result := 0;
end;

initialization
  Cli.Add(TExpireOrders);

end.
