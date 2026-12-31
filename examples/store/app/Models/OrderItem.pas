unit OrderItem;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer, Product;

type
  TOrderItem = class;

  TOrderItem = class(TModel<TOrderItem>)
  private
    FId, FOrderId, FProductId: Int64;
    FQuantity: Integer;
    FUnitPrice: Currency;
    FProduct: TProduct;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property OrderId: Int64 read FOrderId write FOrderId;
    property ProductId: Int64 read FProductId write FProductId;
    property Quantity: Integer read FQuantity write FQuantity;
    property UnitPrice: Currency read FUnitPrice write FUnitPrice;
    property Product: TProduct read FProduct;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

class procedure TOrderItem.Configure(Model: TModelInfo);
begin
  Model.Fillable(['product_id', 'quantity', 'unit_price']);
  Model.BelongsTo('Product', TProduct).WithTrashed;
end;

initialization
  RegisterTypes([TOrderItem]);

end.
