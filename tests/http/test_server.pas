{ App used by test_server.py }
program test_server;
{$mode delphi}{$H+}
uses
  {$ifdef unix}cthreads, cwstring,{$endif} Classes, SysUtils, mormot.crypt.core,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Container, Clermont.Http, Clermont.Routing, Clermont.Middleware, Clermont.Exceptions, Clermont.App, Clermont.Commands;

type
  TCounter = class(TInjectable)
  public
    Finish: LongInt;
  end;
  TCustomer = class(TBindable)
  private FId: Int64; FName: string;
  public class function ResolveRouteBinding(const Value, Field: string): TBindable; override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;
  TNew = class(TFormRequest)
  protected function Rules: TStringArray; override;
  end;
  EBroken = class(Exception);
  { fails before entering the pipeline, and logging the error fails too }
  TBroken = class(TNew)
  public procedure AfterConstruction; override;
  end;
  TC = class(TController)
  private FCounter: TCounter;
  public
    function Ping(Request: TRequest): TObject;
    function Echo(Request: TRequest): TObject;
    function Files(Request: TRequest): TObject;
    function Slow(Request: TRequest): TObject;
    function Doc(Request: TRequest): TObject;
    function Flow(Request: TRequest): TObject;
    function Big(Request: TRequest): TObject;
    function Count(Request: TRequest): TObject;
    function BlowUp(Request: TRequest): TObject;
    function Data(Request: TRequest): TObject;
    function Create(Request: TNew; Customer: TCustomer): TObject;
    function Broken(Request: TBroken): TObject;
  published
    property Counter: TCounter read FCounter write FCounter;
  end;
  TAfter = class(TMiddleware)
  private FCounter: TCounter;
  public
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
    procedure Terminate(Request: TRequest; Response: TResponse); override;
  published
    property Counter: TCounter read FCounter write FCounter;
  end;

class function TCustomer.ResolveRouteBinding(const Value, Field: string): TBindable;
var Customer: TCustomer;
begin
  if StrToIntDef(Value, 0) <= 0 then Exit(nil);
  Customer := TCustomer.Create; Customer.Id := StrToInt(Value); Customer.Name := 'Customer ' + Value; Result := Customer;
end;
function TNew.Rules: TStringArray; begin Result := ['name', 'required|string|min:3']; end;
procedure TBroken.AfterConstruction; begin inherited; raise EBroken.Create('at birth'); end;
function BadRecord(E: Exception): Boolean; begin raise Exception.Create('log is down'); Result := True; end;
function TC.Broken(Request: TBroken): TObject; begin Result := nil; end;
function TC.Ping(Request: TRequest): TObject; begin Result := Response.JsonText('{"ok":true}'); end;
function TC.Echo(Request: TRequest): TObject; begin Result := Request.All; end;
function TC.Files(Request: TRequest): TObject;
var UploadedFile: TUploadedFile; List: TJson;
begin
  List := TJson.New(jkObject);
  for UploadedFile in Request.Files do List.Put(UploadedFile.Field, string(Md5(UploadedFile.Content)) + ' ' + UploadedFile.ClientName);
  Result := List;
end;
function TC.Slow(Request: TRequest): TObject; begin Sleep(Request.QueryInt('ms')); Result := Obj(['ok', True]); end;
function TC.Doc(Request: TRequest): TObject; begin Result := Response.Download(GetEnvironmentVariable('DOC'), 'data.bin'); end;
function TC.Flow(Request: TRequest): TObject; begin Result := Response.Stream(TStringStream.Create(StringOfChar('x', Request.QueryInt('n'))), 'text/plain'); end;
function TC.Big(Request: TRequest): TObject; begin Result := Obj(['x', StringOfChar('y', Request.QueryInt('n'))]); end;
function TC.Count(Request: TRequest): TObject; begin Result := Obj(['finish', Counter.Finish]); end;
function TC.BlowUp(Request: TRequest): TObject; begin Result := nil; raise Exception.Create('blewUp' + StringOfChar('w', Request.QueryInt('n'))); end;
function TC.Data(Request: TRequest): TObject;
begin
  Result := Obj(['ip', Request.Ip, 'host', Request.HttpHost, 'url', Request.FullUrl, 'method', Request.Method, 'ua', Request.UserAgent]);
end;
function TC.Create(Request: TNew; Customer: TCustomer): TObject;
begin
  Customer.Name := Request.Validated('name');
  Result := Response.Json(Customer, 201);
end;
function TAfter.Handle(Request: TRequest; Next: TNext): TResponse; begin Result := Next(Request); end;
procedure TAfter.Terminate(Request: TRequest; Response: TResponse);
begin
  Sleep(Request.QueryInt('t'));
  InterlockedIncrement(Counter.Finish);
end;

procedure Routes;
var Value: TC;
begin
  Value := Route.Controller<TC>;
  Route.Get('/ping', Value.Ping);
  Route.Any('/echo', Value.Echo);
  Route.Post('/files', Value.Files);
  Route.Get('/slow', Value.Slow);
  Route.Get('/doc', Value.Doc);
  Route.Get('/flow', Value.Flow);
  Route.Get('/big', Value.Big);
  Route.Get('/count', Value.Count);
  Route.Get('/blowUp', Value.BlowUp);
  Route.Any('/data', Value.Data);
  Route.Get('/after', Value.Ping).Middleware(TAfter);
  Route.Get('/afterbig', Value.Big).Middleware(TAfter);
  Route.Post<TBroken>('/broken', Value.Broken);
  Route.Post<TNew, TCustomer>('/customers/{customer}', Value.Create);
end;

begin
  Config.Put('app.env', 'testing');
  Config.Put('server.max_body', 3000000);
  Config.Put('server.threads', 8);
  Config.Put('server.shutdown_timeout', 5);
  Config.Put('cors.paths', '*');
  Config.Put('cors.allowed_origins', '*');
  App.Singleton(TCounter);
  Exceptions.Report(EBroken, BadRecord);
  App.WithRouting(nil, nil, '/up', '', Routes).Run;
end.
