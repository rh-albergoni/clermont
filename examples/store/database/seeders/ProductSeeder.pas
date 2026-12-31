unit ProductSeeder;

{$mode delphi}{$H+}

interface

uses
  Clermont.Seeder;

type
  TProductSeeder = class(TSeeder)
  public
    procedure Run; override;
  end;

implementation

uses
  Clermont.Orm, Product, Category, ProductFactory;

procedure TProductSeeder.Run;
var
  Product: TProduct;
  Categories: TCollection<TCategory>;
begin
  Categories := TCategory.OrderBy('id').Get;
  for Product in TProductFactory.New.Count(40).Create do
    Product.CategoriesQuery.Attach(Categories[Product.Id mod Categories.Count].Id);
  TProductFactory.New.SoldOut.Create(['name', 'Sold-out mug']);
end;

initialization
  RegisterSeeder(TProductSeeder);

end.
