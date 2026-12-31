unit OrderSeeder;

{$mode delphi}{$H+}

interface

uses
  Clermont.Seeder;

type
  TOrderSeeder = class(TSeeder)
  public
    procedure Run; override;
  end;

implementation

uses
  User, Customer, Product, OrderFactory, OrderItemFactory;

procedure TOrderSeeder.Run;
var
  Seller: TUser;
  I: Integer;
begin
  Seller := TUser.Where('email', 'seller@store.test').FirstOrFail;
  for I := 1 to 5 do
    TOrderFactory.New
      .Has(TOrderItemFactory.New.Count(2).Recycle(TProduct.InRandomOrder.Limit(2).Get), 'items')
      .Create(['user_id', Seller.Id, 'customer_id', TCustomer.InRandomOrder.First.Id]);
end;

initialization
  RegisterSeeder(TOrderSeeder);

end.
