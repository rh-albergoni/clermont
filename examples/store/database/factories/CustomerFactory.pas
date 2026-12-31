unit CustomerFactory;

{$mode delphi}{$H+}

interface

uses
  Clermont.Factory, Customer;

type
  TCustomerFactory = class(TFactory<TCustomer>)
  public
    procedure Definition(Model: TCustomer); override;
  end;

implementation

procedure TCustomerFactory.Definition(Model: TCustomer);
begin
  Model.Name := Faker.Name;
  Model.Email := Faker.Unique.SafeEmail;
  Model.Document := Faker.Unique.Cpf(False);   { False = no mask }
  Model.Phone := Faker.PhoneNumber;
  Model.City := Faker.City;
  Model.Uf := Faker.StateAbbr;
end;

end.
