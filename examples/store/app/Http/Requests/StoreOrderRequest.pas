unit StoreOrderRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TStoreOrderRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

uses
  Clermont.Validation;

function TStoreOrderRequest.Rules: TStringArray;
begin
  Result := [
    'customer_id', 'required|integer|' + Rule.Exists('customers', 'id').WhereNull('deleted_at'),
    'items', 'required|array|min:1|max:50',
    'items.*.product_id', 'required|integer|distinct|' + Rule.Exists('products', 'id').WhereNull('deleted_at'),
    'items.*.quantity', 'required|integer|min:1|max:1000'];
end;

end.
