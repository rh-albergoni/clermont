unit CustomerPolicy;

{$mode delphi}{$H+}

interface

uses
  Clermont.Gate, User, Customer;

type
  TCustomerPolicy = class(TPolicy<TUser, TCustomer>)
  public
    function ViewAny(User: TUser): TAccessResponse; override;
    function View(User: TUser; Customer: TCustomer): TAccessResponse; override;
    function New(User: TUser): TAccessResponse; override;
    function Update(User: TUser; Customer: TCustomer): TAccessResponse; override;
    function Delete(User: TUser; Customer: TCustomer): TAccessResponse; override;
  end;

implementation

uses
  Clermont.Lang;

function TCustomerPolicy.ViewAny(User: TUser): TAccessResponse;
begin
  Result := True;
end;

function TCustomerPolicy.View(User: TUser; Customer: TCustomer): TAccessResponse;
begin
  Result := True;
end;

function TCustomerPolicy.New(User: TUser): TAccessResponse;
begin
  Result := True;
end;

function TCustomerPolicy.Update(User: TUser; Customer: TCustomer): TAccessResponse;
begin
  Result := True;
end;

function TCustomerPolicy.Delete(User: TUser; Customer: TCustomer): TAccessResponse;
begin
  if User.Admin then Result := Allow else Result := Deny(Trans('store.only_admin_deletes_customer'));
end;

initialization
  RegisterPolicy(TCustomerPolicy);

end.
