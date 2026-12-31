unit OrderController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Routing, Clermont.Orm, Order, OrderService, StoreOrderRequest;

type
  { there is no Update: an order only changes through the Pay and Cancel actions }
  TOrderController = class(TApiController<TOrder, TStoreOrderRequest, TStoreOrderRequest>)
  private
    FOrders: TOrderService;
    function Complete(Order: TOrder): TObject;
  public
    function Index(Request: TRequest): TObject; override;
    function Store(Request: TStoreOrderRequest): TObject; override;
    function Show(Order: TOrder): TObject; override;
    function Pay(Order: TOrder): TObject;
    function Cancel(Order: TOrder): TObject;
  published
    property Orders: TOrderService read FOrders write FOrders;
  end;

implementation

uses
  Clermont.Json, User, OrderResource;

function TOrderController.Complete(Order: TOrder): TObject;
begin
  Order.Load('customer').Load('items').Load('items.product');
  Result := TOrderResource.Make(Order);
end;

function TOrderController.Index(Request: TRequest): TObject;
var
  Query: TQuery<TOrder>;
  User: TUser;
begin
  User := Request.User<TUser>;
  Query := TOrder.Include('customer').Latest('id');
  if not User.Admin then Query.Where('user_id', User.Id);
  if Request.Filled('status') then Query.Where('status', Request.Query('status'));
  Result := TOrderResource.Collection(Query.Paginate.WithQueryString);
end;

function TOrderController.Store(Request: TStoreOrderRequest): TObject;
begin
  Result := Complete(Orders.Place(Request.User<TUser>, Request.Integer('customer_id'), Request.Validated.Get('items')));
end;

function TOrderController.Show(Order: TOrder): TObject;
begin
  Result := Complete(Order);
end;

function TOrderController.Pay(Order: TOrder): TObject;
begin
  Orders.Pay(Order);
  Result := Complete(Order);
end;

function TOrderController.Cancel(Order: TOrder): TObject;
begin
  Orders.Cancel(Order);
  Result := Complete(Order);
end;

end.
