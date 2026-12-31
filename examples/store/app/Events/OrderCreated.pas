unit OrderCreated;

{$mode delphi}{$H+}

interface

uses
  Clermont.Events, Order;

type
  { only reaches the listeners after the commit; if the sale is rolled back, the event goes with it }
  TOrderCreated = class(TEvent, ShouldDispatchAfterCommit)
  private
    FOrder: TOrder;
  public
    constructor Create(AOrder: TOrder); reintroduce; overload;
  published
    property Order: TOrder read FOrder write FOrder;
  end;

implementation

constructor TOrderCreated.Create(AOrder: TOrder);
begin
  inherited Create;
  FOrder := AOrder;
end;

initialization
  RegisterEvent([TOrderCreated]);

end.
