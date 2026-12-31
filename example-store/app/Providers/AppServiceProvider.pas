unit AppServiceProvider;

{$mode delphi}{$H+}

interface

uses
  Clermont.App;

type
  TAppServiceProvider = class(TServiceProvider)
  public
    procedure Register; override;
    procedure Boot; override;
  end;

implementation

uses
  SysUtils, Clermont.Config, Clermont.Container, Clermont.Contracts, Clermont.Http, Clermont.RateLimiter, Clermont.Gate, User, Category, CategoryObserver, CarrierService;

{ counted per user; guests are counted by IP }
function Who(Request: TObject): string;
var
  User: TUser;
begin
  User := TRequest(Request).User<TUser>;
  if User <> nil then Result := 'user:' + IntToStr(User.Id) else Result := 'ip:' + TRequest(Request).Ip;
end;

function ApiLimit(Request: TObject): TLimits;
begin
  Result := [Limit.PerMinute(120).By(Who(Request))];
end;

{ a sale costs more: it has its own limit on top of the general one }
function OrderLimit(Request: TObject): TLimits;
begin
  Result := [Limit.PerMinute(30).By(Who(Request))];
end;

function ManageCatalog(User: TUser): Boolean;
begin
  Result := User.Admin;
end;

procedure TAppServiceProvider.Register;
begin
  if Config('services.carrier.url') = '' then App.Bind(ICarrier, TLocalCarrier)
  else App.Bind(ICarrier, THttpCarrier);
end;

procedure TAppServiceProvider.Boot;
begin
  RateLimiter.Define('api', ApiLimit);
  RateLimiter.Define('orders', OrderLimit);
  Gate.Define<TUser>('manage-catalog', ManageCatalog);
  TCategory.Observe(TCategoryObserver);
end;

initialization
  App.Provider(TAppServiceProvider);

end.
