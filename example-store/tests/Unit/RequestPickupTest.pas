unit RequestPickupTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, Order, RequestPickup, CarrierService;

type
  { no database and no HTTP: the carrier is a fake }
  TFakeCarrier = class(TSpy, ICarrier)
  public
    function Request(Order: TOrder): string;
  end;

  TRequestPickupTest = class(TTestCase)
  private
    function OrderJob(Status: TOrderStatus): TRequestPickup;
  published
    procedure TestCanceledOrderCreatesNoPickup;
    procedure TestRetriesWithIncreasingBackoff;
  end;

implementation

uses
  OrderFactory;

function TFakeCarrier.Request(Order: TOrder): string;
begin
  Called('Request', [Order.Id]);
  Result := 'BR1';
end;

function TRequestPickupTest.OrderJob(Status: TOrderStatus): TRequestPickup;
var
  Order: TOrder;
begin
  Order := TOrderFactory.New.WithoutParents.Make;
  Order.Status := Status;
  Result := TRequestPickup.Create(Order);
end;

procedure TRequestPickupTest.TestCanceledOrderCreatesNoPickup;
var
  Fake: TFakeCarrier;
  Job: TRequestPickup;
begin
  Fake := Mock<TFakeCarrier>(ICarrier);
  Job := OrderJob(canceled);
  Job.Carrier := Fake;
  Job.Handle;
  Fake.AssertNotCalled('Request');
end;

procedure TRequestPickupTest.TestRetriesWithIncreasingBackoff;
var
  Job: TRequestPickup;
begin
  Job := OrderJob(paid);
  Job.Configure;
  AssertEquals(4, Job.Tries);
  AssertEquals(2, Job.Backoff[0]);
  AssertEquals(60, Job.Backoff[2]);
end;

initialization
  RegisterTest(TRequestPickupTest);

end.
