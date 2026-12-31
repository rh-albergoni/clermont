unit CustomerResource;

{$mode delphi}{$H+}

interface

uses
  Clermont.Json, Clermont.Resources, Customer;

type
  TCustomerResource = class(TResource<TCustomer>)
  protected
    function ToArray: TJson; override;
  end;

implementation

function TCustomerResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'name', Model.Name,
    'email', Model.Email,
    'document', Model.Document,
    'phone', Attr('phone'),   { null if not given; Model.Phone would return '' }
    'city', Attr('city'),
    'uf', Model.Uf,
    'created_at', Model.CreatedAt]);
end;

end.
