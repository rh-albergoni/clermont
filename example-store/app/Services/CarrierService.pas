unit CarrierService;

{$mode delphi}{$H+}

interface

uses
  Clermont.Container, Order;

type
  { callers depend on the interface; AppServiceProvider picks the implementation }
  ICarrier = interface
    ['{5B0C7A52-6E0F-4E0C-9C55-3D3F1C6A9E10}']
    { schedules the pickup and returns the tracking code }
    function Request(Order: TOrder): string;
  end;

  THttpCarrier = class(TService, ICarrier)
  public
    function Request(Order: TOrder): string;
  end;

  { without CARRIER_URL: makes up a code, so you can develop without depending on anyone }
  TLocalCarrier = class(TService, ICarrier)
  public
    function Request(Order: TOrder): string;
  end;

implementation

uses
  SysUtils, Clermont.Config, Clermont.HttpClient;

{ the job may run again: the Idempotency-Key lets the other side recognize the repeat }
function THttpCarrier.Request(Order: TOrder): string;
begin
  Result := Http.BaseUrl(Config('services.carrier.url'))
    .WithHeaders(['Idempotency-Key', 'order-' + IntToStr(Order.Id)])
    .Timeout(5)
    .Post('/pickups', ['order', Order.Id, 'total', Order.Total])
    .Throw
    .Value('tracking');
end;

function TLocalCarrier.Request(Order: TOrder): string;
begin
  Result := 'LOCAL' + Format('%.8d', [Order.Id]);
end;

end.
