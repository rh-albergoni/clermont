unit ProductPhotoController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Routing, Product, SavePhotoRequest;

type
  TProductPhotoController = class(TController)
  public
    function Show(Product: TProduct): TObject;
    function Store(Request: TSavePhotoRequest; Product: TProduct): TObject;
  end;

implementation

uses
  Clermont.Lang, Clermont.Storage, ProductResource;

function TProductPhotoController.Show(Product: TProduct): TObject;
begin
  AbortIf(Product.Photo = '', 404, Trans('store.no_photo'));
  Result := Response.Inline(Storage.Path(Product.Photo)).Header('Cache-Control', 'public, max-age=3600');
end;

function TProductPhotoController.Store(Request: TSavePhotoRequest; Product: TProduct): TObject;
var
  Old: string;
begin
  Old := Product.Photo;
  Product.Photo := Storage.PutFile('products', Request.GetFile('photo'));   { random name }
  Product.Save;
  if Old <> '' then Storage.Delete(Old);
  Result := TProductResource.Make(Product);
end;

end.
