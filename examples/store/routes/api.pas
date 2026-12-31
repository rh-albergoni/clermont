{ API routes. They all get the /api prefix and the "api" middleware group. }
unit Api;

{$mode delphi}{$H+}

interface

procedure ApiRoutes;

implementation

uses
  Clermont.Routing, AuthRoutes, StatusController, CategoryController, CustomerController, ProductController, ProductPhotoController,
  OrderController, Product, Customer, Order, SearchProductRequest, SavePhotoRequest;

{ these need a token. AuthorizeResource and Can check the policies in app/Policies }
procedure AuthenticatedRoutes;
var
  Products: TProductController;
  Photos: TProductPhotoController;
  Orders: TOrderController;
begin
  Products := Route.Controller<TProductController>;
  Photos := Route.Controller<TProductPhotoController>;
  Orders := Route.Controller<TOrderController>;

  Route.ApiResource('categories', TCategoryController).Excluding(['index']).MiddlewareFor(['store', 'update', 'destroy'], ['can:manage-catalog']);
  Route.ApiResource('customers', TCustomerController).AuthorizeResource(TCustomer);
  Route.ApiResource('products', TProductController).Excluding(['show']).AuthorizeResource(TProduct);
  Route.Post<TProduct>('/products/{product}/restore', Products.Restore).WithTrashed.Can('restore', 'product').Name('products.restore');
  Route.Post<TSavePhotoRequest, TProduct>('/products/{product}/photo', Photos.Store).Can('update', 'product').Name('products.photo.store');

  Route.ApiResource('orders', TOrderController).AuthorizeResource(TOrder).MiddlewareFor(['store'], ['throttle:orders']);
  Route.Post<TOrder>('/orders/{order}/pay', Orders.Pay).Can('pay', 'order').Name('orders.pay');
  Route.Post<TOrder>('/orders/{order}/cancel', Orders.Cancel).Can('cancel', 'order').Name('orders.cancel');
end;

procedure ApiRoutes;
var
  Status: TStatusController;
  Products: TProductController;
  Photos: TProductPhotoController;
begin
  { this controller only serves to point to the method; each request gets a new one }
  Status := Route.Controller<TStatusController>;
  Products := Route.Controller<TProductController>;
  Photos := Route.Controller<TProductPhotoController>;

  RegisterAuthRoutes;   { /register, /login, /logout, /user... }
  Route.Get('/status', Status.Index).Name('status');

  { public catalog }
  Route.ApiResource('categories', TCategoryController).Only(['index']);
  Route.Get<TSearchProductRequest>('/products', Products.Find).Name('products.index');
  Route.Get<TProduct>('/products/{product}', Products.Show).Name('products.show');
  Route.Get<TProduct>('/products/{product}/photo', Photos.Show).Name('products.photo.show');

  Route.Middleware(['auth:tokens']).Group(AuthenticatedRoutes);
end;

end.
