unit OrderItemFactory;

{$mode delphi}{$H+}

interface

uses
  Clermont.Factory, OrderItem;

type
  TOrderItemFactory = class(TFactory<TOrderItem>)
  public
    procedure Definition(Model: TOrderItem); override;
  end;

implementation

uses
  ProductFactory;

procedure TOrderItemFactory.Definition(Model: TOrderItem);
begin
  Model.ProductId := ParentId(TProductFactory);   { only creates a product if none was given }
  Model.Quantity := Faker.NumberBetween(1, 3);
  Model.UnitPrice := Faker.Price(10, 500);
end;

end.
