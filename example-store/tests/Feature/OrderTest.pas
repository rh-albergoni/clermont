unit OrderTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, TestCase, Customer, Product;

type
  TOrderTest = class(TTestCase)
  private
    function Sell(Customer: TCustomer; Product: TProduct; Quantity: Integer): TTestResponse;
  published
    procedure TestSaleDeductsStockAndNotifies;
    procedure TestOutOfStockLeavesNothingBehind;
    procedure TestListenerSendsEmail;
    procedure TestPayingRequestsPickup;
    procedure TestCancelReturnsStockOnlyOnce;
    procedure TestOrderFromOtherSellerIsNotFound;
    procedure TestOrderLimit;
    procedure TestExpiresOldOrders;
  end;

implementation

uses
  SysUtils, Clermont.Json, Clermont.Events, Clermont.Mail, Clermont.Queue, Order, OrderCreated, OrderConfirmed, RequestPickup, CustomerFactory, ProductFactory, OrderFactory;

function TOrderTest.Sell(Customer: TCustomer; Product: TProduct; Quantity: Integer): TTestResponse;
begin
  Result := PostJson('/api/orders', ['customer_id', Customer.Id,
    'items', ListOf([Obj(['product_id', Product.Id, 'quantity', Quantity])])]);
end;

procedure TOrderTest.TestSaleDeductsStockAndNotifies;
var
  Product: TProduct;
begin
  Event.Fake;
  AsSeller;
  Product := TProductFactory.New.Create(['price', 12.5, 'stock', 10]);
  Sell(TCustomerFactory.New.Create, Product, 4)
    .AssertCreated
    .AssertJsonPath('data.total', 50)
    .AssertJsonPath('data.status', 'pending');
  AssertDatabaseHas(TProduct, ['id', Product.Id, 'stock', 6]);
  Event.AssertDispatchedTimes(TOrderCreated, 1);
end;

procedure TOrderTest.TestOutOfStockLeavesNothingBehind;
var
  Product: TProduct;
begin
  Event.Fake;
  AsSeller;
  Product := TProductFactory.New.Create(['name', 'Vase', 'stock', 2]);
  Sell(TCustomerFactory.New.Create, Product, 3)
    .AssertConflict
    .AssertJsonPath('message', 'Not enough stock of Vase. Available: 2.')
    .AssertJsonPath('available', 2);
  AssertDatabaseCount('orders', 0);
  Event.AssertNotDispatched(TOrderCreated);
end;

{ QUEUE_CONNECTION=sync in .env.testing: the listener runs right away }
procedure TOrderTest.TestListenerSendsEmail;
begin
  Mail.Fake;
  AsSeller;
  Sell(TCustomerFactory.New.Create, TProductFactory.New.Create, 1).AssertCreated;
  Mail.AssertSent(TOrderConfirmed, 1);
end;

procedure TOrderTest.TestPayingRequestsPickup;
var
  Order: TOrder;
begin
  Queue.Fake;
  AsAdmin;
  Order := TOrderFactory.New.Create;
  PostJson('/api/orders/' + IntToStr(Order.Id) + '/pay').AssertOk.AssertJsonPath('data.status', 'paid');
  Queue.AssertPushed(TRequestPickup, ['Order', Order]);
end;

procedure TOrderTest.TestCancelReturnsStockOnlyOnce;
var
  Product: TProduct;
  Id: Integer;
begin
  AsSeller;
  Product := TProductFactory.New.Create(['stock', 5]);
  Id := Sell(TCustomerFactory.New.Create, Product, 5).JsonInt('data.id');
  PostJson('/api/orders/' + IntToStr(Id) + '/cancel').AssertOk;
  PostJson('/api/orders/' + IntToStr(Id) + '/cancel').AssertConflict;
  AssertEquals(5, Product.Fresh.Stock);
end;

procedure TOrderTest.TestOrderFromOtherSellerIsNotFound;
var
  Order: TOrder;
begin
  Order := TOrderFactory.New.Create;
  AsSeller;
  GetJson('/api/orders/' + IntToStr(Order.Id)).AssertNotFound;
  GetJson('/api/orders').AssertOk.AssertJsonCount(0, 'data');
end;

procedure TOrderTest.TestOrderLimit;
var
  I: Integer;
begin
  AsSeller;
  for I := 1 to 30 do PostJson('/api/orders').AssertUnprocessable;
  PostJson('/api/orders').AssertTooManyRequests;
end;

procedure TOrderTest.TestExpiresOldOrders;
var
  Old, Pending: TOrder;
begin
  Old := TOrderFactory.New.Create;
  Travel(3).Days;
  Pending := TOrderFactory.New.Create;
  Cli('orders:expire --hours=48').ExpectsOutput('1 order(s) expired.').AssertExitCode(0);
  AssertDatabaseHas(TOrder, ['id', Old.Id, 'status', 'canceled']);
  AssertDatabaseHas(TOrder, ['id', Pending.Id, 'status', 'pending']);
end;

initialization
  RegisterTest(TOrderTest);

end.
