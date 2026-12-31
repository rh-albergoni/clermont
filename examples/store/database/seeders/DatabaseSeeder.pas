unit DatabaseSeeder;

{$mode delphi}{$H+}

interface

uses
  Clermont.Seeder;

type
  TDatabaseSeeder = class(TSeeder)
  public
    procedure Run; override;
  end;

implementation

uses
  UserSeeder, CategorySeeder, CustomerSeeder, ProductSeeder, OrderSeeder;

procedure TDatabaseSeeder.Run;
begin
  Call([TUserSeeder, TCategorySeeder, TCustomerSeeder, TProductSeeder, TOrderSeeder]);
end;

initialization
  RegisterSeeder(TDatabaseSeeder);

end.
