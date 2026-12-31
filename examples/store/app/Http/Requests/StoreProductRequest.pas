unit StoreProductRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TStoreProductRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

uses
  Clermont.Validation;

function TStoreProductRequest.Rules: TStringArray;
begin
  Result := [
    'name', 'required|string|max:120',
    'sku', 'required|string|max:30|' + Rule.Unique('products', 'sku'),
    'description', 'nullable|string|max:5000',
    'price', 'required|numeric|decimal:0,2|min:0.01|max:99999999',
    'stock', 'required|integer|min:0|max:1000000',
    'categories', 'array|max:20',
    'categories.*', 'integer|distinct|' + Rule.Exists('categories', 'id')];
end;

end.
