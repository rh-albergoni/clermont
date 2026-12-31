unit RequestPickup;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Queue, Order, CarrierService;

type
  { calls the carrier; if it fails, tries again later }
  TRequestPickup = class(TJob)
  private
    FOrder: TOrder;
    FCarrier: ICarrier;
  public
    constructor Create(AOrder: TOrder); reintroduce; overload;
    procedure Configure; override;
    procedure Handle; override;
    procedure Failed(E: Exception); override;
  published
    property Order: TOrder read FOrder write FOrder;                                      { data: the id is sent }
    property Carrier: ICarrier read FCarrier write FCarrier;      { injected }
  end;

implementation

uses
  Clermont.Log;

constructor TRequestPickup.Create(AOrder: TOrder);
begin
  inherited Create;
  FOrder := AOrder;
end;

procedure TRequestPickup.Configure;
begin
  Tries := 4;
  Backoff := [2, 10, 60];
  Timeout := 20;
end;

procedure TRequestPickup.Handle;
begin
  { canceled while waiting in the queue, or already shipped by an earlier attempt }
  if Order.Status <> paid then Exit;
  Order.Tracking := Carrier.Request(Order);
  Order.Status := sent;
  Order.Save;
end;

{ out of attempts: the job went to failed_jobs (queue:failed, queue:retry) }
procedure TRequestPickup.Failed(E: Exception);
begin
  Log.Error('Pickup for order {order} was not requested', ['order', Order.Id, 'exception', E]);
end;

initialization
  RegisterJob([TRequestPickup]);

end.
