unit OrderService;

{$mode delphi}{$H+}

interface

uses
  Clermont.Container, Clermont.Json, Clermont.Orm, User, Order, Product, ProductRepository;

type
  TOrderService = class(TService)
  private
    FProducts: TProductRepository;
    procedure DeductStock(Product: TProduct; Quantity: Integer);
    procedure ChangeStatus(Order: TOrder; const Allowed: array of TOrderStatus; Destination: TOrderStatus);
  public
    // Items: [{"product_id": 1, "quantity": 2}], already validated. (In Pascal, a comment with braces inside uses //)
    function Place(User: TUser; CustomerId: Int64; Items: TJson): TOrder;
    procedure Pay(Order: TOrder);
    { returns the items to stock }
    procedure Cancel(Order: TOrder);
  published
    property Products: TProductRepository read FProducts write FProducts;
  end;

implementation

uses
  Clermont.Db, Clermont.Http, Clermont.Lang, Clermont.Support, OrderItem, OrderCreated, RequestPickup, InsufficientStockException;

function TOrderService.Place(User: TUser; CustomerId: Int64; Items: TJson): TOrder;
var
  Tx: TTransaction;
  Locked: TCollection<TProduct>;
  Product: TProduct;
  Item: TJson;
  Quantity: Integer;
begin
  Tx := Db.BeginTransaction;   { without Commit, even on an exception, it rolls back by itself }
  Locked := Products.LockForSale(Arr.Pluck(Items, 'product_id'));

  Result := TOrder.Make(['customer_id', CustomerId]);
  Result.UserId := User.Id;
  Result.Save;
  for Item in Items do
  begin
    Product := Locked.FindOrFail(Item.Get('product_id').AsInt);
    Quantity := Item.Get('quantity').AsInt;
    DeductStock(Product, Quantity);
    Result.ItemsQuery.New(['product_id', Product.Id, 'quantity', Quantity, 'unit_price', Product.Price]);
    Result.Total := Result.Total + Product.Price * Quantity;
  end;
  Result.Save;
  { the event waits for the commit (ShouldDispatchAfterCommit) }
  TOrderCreated.Create(Result).Dispatch;
  Tx.Commit;
end;

procedure TOrderService.DeductStock(Product: TProduct; Quantity: Integer);
begin
  if Product.Stock < Quantity then
    raise EInsufficientStock.Create(Product.Id, Product.Name, Quantity, Product.Stock);
  Product.Stock := Product.Stock - Quantity;
  Product.Save;
end;

{ reloads the order with a lock: two cancellations at the same time do not return the stock twice }
procedure TOrderService.ChangeStatus(Order: TOrder; const Allowed: array of TOrderStatus; Destination: TOrderStatus);
var
  Current, Status: TOrderStatus;
begin
  Current := TOrder.LockForUpdate.FindOrFail(Order.Id).Status;
  for Status in Allowed do
    if Status = Current then
    begin
      Order.Status := Destination;
      Order.Save;
      Exit;
    end;
  Abort(409, Trans('store.invalid_status', ['status', Trans('store.status.' + StatusName(Current))]));
end;

procedure TOrderService.Pay(Order: TOrder);
var
  Tx: TTransaction;
begin
  Tx := Db.BeginTransaction;
  ChangeStatus(Order, [pending], paid);
  { the queue is a table in the same database: the job enters the queue together with the commit }
  TRequestPickup.Create(Order).Dispatch;
  Tx.Commit;
end;

procedure TOrderService.Cancel(Order: TOrder);
var
  Tx: TTransaction;
  Item: TOrderItem;
begin
  Tx := Db.BeginTransaction;
  ChangeStatus(Order, [pending, paid], canceled);
  for Item in Order.ItemsQuery.OrderBy('product_id').Get do
    TProduct.WithTrashed.Where('id', Item.ProductId).Increment('stock', Item.Quantity);
  Tx.Commit;
end;

end.
