unit CustomerSeeder;

{$mode delphi}{$H+}

interface

uses
  Clermont.Seeder;

type
  TCustomerSeeder = class(TSeeder)
  public
    procedure Run; override;
  end;

implementation

uses
  CustomerFactory;

procedure TCustomerSeeder.Run;
begin
  TCustomerFactory.New.Count(30).Create;
end;

initialization
  RegisterSeeder(TCustomerSeeder);

end.
