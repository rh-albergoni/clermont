unit InsufficientStockException;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Http;

type
  { becomes a 409 with the product data; see ConfigureExceptions in bootstrap/app.pas }
  EInsufficientStock = class(EHttp)
  public
    ProductId: Int64;
    Order, Available: Integer;
    constructor Create(AProductId: Int64; const Name: string; AOrder, AAvailable: Integer); reintroduce;
  end;

function RenderInsufficientStock(E: Exception; Request: TRequest): TResponse;

implementation

uses
  Clermont.Json, Clermont.Lang;

constructor EInsufficientStock.Create(AProductId: Int64; const Name: string; AOrder, AAvailable: Integer);
begin
  inherited Create(409, Trans('store.insufficient_stock', ['product', Name, 'available', AAvailable]));
  ProductId := AProductId;
  Order := AOrder;
  Available := AAvailable;
end;

function RenderInsufficientStock(E: Exception; Request: TRequest): TResponse;
var
  Missing: EInsufficientStock;
begin
  Missing := EInsufficientStock(E);
  Result := Response.Json(['message', Missing.Message, 'error', 'insufficient_stock', 'product_id', Missing.ProductId,
    'requested', Missing.Order, 'available', Missing.Available], Missing.Status);
end;

end.
