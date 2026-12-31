unit ProductFactory;

{$mode delphi}{$H+}

interface

uses
  Clermont.Factory, Product;

type
  TProductFactory = class(TFactory<TProduct>)
  protected
    procedure ZeroStock(Model: TProduct);
  public
    procedure Definition(Model: TProduct); override;
    function SoldOut: TProductFactory;
  end;

implementation

procedure TProductFactory.Definition(Model: TProduct);
begin
  Model.Name := Faker.RandomElement(['Mug', 'Shirt', 'Notebook', 'Backpack', 'Phone', 'Lamp']) + ' ' + Faker.City;
  Model.Sku := Faker.Unique.Numerify('SKU-######');
  Model.Description := Faker.Sentence;
  Model.Price := Faker.Price(10, 500);
  Model.Stock := Faker.NumberBetween(1, 100);
end;

procedure TProductFactory.ZeroStock(Model: TProduct);
begin
  Model.Stock := 0;
end;

function TProductFactory.SoldOut: TProductFactory;
begin
  State(ZeroStock);
  Result := Self;
end;

end.
