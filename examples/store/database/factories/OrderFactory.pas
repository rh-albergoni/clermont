unit OrderFactory;

{$mode delphi}{$H+}

interface

uses
  Clermont.Factory, Order;

type
  TOrderFactory = class(TFactory<TOrder>)
  protected
    procedure SumItems(Model: TOrder);
  public
    procedure Configure; override;
    procedure Definition(Model: TOrder); override;
  end;

implementation

uses
  OrderItem, UserFactory, CustomerFactory;

procedure TOrderFactory.Configure;
begin
  AfterCreating(SumItems);
end;

procedure TOrderFactory.Definition(Model: TOrder);
begin
  Model.UserId := ParentId(TUserFactory);
  Model.CustomerId := ParentId(TCustomerFactory);
  Model.Status := pending;
end;

procedure TOrderFactory.SumItems(Model: TOrder);
var
  Item: TOrderItem;
begin
  Model.Total := 0;
  for Item in Model.ItemsQuery.Get do Model.Total := Model.Total + Item.UnitPrice * Item.Quantity;
  Model.Save;
end;

end.
