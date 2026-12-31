{ Examples from the routing, http, container and clermont chapters.
  Compile with framework/compile.sh framework/docs/examples/http.pas debug and run. }
program http_example;
{$mode delphi}{$H+}
uses
  {$ifdef unix}cthreads, cwstring,{$endif} SysUtils, DateUtils, Clermont.Scope, Clermont.Json, Clermont.Config, Clermont.Container, Clermont.Http, Clermont.Routing,
  Clermont.Exceptions, Clermont.Console, Clermont.RateLimiter, Clermont.Throttle, Clermont.App, Clermont.Commands;

type
  { ---- fake model: a real one inherits from TModel ---- }
  TCustomer = class(TBindable)
  private
    FId: Int64;
  public
    class function ResolveRouteBinding(const Value, Field: string): TBindable; override;
    function GetRouteKey: string; override;
  published
    property Id: Int64 read FId write FId;
  end;

  { ---- container ---- }
  IPayment = interface
    ['{B1A7D1C2-52B0-4E0E-8C6A-5E5C3E1F0A01}']
    function Charge(Value: Currency): string;
  end;
  TPixPayment = class(TService, IPayment)
  public
    function Charge(Value: Currency): string;
  end;
  TOrderService = class(TService)
  private
    FPayment: IPayment;
  public
    function Close(Total: Currency): string;
  published
    property Payment: IPayment read FPayment write FPayment;
  end;

  { ---- requests ---- }
  TStoreCustomerRequest = class(TFormRequest)
  protected
    function Authorize: Boolean; override;
    function Rules: TStringArray; override;
    procedure PrepareForValidation; override;
  end;

  { ---- controllers ---- }
  TCustomerController = class(TApiController<TCustomer, TStoreCustomerRequest, TStoreCustomerRequest>)
  public
    function Index(Request: TRequest): TObject; override;
    function Store(Request: TStoreCustomerRequest): TObject; override;
    function Show(Customer: TCustomer): TObject; override;
  end;
  TOrderController = class(TController)
  private
    FService: TOrderService;
  public
    function Close(Request: TStoreCustomerRequest; Customer: TCustomer): TObject;
    function Invoice(Request: TRequest): TObject;
  published
    property Service: TOrderService read FService write FService;
  end;

  { ---- middleware ---- }
  TEnsureUserHasRole = class(TMiddleware)
  public
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
  end;

  { ---- command ---- }
  TSendEmails = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  EInvalidOrder = class(Exception);

class function TCustomer.ResolveRouteBinding(const Value, Field: string): TBindable;
begin
  Result := nil;
  if StrToIntDef(Value, 0) <= 0 then Exit;
  Result := TCustomer.Create;
  TCustomer(Result).Id := StrToInt(Value);
end;

function TCustomer.GetRouteKey: string;
begin
  Result := IntToStr(FId);
end;

function TPixPayment.Charge(Value: Currency): string;
begin
  Result := 'pix of ' + CurrToStr(Value);
end;

function TOrderService.Close(Total: Currency): string;
begin
  Result := Payment.Charge(Total);
end;

function TStoreCustomerRequest.Authorize: Boolean;
begin
  Result := True;
end;

function TStoreCustomerRequest.Rules: TStringArray;
begin
  Result := ['name', 'required|string|max:100', 'total', 'numeric|min:0'];
end;

procedure TStoreCustomerRequest.PrepareForValidation;
begin
  if Has('nickname') then MergeIfMissing(['name', Input('nickname')]);
end;

function TCustomerController.Index(Request: TRequest): TObject;
begin
  Result := Obj(['find', Request.Query('find'), 'page', Request.Integer('page', 1)]);
end;

function TCustomerController.Store(Request: TStoreCustomerRequest): TObject;
begin
  Result := Response.Json(Request.Validated, 201).Header('X-Origin', 'example');
end;

function TCustomerController.Show(Customer: TCustomer): TObject;
begin
  Result := Customer;
end;

function TOrderController.Close(Request: TStoreCustomerRequest; Customer: TCustomer): TObject;
begin
  Result := Obj(['customer', Customer.Id, 'payment', Service.Close(Request.Money('total'))]);
end;

function TOrderController.Invoice(Request: TRequest): TObject;
begin
  AbortIf(Request.RouteInt('id') = 13, 404, 'Invoice not found');
  Result := Obj(['invoice', Request.Route('id')]);
end;

function TEnsureUserHasRole.Handle(Request: TRequest; Next: TNext): TResponse;
begin
  if Request.Header('X-Role') <> Arg(0) then Abort(403);
  Result := Next(Request).Header('X-Role-Verified', Arg(0));
end;

function TSendEmails.Signature: string;
begin
  Result := 'mail:send {user : User ID} {--queue=default : Queue name}';
end;

function TSendEmails.Description: string;
begin
  Result := 'Send the pending emails';
end;

function TSendEmails.Handle: Integer;
begin
  Info('Sending to ' + Argument('user') + ' through the queue ' + Option('queue'));
  Result := 0;
end;

function ApiLimit(Request: TObject): TLimits;
begin
  Result := [Limit.PerMinute(60).By(TRequest(Request).Ip)];
end;

function InvalidOrder(E: Exception; Request: TRequest): TResponse;
begin
  Result := Response.Json(['message', E.Message], 422);
end;

procedure AdminRoutes;
var
  Orders: TOrderController;
begin
  Orders := Route.Controller<TOrderController>;
  Route.Get('/invoices/{id}', Orders.Invoice).WhereNumber('id').Name('invoices.show').Middleware('signed');
end;

procedure ApiRoutes;
var
  Orders: TOrderController;
begin
  Orders := Route.Controller<TOrderController>;
  Route.ApiResource('customers', TCustomerController).Only(['index', 'store', 'show']);
  Route.Post<TStoreCustomerRequest, TCustomer>('/customers/{customer}/close', Orders.Close).Name('orders.close').Middleware('role:cashier');
  Route.Prefix('admin').Name('admin.').Middleware(['throttle:api']).Group(AdminRoutes);
end;

procedure ConfigureMiddleware(Middleware: TMiddlewareConfig);
begin
  Middleware.Alias('role', TEnsureUserHasRole);
end;

procedure ConfigureExceptions(Exceptions: TExceptionHandler);
begin
  Exceptions.Render(EInvalidOrder, InvalidOrder);
end;

procedure Show(Reply: TResponse);
begin
  WriteLn(Reply.Status, ' ', Reply.Content);
end;

begin
  Config.Put('app.key', '0123456789abcdef0123456789abcdef');
  App.Bind(IPayment, TPixPayment);
  RateLimiter.Define('api', ApiLimit);
  App.WithRouting(ApiRoutes).WithMiddleware(ConfigureMiddleware).WithExceptions(ConfigureExceptions).WithCommands([TSendEmails]);
  App.Boot;
  BeginScope;
  Show(App.Handle('GET', '/api/customers?find=anna&page=2'));
  Show(App.Handle('POST', '/api/customers', '{"nickname":"Anna"}'));
  Show(App.Handle('GET', '/api/customers/5'));
  Show(App.Handle('POST', '/api/customers/5/close', '{"name":"Anna","total":10.5}', ['X-Role', 'cashier']));
  Show(App.Handle('GET', Copy(Url.TemporarySignedRoute('admin.invoices.show', Now + 30 * OneMinute, ['id', 7]), Length('http://localhost') + 1, MaxInt)));
  EndScope;
  ExitCode := Cli.Call('mail:send', ['1', '--queue=slow']);
  App.Shutdown;
end.
