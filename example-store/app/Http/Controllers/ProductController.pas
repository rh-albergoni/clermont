unit ProductController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Routing, Product, ProductRepository, StoreProductRequest, UpdateProductRequest, SearchProductRequest;

type
  TProductController = class(TApiController<TProduct, TStoreProductRequest, TUpdateProductRequest>)
  private
    FProducts: TProductRepository;
  public
    { a name of its own: TApiController's Index takes a TRequest, and the search has rules }
    function Find(Request: TSearchProductRequest): TObject;
    function Store(Request: TStoreProductRequest): TObject; override;
    function Show(Product: TProduct): TObject; override;
    function Update(Request: TUpdateProductRequest; Product: TProduct): TObject; override;
    function Delete(Product: TProduct): TObject; override;
    function Restore(Product: TProduct): TObject;
  published
    property Products: TProductRepository read FProducts write FProducts;
  end;

implementation

uses
  ProductResource;

function TProductController.Find(Request: TSearchProductRequest): TObject;
begin
  Result := TProductResource.Collection(Products.Find(Request));
end;

function TProductController.Store(Request: TStoreProductRequest): TObject;
var
  Product: TProduct;
begin
  Product := TProduct.New(Request.Validated);
  if Request.Has('categories') then Product.CategoriesQuery.Sync(Request.Json('categories'));
  Result := TProductResource.Make(Product.Load('categories'));
end;

function TProductController.Show(Product: TProduct): TObject;
begin
  Result := TProductResource.Make(Product.Load('categories'));
end;

function TProductController.Update(Request: TUpdateProductRequest; Product: TProduct): TObject;
begin
  Product.Update(Request.Validated);
  if Request.Has('categories') then Product.CategoriesQuery.Sync(Request.Json('categories'));
  Result := TProductResource.Make(Product.Load('categories'));
end;

function TProductController.Delete(Product: TProduct): TObject;
begin
  Product.Delete;
  Result := nil;
end;

{ the route uses WithTrashed: without it, a deleted product would return 404 }
function TProductController.Restore(Product: TProduct): TObject;
begin
  Product.Restore;
  Result := TProductResource.Make(Product.Load('categories'));
end;

end.
