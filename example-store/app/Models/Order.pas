unit Order;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer, Customer, OrderItem;

type
  { the database stores the item name: 'new', 'paid'... }
  TOrderStatus = (pending, paid, sent, canceled);

  TOrder = class;

  TOrder = class(TModel<TOrder>)
  private
    FId, FUserId, FCustomerId: Int64;
    FStatus: TOrderStatus;
    FTotal: Currency;
    FTracking: string;
    FCustomer: TCustomer;
    FItems: TCollection<TOrderItem>;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  public
    function ItemsQuery: TQuery<TOrderItem>;
  published
    property Id: Int64 read FId write FId;
    property UserId: Int64 read FUserId write FUserId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property Status: TOrderStatus read FStatus write FStatus;
    property Total: Currency read FTotal write FTotal;
    property Tracking: string read FTracking write FTracking;
    property Customer: TCustomer read FCustomer;
    property Items: TCollection<TOrderItem> read FItems;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

function StatusName(Status: TOrderStatus): string;

implementation

uses
  TypInfo;

function StatusName(Status: TOrderStatus): string;
begin
  Result := GetEnumName(TypeInfo(TOrderStatus), Ord(Status));
end;

class procedure TOrder.Configure(Model: TModelInfo);
begin
  Model.Fillable(['customer_id']);
  Model.BelongsTo('Customer', TCustomer).WithTrashed; { an old order still shows its deleted customer }
end;

function TOrder.ItemsQuery: TQuery<TOrderItem>;
begin
  Result := Related<TOrderItem>('items');
end;

initialization
  RegisterTypes([TOrder]);

end.
