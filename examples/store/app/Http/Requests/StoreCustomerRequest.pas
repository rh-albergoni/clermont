unit StoreCustomerRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TStoreCustomerRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
    procedure PrepareForValidation; override;
  end;

implementation

uses
  Clermont.Validation, Clermont.Validation.BR, Mask;

function TStoreCustomerRequest.Rules: TStringArray;
begin
  Result := [
    'name', 'required|string|max:120',
    'email', 'required|email|max:255|' + Rule.Unique('customers', 'email'),
    'document', 'required|cpf_or_cnpj|' + Rule.Unique('customers', 'document'),
    'phone', 'nullable|phone_br',
    'city', 'nullable|string|max:80',
    'uf', 'nullable|uf'];
end;

{ no mask in the database: 529.982.247-25 and 52998224725 are the same customer }
procedure TStoreCustomerRequest.PrepareForValidation;
begin
  if Filled('document') then Merge(['document', WithoutMask(Input('document'))]);
end;

end.
