unit SendOrderConfirmation;

{$mode delphi}{$H+}

interface

uses
  Clermont.Queue, Clermont.Events, OrderCreated;

type
  { ShouldQueue: runs in queue:work, without delaying the sale response }
  TSendOrderConfirmation = class(TListener<TOrderCreated>, ShouldQueue)
  public
    procedure Configure; override;
    procedure Handle(Event: TOrderCreated); override;
  end;

implementation

uses
  Clermont.Mail, Order, OrderConfirmed;

procedure TSendOrderConfirmation.Configure;
begin
  QueueName := 'emails';
  Tries := 3;
  Backoff := [10, 60];
end;

procedure TSendOrderConfirmation.Handle(Event: TOrderCreated);
var
  Order: TOrder;
begin
  { only the id goes to the queue; by now the order has been reloaded from the database }
  Order := Event.Order;
  Order.Load('customer');
  Mail.ToAddress(Order.Customer.Email, Order.Customer.Name).Send(TOrderConfirmed.Create(Order));
end;

initialization
  RegisterListener([TSendOrderConfirmation]);

end.
