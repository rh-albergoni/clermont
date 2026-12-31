unit UpdateProductRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TUpdateProductRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

uses
  Clermont.Validation;

function TUpdateProductRequest.Rules: TStringArray;
begin
  Result := [
    'name', 'sometimes|required|string|max:120',
    'sku', 'sometimes|required|string|max:30|' + Rule.Unique('products', 'sku').Ignore(RouteInt('product')),
    'description', 'nullable|string|max:5000',
    'price', 'sometimes|required|numeric|decimal:0,2|min:0.01|max:99999999',
    'stock', 'sometimes|required|integer|min:0|max:1000000',
    'categories', 'sometimes|array|max:20',
    'categories.*', 'integer|distinct|' + Rule.Exists('categories', 'id')];
end;

end.
