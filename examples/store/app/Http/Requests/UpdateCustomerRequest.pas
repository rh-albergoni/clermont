unit UpdateCustomerRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TUpdateCustomerRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
    procedure PrepareForValidation; override;
  end;

implementation

uses
  Clermont.Validation, Clermont.Validation.BR, Mask;

function TUpdateCustomerRequest.Rules: TStringArray;
begin
  Result := [
    'name', 'sometimes|required|string|max:120',
    'email', 'sometimes|required|email|max:255|' + Rule.Unique('customers', 'email').Ignore(RouteInt('customer')),
    'document', 'sometimes|required|cpf_or_cnpj|' + Rule.Unique('customers', 'document').Ignore(RouteInt('customer')),
    'phone', 'nullable|phone_br',
    'city', 'nullable|string|max:80',
    'uf', 'nullable|uf'];
end;

{ no mask in the database: 529.982.247-25 and 52998224725 are the same customer }
procedure TUpdateCustomerRequest.PrepareForValidation;
begin
  if Filled('document') then Merge(['document', WithoutMask(Input('document'))]);
end;

end.
