{ The examples from docs/ (cache, redis, limits, log, files, http, email, helpers), compiled and run
  in the mode application code uses ($mode delphi). Uses no network and no database. }
program examples_infra;

{$mode delphi}{$H+}

uses
  { out of order on purpose: shutdown must not depend on it }
  {$ifdef unix}cthreads,{$endif} Clermont.Cache, Clermont.Cache.Database, SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Support, Clermont.Encryption, Clermont.Hash,
  Clermont.Redis, Clermont.RateLimiter, Clermont.Log, Clermont.Storage, Clermont.Storage.S3, Clermont.HttpClient, Clermont.Mail, Clermont.Db, Clermont.Db.MySql, InfraKit;

type
  TReportService = class(TManaged)
  public
    Generated: Integer;
    function Generate: TCacheValue;
    function Customer(const Id: TCacheValue): TCacheValue;
    procedure Close;
    function Summary(CustomerId: Integer): TJson;
  end;

  TOrderPaid = class(TMailable)
  public
    Number: Integer;
    constructor Create(ANumber: Integer);
    procedure Build; override;
  end;

function TReportService.Generate: TCacheValue;
begin
  Inc(Generated);
  Result := ParseJson('{"total":10}');
end;

function TReportService.Customer(const Id: TCacheValue): TCacheValue;
begin
  Result := 'customer ' + Id.AsString;
end;

procedure TReportService.Close;
begin
  Inc(Generated, 100);
end;

function TReportService.Summary(CustomerId: Integer): TJson;
begin
  Result := Cache.Remember('summary', 600, Generate);
  Log.Info('Summary for customer {id}', ['id', CustomerId, 'name', Cache.Remember('customer:' + IntToStr(CustomerId), 60, Customer, CustomerId).AsString]);
end;

constructor TOrderPaid.Create(ANumber: Integer);
begin
  Number := ANumber;
end;

procedure TOrderPaid.Build;
begin
  Subject('Order ' + IntToStr(Number) + ' paid').Html('<p>Thanks!</p>').Attach('receipt.txt', 'Receipt');
end;

function ApiLimit(Request: TObject): TLimits;
begin
  Result := [Limit.PerMinute(60).By('ip'), Limit.PerDay(1000).By('account')];
end;

procedure ExampleCache;
var
  Service: TReportService;
  Name: string;
  Total: Integer;
  Active: Boolean;
  Summary: TJson;
begin
  Service := TReportService.Create;
  Cache.Put('name', 'Anna', 600);
  Name := Cache.Get('name');
  Total := Cache.Get('total', 0);
  Cache.Put('active', True);
  Active := Cache.Get('active');
  Ok((Name = 'Anna') and (Total = 0) and Active, 'cache: values');
  Summary := Service.Summary(7);
  Summary := Service.Summary(7);
  Ok((Arr.GetInt(Summary, 'total') = 10) and (Service.Generated = 1), 'cache: Remember');
  if Cache.Lock('closing', 10).Get(Service.Close) then Total := Service.Generated;
  Ok(Total = 101, 'cache: Lock');
  Cache.Lock('closing', 10).Block(5, Service.Close);
  Cache.Tags(['customers', 'sp']).Put('list', '1,2', 60);
  Cache.Tags('sp').Flush;
  Ok(Cache.Tags(['customers', 'sp']).Missing('list'), 'cache: Tags');
  Cache.PutMany(['a', 1, 'b', 'two'], 60);
end;

procedure ExampleLimit;
var
  Limit: TThrottleResult;
begin
  if not RateLimiter.Attempt('send:7', 5) then Ok(False, 'limit');
  RateLimiter.Define('api', ApiLimit);
  Limit := RateLimiter.Throttle('api', RateLimiter.Resolve('api', nil));
  Ok(Limit.Allowed and (Limit.Remaining = 59), 'named limiter');
end;

procedure FilesExample;
var
  Link: string;
begin
  Storage.Fake;
  Storage.Put('invoices/1.txt', 'content');
  Crypt.Configure(TEncrypter.GenerateKey);
  Link := Storage.TemporaryUrl('invoices/1.txt', Carbon.Now.AddMinutes(5));
  Ok((Storage.Get('invoices/1.txt') = 'content') and Str.Contains(Link, 'signature='), 'files');
end;

function OnlyFive(E: Exception; Request: TPendingRequest): Boolean;
begin
  Result := E is EHttpConnection;
end;

procedure HttpExample;
var
  Pool: TRequestPool;
  Id: string;
begin
  Http.Fake('api.example.com/*', '{"user":{"id":9}}');
  Http.PreventStrayRequests;
  Id := Http.WithToken('t').AcceptJson.Timeout(5).Retry(3, 100, OnlyFive).Post('https://api.example.com/users', ['name', 'Anna']).Throw.Value('user.id');
  Pool := Http.Pool;
  Pool.Add.Get('https://api.example.com/1');
  Pool.Add('two').Get('https://api.example.com/2');
  Pool.Send(5);
  Ok((Id = '9') and Pool[0].Ok and Pool.Named('two').Ok, 'http');
  Http.AssertSentCount(3);
  Http.StopFaking;
end;

procedure EmailExample;
begin
  Mail.Fake;
  Mail.ToAddress('anna@example.com', 'Anna').Cc('beth@example.com').Send(TOrderPaid.Create(12));
  Mail.ToAddress('anna@example.com').Queue(TOrderPaid.Create(13));
  Mail.AssertSent(TOrderPaid, 1);
  Mail.AssertQueued(TOrderPaid, 1);
  Mail.Unfake;
  Ok(True, 'e-mail');
end;

procedure ExampleHelpers;
var
  Password: string;
begin
  Carbon.SetTimezone('America/Sao_Paulo');
  Same(Str.Slug('Quick Action'), 'quick-action', 'Str');
  Same(Carbon.Now.SubDays(3).DiffForHumans, '3 days ago', 'Carbon');
  Same(Carbon.Parse('2026-12-31').AddMonthsNoOverflow(2).Format('m/d/Y'), '02/28/2027', 'Carbon.Format');
  Same(Number.Currency(1234.5), '$1,234.50', 'Number');
  Password := Hash.Make('secret', 4);
  Ok(Hash.Check('secret', Password) and (Crypt.Decrypt(Crypt.Encrypt('x')) = 'x'), 'Hash and Crypt');
end;

procedure LogExample;
var
  Settings: TLogConfig;
begin
  Settings := DefaultLogConfig('daily');
  Settings.Path := TempDir('example') + '/clermont.log';
  Log.AddChannel('journal', Settings);
  Log.WithContext(['request-id', Str.Uuid]);
  Log.Channel('journal').Error('Order failed', ['id', 5]);
  Log.Stack(['journal', 'mem']).Warning('Low stock');
  Log.FlushAll;
  Ok(True, 'log');
end;

begin
  Log.AddChannel('mem', DefaultLogConfig('array'));
  Log.SetDefault('mem');
  if GetEnvironmentVariable('DB_HOST') <> '' then
  begin
    Db.ConfigureFromEnv;
    Cache.AddStore('database', DatabaseCacheFactory());
    Cache.Store('database').Driver.LockOwner('x');
  end;
  BeginScope;
  ExampleCache;
  ExampleLimit;
  FilesExample;
  HttpExample;
  EmailExample;
  ExampleHelpers;
  LogExample;
  EndScope;
  Finish;
end.
