unit ProductPolicy;

{$mode delphi}{$H+}

interface

uses
  Clermont.Gate, User, Product;

type
  { everyone can view (public routes); only administrators can make changes }
  TProductPolicy = class(TPolicy<TUser, TProduct>)
  public
    function New(User: TUser): TAccessResponse; override;
    function Update(User: TUser; Product: TProduct): TAccessResponse; override;
    function Delete(User: TUser; Product: TProduct): TAccessResponse; override;
    function Restore(User: TUser; Product: TProduct): TAccessResponse; override;
  end;

implementation

function TProductPolicy.New(User: TUser): TAccessResponse;
begin
  Result := User.Admin;
end;

function TProductPolicy.Update(User: TUser; Product: TProduct): TAccessResponse;
begin
  Result := User.Admin;
end;

function TProductPolicy.Delete(User: TUser; Product: TProduct): TAccessResponse;
begin
  Result := User.Admin;
end;

function TProductPolicy.Restore(User: TUser; Product: TProduct): TAccessResponse;
begin
  Result := User.Admin;
end;

initialization
  RegisterPolicy(TProductPolicy);

end.
