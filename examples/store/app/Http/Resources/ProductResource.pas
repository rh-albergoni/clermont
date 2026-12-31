unit ProductResource;

{$mode delphi}{$H+}

interface

uses
  Clermont.Json, Clermont.Resources, Product;

type
  TProductResource = class(TResource<TProduct>)
  protected
    function PhotoUrl: TJsonValue;
    function ToArray: TJson; override;
  end;

implementation

uses
  Clermont.Routing, CategoryResource;

function TProductResource.PhotoUrl: TJsonValue;
begin
  Result := Url.Route('products.photo.show', ['product', Model.Id]);
end;

function TProductResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'name', Model.Name,
    'sku', Model.Sku,
    'description', Attr('description'),
    'price', Model.Price,
    'stock', Model.Stock,
    'photo_url', WhenDo(Model.Photo <> '', PhotoUrl),
    'categories', TCategoryResource.Collection(WhenLoaded('categories')),
    'created_at', Model.CreatedAt]);
end;

end.
