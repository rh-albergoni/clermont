{ Queues. The program itself is the "app": with arguments it serves queue:work and so on; without arguments it runs the
  tests, which start copies of it as workers. Needs DB_*, with DB_DATABASE=fw_queue, and redis-server installed (starts
  one on port 6390). Run with HEAPTRC="log=file"; child processes write to file.<pid>. }
program test_queue;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring, BaseUnix,{$endif}
  SysUtils, Classes, Process, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Config, Clermont.Support, Clermont.Console, Clermont.App,
  Clermont.Db, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Schema, Clermont.Redis, Clermont.Cache, Clermont.Cache.Database, Clermont.RateLimiter, Clermont.Encryption, Clermont.Exceptions, Clermont.Log,
  Clermont.Serializer, Clermont.Queue, Clermont.Queue.Database, Clermont.Queue.Redis, Clermont.Queue.Worker, Clermont.Queue.Middleware, Clermont.Queue.Commands, Clermont.Queue.Mail,
  Clermont.Database, Clermont.Orm, Clermont.Query, Clermont.Mail,
  InfraKit;

type
  TColor = (colorBlue, colorGreen);
  TColors = set of TColor;

  { fake model: exists if the key is below 100 }
  TCustomer = class(TBindable)
  private
    FId: Int64;
    FName: string;
  public
    function GetRouteKey: string; override;
    class function ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable; override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

  TAddress = class(TManaged)
  private
    FStreet: string;
  published
    property Street: string read FStreet write FStreet;
  end;

  TMyService = class(TService)
  public
    function Doubled(Count: Int64): Int64;
  end;

  TAll = class(TJob)
  private
    FI: Integer;
    FI64: Int64;
    FQ: QWord;
    FS: string;
    FB: Boolean;
    FD: TDateTime;
    FM: Currency;
    FF: Double;
    FColor: TColor;
    FColors: TColors;
    FNames: TArray<string>;
    FNums: TArray<Int64>;
    FPrices: TArray<Currency>;
    FDates: TArray<TDateTime>;
    FJ: TJson;
    FCustomer: TCustomer;
    FCustomers: TManagedList;
    FEnd: TAddress;
    FSrv: TMyService;
    FOutside: string;
  public
    procedure Handle; override;
  published
    property Int: Integer read FI write FI;
    property I64: Int64 read FI64 write FI64;
    property Unsigned: QWord read FQ write FQ;
    property Text: string read FS write FS;
    property Flag: Boolean read FB write FB;
    property Moment: TDateTime read FD write FD;
    property Amount: Currency read FM write FM;
    property Float: Double read FF write FF;
    property Color: TColor read FColor write FColor;
    property Colors: TColors read FColors write FColors;
    property Names: TArray<string> read FNames write FNames;
    property Nums: TArray<Int64> read FNums write FNums;
    property Prices: TArray<Currency> read FPrices write FPrices;
    property Dates: TArray<TDateTime> read FDates write FDates;
    property Json: TJson read FJ write FJ;
    property Customer: TCustomer read FCustomer write FCustomer;
    property Customers: TManagedList read FCustomers write FCustomers;
    property Address: TAddress read FEnd write FEnd;
    property Service: TMyService read FSrv write FSrv;
    property Outside: string read FOutside write FOutside stored False;
  end;

  { writes a row to the marks table: proof that it ran, and how many times }
  TMark = class(TJob)
  private
    FKey: string;
    FN: Int64;
    FMs: Integer;
  public
    constructor Create(const AKey: string; AN: Int64 = 0; AMs: Integer = 0); reintroduce; overload;
    procedure Handle; override;
    procedure Failed(E: Exception); override;
  published
    property Key: string read FKey write FKey;
    property Number: Int64 read FN write FN;
    property Ms: Integer read FMs write FMs;
  end;

  { fails until attempt N }
  TFlaky = class(TMark)
  public
    procedure Configure; override;
    procedure Handle; override;
  end;

  TFailure = class(TMark)
  public
    procedure Handle; override;
  end;
  TManualFailure = class(TMark)
  public
    procedure Handle; override;
  end;
  TTwoExceptions = class(TMark)
  public
    procedure Configure; override;
    procedure Handle; override;
  end;
  TDeadline = class(TMark)
  public
    procedure Configure; override;
    procedure Handle; override;
  end;
  TBack = class(TMark)
  public
    procedure Configure; override;
    procedure Handle; override;
  end;
  TDeleteAndTransaction = class(TMark)
  public
    procedure Handle; override;
  end;
  TUnique = class(TMark, ShouldBeUnique)
  public
    function UniqueId: string; override;
  end;
  TUniqueFailure = class(TUnique)
  public
    procedure Handle; override;
  end;
  TUniqueUntil = class(TMark, ShouldBeUniqueUntilProcessing)
  public
    procedure Handle; override;
  end;
  TSecret = class(TMark, ShouldBeEncrypted)
  end;
  TWithModel = class(TMark)
  private
    FCustomer: TCustomer;
  public
    procedure Handle; override;
  published
    property Customer: TCustomer read FCustomer write FCustomer;
  end;
  TWithModelSilent = class(TWithModel)
  public
    procedure Configure; override;
  end;
  TChainGrows = class(TMark)
  public
    procedure Handle; override;
  end;
  TBatchGrows = class(TMark)
  public
    procedure Handle; override;
  end;
  TBatchCancel = class(TMark)
  public
    procedure Handle; override;
    function Middleware: TJobMiddlewares; override;
  end;
  TBatchNotice = class(TMark)
  public
    procedure Handle; override;
  end;
  TStuck = class(TMark)
  public
    procedure Configure; override;
    procedure Handle; override;
  end;
  TStuckFailure = class(TStuck)
  public
    procedure Configure; override;
  end;
  TPolite = class(TMark)
  public
    procedure Handle; override;
  end;

  TMiddle = class(TMark)
  private
    FKind: string;
  public
    function Middleware: TJobMiddlewares; override;
    procedure Handle; override;
  published
    property Kind: string read FKind write FKind;
  end;
  TMyMiddleware = class(TJobMiddleware)
  private
    FSrv: TMyService;
  public
    procedure Handle(Job: TJob; Next: TJobNext); override;
  published
    property Srv: TMyService read FSrv write FSrv;
  end;

  { real model, with soft delete and a global scope }
  TProduct = class;
  TProduct = class(TModel<TProduct>)
  private
    FId: Int64;
    FName: string;
    FDeletedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
  end;
  TWithProduct = class(TMark)
  private
    FProduct: TProduct;
    FList: TCollection<TProduct>;
  public
    procedure Handle; override;
  published
    property Product: TProduct read FProduct write FProduct;
    property List: TCollection<TProduct> read FList write FList;
  end;
  THello = class(TMailable)
  public
    procedure Build; override;
  end;

  { used for timing }
  TNothing = class(TJob)
  private
    FN: Int64;
  public
    procedure Handle; override;
  published
    property Number: Int64 read FN write FN;
  end;

var
  Conn: string; { connection under test }
  LastError: string;
  Events: array[TQueueEvent] of LongInt;

procedure Mark(const Key: string; Count: Int64 = 0; Attempt: Integer = 1);
begin
  Db.Execute('INSERT INTO marks (label, n, attempt, pid) VALUES (?, ?, ?, ?)', [Key, Count, Attempt, Int64(GetProcessID)]);
end;

function Account(const Key: string): Int64;
begin
  Result := Db.Scalar('SELECT COUNT(*) FROM marks WHERE label = ?', DbParams([Key])).AsInt;
end;

function Failures: Int64;
begin
  Result := Db.Scalar('SELECT COUNT(*) FROM failed_jobs', nil).AsInt;
end;

function LastFailure: string;
begin
  Result := Db.Scalar('SELECT exception FROM failed_jobs ORDER BY id DESC LIMIT 1', nil).AsText;
end;

{ ---------- classes ---------- }

function TCustomer.GetRouteKey: string;
begin
  Result := IntToStr(FId);
end;

class function TCustomer.ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable;
var
  Customer: TCustomer;
begin
  if StrToInt(Value) >= 100 then Exit(nil);
  Customer := TCustomer.Create;
  Customer.FId := StrToInt(Value);
  Customer.FName := 'customer ' + Value;
  Result := Customer;
end;

function TMyService.Doubled(Count: Int64): Int64;
begin
  Result := Count * 2;
end;

procedure TAll.Handle;
begin
  LastError := 'ran ' + IntToStr(Service.Doubled(Int)) + ' ' + Customer.Name;
end;

constructor TMark.Create(const AKey: string; AN: Int64; AMs: Integer);
begin
  FKey := AKey;
  FN := AN;
  FMs := AMs;
end;

procedure TMark.Handle;
begin
  if Ms > 0 then Sleep(Ms);
  Mark(Key, Number, Attempts);
end;

procedure TMark.Failed(E: Exception);
begin
  Mark(Key + ':failed:' + E.ClassName, Number);
end;

procedure TFlaky.Configure;
begin
  Tries := 5;
  Backoff := [0, 0];
end;

procedure TFlaky.Handle;
begin
  inherited Handle;
  if Attempts < Number then raise Exception.Create('not yet');
  Mark(Key + ':ok');
end;

procedure TFailure.Handle;
begin
  inherited Handle;
  raise EConvertError.Create('broke at café');
end;

procedure TManualFailure.Handle;
begin
  Fail('do not want to');
end;

procedure TTwoExceptions.Configure;
begin
  Tries := 0;
  MaxExceptions := 2;
end;

procedure TTwoExceptions.Handle;
begin
  inherited Handle;
  if Attempts = 1 then Release else raise Exception.Create('x');
end;

procedure TDeadline.Configure;
begin
  RetryFor := 3600;
end;

procedure TDeadline.Handle;
begin
  inherited Handle;
  if Attempts < 4 then raise Exception.Create('x');
end;

procedure TBack.Configure;
begin
  Tries := 3;
end;

procedure TBack.Handle;
begin
  Mark(Key, Attempts);
  if Attempts < 3 then Release(Number);
end;

{ whatever was left in an open transaction is rolled back, and the Release still counts }
procedure TDeleteAndTransaction.Handle;
begin
  if Attempts > 1 then
  begin
    Mark(Key + ':back');
    Exit;
  end;
  Db.BeginTransaction;
  Mark(Key + ':inside');
  Release;
end;

function TUnique.UniqueId: string;
begin
  Result := IntToStr(Number);
end;

procedure TUniqueFailure.Handle;
begin
  raise Exception.Create('x');
end;

procedure TUniqueUntil.Handle;
begin
  inherited Handle;
  { the lock was already released: an identical job gets in }
  if Number = 0 then
    if TUniqueUntil.Create(Key, 1).OnConnection(Conn).Dispatch <> '' then Mark(Key + ':entered');
end;

procedure TWithModel.Handle;
begin
  Mark(Key + ':' + Customer.Name);
end;

procedure TWithModelSilent.Configure;
begin
  DeleteWhenMissingModels := True;
end;

procedure TChainGrows.Handle;
begin
  inherited Handle;
  PrependToChain(TMark.Create(Key, 2));
  AppendToChain(TMark.Create(Key, 9));
end;

procedure TBatchGrows.Handle;
begin
  inherited Handle;
  Batch.Add([TMark.Create(Key, 100), TMark.Create(Key, 101)]);
end;

procedure TBatchCancel.Handle;
begin
  inherited Handle;
  if Number = 1 then Batch.Cancel;
end;

function TBatchCancel.Middleware: TJobMiddlewares;
begin
  Result := [TSkipIfBatchCancelled.Create];
end;

procedure TBatchNotice.Handle;
begin
  Mark(Key + ':notice', Batch.ProcessedJobs);
end;

procedure TStuck.Configure;
begin
  Tries := 2;
  Timeout := 1;
end;

procedure TStuck.Handle;
begin
  Mark(Key, Attempts);
  if Attempts = 1 then Sleep(15000);
  Mark(Key + ':wrapUp', Attempts);
end;

procedure TStuckFailure.Configure;
begin
  inherited Configure;
  FailOnTimeout := True;
end;

procedure TPolite.Handle;
var
  I: Integer;
begin
  Mark(Key + ':start');
  for I := 1 to 400 do
  begin
    if Interrupted then
    begin
      Mark(Key + ':interrupted');
      Exit;
    end;
    Sleep(20);
  end;
end;

function IsConversion(E: Exception): Boolean;
begin
  Result := E is EConvertError;
end;

function TMiddle.Middleware: TJobMiddlewares;
begin
  Result := nil;
  if Kind = 'own' then Result := [TMyMiddleware.Create, TSkip.When(False)]
  else if Kind = 'skip' then Result := [TSkip.When(True)]
  else if Kind = 'release' then Result := [TRelease.When(Attempts = 1)]
  else if Kind = 'limit' then Result := [TRateLimited.Create('two').ReleaseAfter(0)]
  else if Kind = 'alone' then Result := [TWithoutOverlapping.Create('x').ReleaseAfter(0)]
  else if Kind = 'brake' then Result := [TThrottlesExceptions.Create(1, 100).By(Key).When(IsConversion)]
  else if Kind = 'giveUp' then Result := [TFailOnException.Create([EConvertError])];
end;

procedure TMiddle.Handle;
begin
  inherited Handle;
  if (Kind = 'brake') or (Kind = 'giveUp') then raise EConvertError.Create('middle');
end;

procedure TMyMiddleware.Handle(Job: TJob; Next: TJobNext);
begin
  Mark('before', Srv.Doubled(TMiddle(Job).Number));
  Next(Job);
  Mark('after');
end;

procedure OnlyNew(Query: TQuery<TProduct>);
begin
  Query.Where('name', '<>', 'hidden');
end;

class procedure TProduct.Configure(Model: TModelInfo);
begin
  Model.Fillable(['name']);
  Model.SoftDeletes;
  AddGlobalScope(Model, 'fresh', OnlyNew);
end;

procedure TWithProduct.Handle;
begin
  Mark(Key + ':' + Product.Name + ':' + IntToStr(List.Count) + ':' + List[0].Name, List.ItemClass.InstanceSize);
end;

procedure THello.Build;
begin
  Subject('Hello from the café queue').Html('<p>hi, action</p>');
end;

procedure TNothing.Handle;
begin
end;

function Two(Request: TObject): TLimits;
begin
  Result := [Limit.PerMinute(2).By(TMiddle(Request).Key)];
end;

procedure BatchFinish(Batch: TBatch; E: Exception);
begin
  Mark('batch:' + Batch.Name + ':then', Batch.PendingJobs);
end;

procedure BatchError(Batch: TBatch; E: Exception);
begin
  Mark('batch:' + Batch.Name + ':catch:' + E.ClassName, Batch.FailedJobs);
end;

procedure BatchAlways(Batch: TBatch; E: Exception);
begin
  Mark('batch:' + Batch.Name + ':finally', Batch.Progress);
end;

procedure BatchStep(Batch: TBatch; E: Exception);
begin
  Mark('batch:' + Batch.Name + ':progress', Batch.ProcessedJobs);
end;

procedure ChainError(E: Exception);
begin
  Mark('chain:error:' + E.ClassName);
end;

procedure ReceiveText(const Data: string);
begin
  Mark('handler:' + Data);
end;

procedure Notify(Kind: TQueueEvent; Job: TQueuedJob; E: Exception);
begin
  InterlockedIncrement(Events[Kind]);
end;

{ ---------- app ---------- }

procedure Prepare;
var
  Settings: TRedisConfig;
  CurrentSettings: TMailConfig;
begin
  Db.ConfigureFromEnv;
  Settings := DefaultRedisConfig;
  Settings.Host := '127.0.0.1';
  Settings.Port := 6390;
  Settings.MaxConns := 40;
  Settings.Prefix := 'tq:';
  Redis.Configure(Settings);
  Redis.AddConnection('cache', Settings);
  Cache.AddStore('redis', TRedisStore.Create(Redis.Connection('cache'), 'c:'));
  Cache.SetDefault('redis');
  Crypt.Configure('base64:MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE=');
  Config.Put('queue.default', 'database');
  Config.Put('queue.connections.database.driver', 'database');
  Config.Put('queue.connections.database.retry_after', EnvInt('TEST_RETRY', 90));
  Config.Put('queue.connections.redis.driver', 'redis');
  Config.Put('queue.connections.redis.retry_after', EnvInt('TEST_RETRY', 90));
  CurrentSettings := DefaultMailConfig('smtp');
  CurrentSettings.Host := '127.0.0.1';
  CurrentSettings.Port := 18325;
  CurrentSettings.Encryption := 'none';
  CurrentSettings.FromAddress := 'app@example.com';
  Mail.AddMailer('smtp', CurrentSettings);
  Mail.SetDefault('smtp');
  Bus.BatchCallback('wrapUp', BatchFinish);
  Bus.BatchCallback('error', BatchError);
  Bus.BatchCallback('always', BatchAlways);
  Bus.BatchCallback('step', BatchStep);
  Bus.ChainCallback('chain', ChainError);
  Queue.Handler('text', ReceiveText);
  QueueEventHook := Notify;
  RateLimiter.Define('two', Two);
end;

procedure Tables;
var
  Table: TBlueprint;
begin
  Schema.DropIfExists('jobs');
  Schema.DropIfExists('job_batches');
  Schema.DropIfExists('failed_jobs');
  Schema.DropIfExists('marks');
  Schema.DropIfExists('products');
  Table := Schema.Create('products');
  Table.Id;
  Table.Str('name');
  Table.SoftDeletes;
  { same as stubs/migrations/create_jobs_table.stub }
  Table := Schema.Create('jobs');
  Table.Id;
  Table.Str('queue').Index;
  Table.LongText('payload');
  Table.UnsignedSmallInteger('attempts');
  Table.UnsignedInteger('reserved_at').Nullable;
  Table.UnsignedInteger('available_at');
  Table.UnsignedInteger('created_at');
  Table := Schema.Create('job_batches');
  Table.Str('id').Primary;
  Table.Str('name');
  Table.Integer('total_jobs');
  Table.Integer('pending_jobs');
  Table.Integer('failed_jobs');
  Table.LongText('failed_job_ids');
  Table.MediumText('options').Nullable;
  Table.Integer('cancelled_at').Nullable;
  Table.Integer('created_at');
  Table.Integer('finished_at').Nullable;
  Table := Schema.Create('failed_jobs');
  Table.Id;
  Table.Str('uuid').Unique;
  Table.Str('connection');
  Table.Str('queue');
  Table.LongText('payload');
  Table.LongText('exception');
  Table.Timestamp('failed_at').UseCurrent;
  Table.Index(['connection', 'queue', 'failed_at']);
  Table := Schema.Create('marks');
  Table.Id;
  Table.Str('label').Index;
  Table.BigInteger('n');
  Table.Integer('attempt');
  Table.Integer('pid');
  Db.Execute('DELETE FROM marks');
end;

procedure CleanUp;
var
  QueueEvent: TQueueEvent;
begin
  Db.Execute('DELETE FROM marks');
  Db.Execute('DELETE FROM failed_jobs');
  Db.Execute('DELETE FROM job_batches');
  Queue.Connection('database').Clear;
  Redis.FlushDb;
  for QueueEvent := Low(QueueEvent) to High(QueueEvent) do Events[QueueEvent] := 0;
end;

{ worker in this same instance, until the queue is empty }
function Work(Threads: Integer = 1; const Queues: string = 'default'; Tries: Integer = 1): Integer;
var
  WorkerOptions: TWorkerOptions;
begin
  WorkerOptions := DefaultWorkerOptions;
  WorkerOptions.Connection := Conn;
  WorkerOptions.Queues := SplitList(Queues);
  WorkerOptions.Workers := Threads;
  WorkerOptions.Run.Tries := Tries;
  WorkerOptions.StopWhenEmpty := True;
  WorkerOptions.Quiet := True;
  Result := RunWorker(WorkerOptions);
end;

function Size: Int64;
begin
  Result := Queue.Connection(Conn).Size;
end;

{ ---------- tests ---------- }

procedure TestSerialization;
var
  Everything, NewEverything: TAll;
  Left, Right: string;
  List: TManagedList;
  Customer: TCustomer;
begin
  Everything := TAll.Create;
  Everything.Int := -7;
  Everything.I64 := High(Int64);
  Everything.Unsigned := High(QWord);
  Everything.Text := 'action "x"'#10#9'\ end';
  Everything.Flag := True;
  Everything.Moment := EncodeDate(2026, 12, 31) + EncodeTime(23, 59, 58, 123);
  Everything.Amount := 900719925474.0993;
  Everything.Float := 0.1;
  Everything.Color := colorGreen;
  Everything.Colors := [colorBlue, colorGreen];
  Everything.Names := ['a', '', 'ç'];
  Everything.Nums := [1, Low(Int64)];
  Everything.Prices := [0.01, 1234.5678];
  Everything.Dates := [Everything.Moment, 0];
  Everything.Json := Obj(['x', 1, 'y', ListOf([1, 'two'])]);
  Customer := TCustomer.Create;
  Customer.Id := 7;
  Everything.Customer := Customer;
  List := TManagedList.Create;
  List.Add(Customer);
  Everything.Customers := List;
  Everything.Address := TAddress.Create;
  Everything.Address.Street := 'Street 1';
  Everything.Outside := 'does not go';
  Left := SerializeObject(Everything);
  NewEverything := TAll.Create;
  RestoreObject(NewEverything, Left);
  Right := SerializeObject(NewEverything);
  Same(Right, Left, 'serializes and restores the same');
  Ok((NewEverything.I64 = High(Int64)) and (NewEverything.Unsigned = High(QWord)) and (NewEverything.Amount = Everything.Amount) and (Abs(NewEverything.Moment - Everything.Moment) < 1 / 864000000), 'exact numbers, money and date');
  Ok((Length(NewEverything.Names) = 3) and (NewEverything.Names[2] = 'ç') and (NewEverything.Prices[1] = 1234.5678), 'lists');
  Same(NewEverything.Customer.Name, 'customer 7', 'model read again by its key');
  Ok((NewEverything.Customers.Count = 1) and (TCustomer(NewEverything.Customers[0]).Id = 7), 'list of models');
  Same(NewEverything.Address.Street + '|' + NewEverything.Outside, 'Street 1|', 'plain object; stored False is left out');
  Ok((Pos('Service', Left) = 0) and (Pos('Name"', Left) = 0), 'dependency is not saved; only the key of the model goes in');
  Everything.DispatchSync;
  Same(LastError, 'ran -14 customer 7', 'dependency injected into Handle');
end;

type
  TNotRegistered = class(TJob)
  public
    procedure Handle; override;
  end;

procedure TNotRegistered.Handle;
begin
end;

procedure PNotRegistered;
begin
  TNotRegistered.Create.Dispatch;
end;

procedure PWithoutKey;
var
  Job: TWithModel;
begin
  Job := TWithModel.Create('x');
  Job.Customer := TCustomer.Create;
  Job.Dispatch;
end;

procedure PBinary;
begin
  TMark.Create('x'#255#254).Dispatch;
end;

procedure PSync;
begin
  TFailure.Create('sync').DispatchSync;
end;

procedure TestSync;
begin
  TMark.Create('sync').DispatchSync;
  SameInt(Account('sync'), 1, 'DispatchSync runs right away');
  Raises(PSync, EConvertError, 'sync exception reaches the caller');
  SameInt(Account('sync:failed:EConvertError'), 1, 'sync calls Failed');
  SameInt(Failures, 0, 'sync does not write to failed_jobs');
  Raises(PNotRegistered, EQueue, 'unregistered job raises on dispatch');
  Raises(PWithoutKey, ESerializer, 'model without a key raises on dispatch');
  Raises(PBinary, ESerializer, 'text that is not UTF-8 raises on dispatch');
  TMark.Create('se').OnConnection('sync').DispatchIf(False);
  TMark.Create('se').OnConnection('sync').DispatchUnless(False);
  SameInt(Account('se'), 1, 'DispatchIf and DispatchUnless');
  TMark.Create('null').OnConnection('null').Dispatch;
  SameInt(Account('null'), 0, 'null connection discards');
  Bus.Chain([TMark.Create('cs', 1), TMark.Create('cs', 2)]).OnConnection('sync').Dispatch;
  SameInt(Account('cs'), 2, 'chain in sync');
end;

{ a server thread handling a request }
procedure AsRequest(Index: Integer);
begin
  TMark.Create('after', 0, 50).DispatchAfterResponse;
  SameInt(Account('after'), 0, 'DispatchAfterResponse waits for the request to finish');
end;

procedure TestAfterResponse;
begin
  InThreads(1, AsRequest);
  DrainDeferred;
  SameInt(Account('after'), 1, 'and runs right after, on another thread');
end;

procedure TestCycle;
var
  Json: TJson;
  Url: string;
begin
  CleanUp;
  Url := TMark.Create('one').OnConnection(Conn).Dispatch;
  Ok(Str.IsUuid(Url), Conn + ': Dispatch returns the uuid');
  if Conn = 'database' then
  begin
    Json := ParseJson(Db.Scalar('SELECT payload FROM jobs', nil).AsText);
    Same(Json.Get('uuid').AsString + Json.Get('displayName').AsString + Json.Get('data.commandName').AsString, Url + 'TMarkTMark', 'payload in the expected format');
  end;
  SameInt(Size, 1, Conn + ': Size');
  Work;
  SameInt(Account('one'), 1, Conn + ': ran once');
  SameInt(Size, 0, Conn + ': queue empty at the end');
  Ok((Events[qeProcessing] = 1) and (Events[qeProcessed] = 1), Conn + ': before and after notices');

  TFlaky.Create('unstable', 3).OnConnection(Conn).Dispatch;
  Work;
  Ok((Account('unstable') = 3) and (Account('unstable:ok') = 1), Conn + ': retries until it works');
  SameInt(Failures, 0, Conn + ': no failure recorded');

  TFailure.Create('failure').OnConnection(Conn).Dispatch;
  Work(1, 'default', 2);
  Ok((Account('failure') = 2) and (Account('failure:failed:EConvertError') = 1) and (Failures = 1), Conn + ': runs out of --tries, calls Failed and records it');
  Same(LastFailure, 'EConvertError: broke at café', Conn + ': exception kept');
  SameInt(Size, 0, Conn + ': failed job leaves the queue');

  Cli.Call('queue:retry all --quiet');
  SameInt(Failures, 0, Conn + ': queue:retry removes it from the failed jobs');
  Work(1, 'default', 2);
  SameInt(Account('failure'), 4, Conn + ': and resets the attempts');

  CleanUp;
  TManualFailure.Create('manual').OnConnection(Conn).Dispatch;
  Work(1, 'default', 5);
  Ok((Failures = 1) and (Account('manual:failed:EManuallyFailed') = 1), Conn + ': Fail does not retry');

  TTwoExceptions.Create('two').OnConnection(Conn).Dispatch;
  Work;
  SameInt(Account('two'), 3, Conn + ': MaxExceptions counts exceptions, not releases');

  TDeadline.Create('due').OnConnection(Conn).Dispatch;
  Work;
  SameInt(Account('due'), 4, Conn + ': RetryFor takes the place of Tries');

  TBack.Create('back', 0).OnConnection(Conn).Dispatch;
  Work;
  SameInt(Account('back'), 3, Conn + ': Release puts it back in the queue and counts an attempt');

  TDeleteAndTransaction.Create('tx').OnConnection(Conn).Dispatch;
  Work(1, 'default', 3);
  Ok((Account('tx:inside') = 0) and (Account('tx:back') = 1), Conn + ': forgotten transaction is rolled back, Release counts');
end;

procedure TestDelay;
begin
  CleanUp;
  Carbon.SetTestNow(Carbon.Now);
  TMark.Create('delay').OnConnection(Conn).Delay(60).Dispatch;
  TMark.Create('delay').OnConnection(Conn).Delay(Carbon.Now.AddMinutes(2).ToDateTime).Dispatch;
  Work;
  SameInt(Account('delay'), 0, Conn + ': delayed job does not run early');
  SameInt(Queue.Connection(Conn).DelayedSize, 2, Conn + ': DelayedSize');
  Carbon.Travel(61);
  Work;
  SameInt(Account('delay'), 1, Conn + ': runs after 60 s');
  Carbon.Travel(60);
  Work;
  SameInt(Account('delay'), 2, Conn + ': Delay with a date');

  TBack.Create('wait', 30).OnConnection(Conn).Dispatch;
  Work;
  Work;
  SameInt(Account('wait'), 1, Conn + ': Release(30) waits');
  Carbon.Travel(31);
  Work;
  SameInt(Account('wait'), 2, Conn + ': and comes back');
  Carbon.SetTestNow;
end;

{ expired reservation: another worker takes it, and the first one does not interfere }
procedure TestReservation;
var
  Connection: TQueueConnection;
  Left, Right: TQueuedJob;
begin
  CleanUp;
  Connection := Queue.Connection(Conn);
  Carbon.SetTestNow(Carbon.Now);
  TMark.Create('r').OnConnection(Conn).Dispatch;
  Left := Connection.Pop('default', 0);
  Ok((Left <> nil) and (Connection.Pop('default', 0) = nil), Conn + ': reserved job is not handed out twice');
  SameInt(Connection.ReservedSize, 1, Conn + ': ReservedSize');
  Carbon.Travel(Connection.RetryAfter + 1);
  Right := Connection.Pop('default', 0);
  Ok((Right <> nil) and (Right.Attempts = 2) and (Right.Uuid = Left.Uuid), Conn + ': comes back after retry_after, on attempt 2');
  Ok(not Connection.Remove(Left), Conn + ': the old owner cannot delete it');
  Ok(not Connection.Release(Left, Left.RawBody, 0), Conn + ': nor release it twice');
  SameInt(Connection.Size, 1, Conn + ': still just one');
  Ok(Connection.Remove(Right), Conn + ': the current owner deletes it');
  Carbon.SetTestNow;
  Connection.Push('{spoiled', 'default', 0);
  Work;
  Ok((Connection.Size = 0) and (Failures = 1), Conn + ': unreadable content becomes a failed job and does not block the queue');
end;

procedure TestPriority;
var
  I: Integer;
  Content: string;
  List, Json: TJson;
begin
  CleanUp;
  for I := 1 to 3 do
  begin
    TMark.Create('low', I).OnConnection(Conn).OnQueue('low').Dispatch;
    TMark.Create('high', I).OnConnection(Conn).OnQueue('high').Dispatch;
  end;
  Work(1, 'high,low');
  List := Db.Select('SELECT label, n FROM marks ORDER BY id');
  Content := '';
  Json := List.First;
  while Json <> nil do
  begin
    Content := Content + Json.Get('label').AsString[1] + Json.Get('n').AsString;
    Json := Json.Next;
  end;
  Same(Content, 'h1h2h3l1l2l3', Conn + ': priority and arrival order');
end;

procedure PUniqueArray;
begin
  TUnique.Create('u', 9).OnConnection(Conn).Dispatch;
end;

procedure TestUnique;
begin
  CleanUp;
  Ok(TUnique.Create('u', 1).OnConnection(Conn).Dispatch <> '', Conn + ': unique job goes in');
  Same(TUnique.Create('u', 1).OnConnection(Conn).Dispatch, '', Conn + ': the duplicate does not');
  Ok(TUnique.Create('u', 2).OnConnection(Conn).Dispatch <> '', Conn + ': another UniqueId goes in');
  Work;
  SameInt(Account('u'), 2, Conn + ': two ran');
  Ok(TUnique.Create('u', 1).OnConnection(Conn).Dispatch <> '', Conn + ': allowed again once it finishes');
  TUniqueFailure.Create('uf', 5).OnConnection(Conn).Dispatch;
  Work;
  Ok(TUniqueFailure.Create('uf', 5).OnConnection(Conn).Dispatch <> '', Conn + ': a failure also releases the lock');
  Cache.AddStore('array', TArrayStore.Create);
  Cache.SetDefault('array');
  Raises(PUniqueArray, EQueue, Conn + ': unique job with a cache the worker cannot see raises', 'array');
  Cache.SetDefault('redis');
  CleanUp;
  TUniqueUntil.Create('upTo').OnConnection(Conn).Dispatch;
  Work;
  Ok((Account('upTo') = 2) and (Account('upTo:entered') = 1), Conn + ': UntilProcessing releases on start');
end;

procedure TestData;
var
  Job: TWithModel;
  Part: string;
begin
  CleanUp;
  TSecret.Create('secret').OnConnection(Conn).Dispatch;
  if Conn = 'database' then
  begin
    Part := Db.Scalar('SELECT payload FROM jobs', nil).AsText;
    Ok((Pos('secret', Part) = 0) and (Pos('Key', Part) = 0), 'encrypted data in the queue');
  end;
  Work;
  SameInt(Account('secret'), 1, Conn + ': decrypted in the worker');

  Job := TWithModel.Create('m');
  Job.Customer := TCustomer.Create;
  Job.Customer.Id := 7;
  Job.OnConnection(Conn).Dispatch;
  Job.Customer.Id := 500;
  Job.Dispatch;
  Work(1, 'default', 5);
  Ok((Account('m:customer 7') = 1) and (Failures = 1), Conn + ': model is read again; a deleted one fails without retrying');
  Job := TWithModelSilent.Create('m');
  Job.Customer := TCustomer.Create;
  Job.Customer.Id := 500;
  Job.OnConnection(Conn).Dispatch;
  Work;
  Ok((Failures = 1) and (Size = 0), Conn + ': DeleteWhenMissingModels discards');

  Queue.PushCall('text', 'hello', '', 0, Conn);
  Work;
  SameInt(Account('handler:hello'), 1, Conn + ': Queue.PushCall (the mail hook)');
end;

procedure TestOrm;
var
  Product, CurrentProduct: TProduct;
  Job: TWithProduct;
  Process: TProcess;
  Dir: string;
begin
  CleanUp;
  Product := TProduct.New(['name', 'pen']);
  CurrentProduct := TProduct.New(['name', 'lapis']);
  Job := TWithProduct.Create('p');
  Job.Product := Product;
  Job.List := TProduct.OrderByDesc('id').Get;
  Job.OnConnection(Conn).Dispatch;
  Product.Name := 'hidden';
  Product.Save;
  CurrentProduct.Delete;
  Work;
  SameInt(Account('p:hidden:' + IntToStr(Job.List.Count) + ':lapis'), 1, Conn + ': ORM model and collection, with soft delete and global scope');
  Product.ForceDelete;
  Job.Dispatch;
  Work;
  Ok((Failures = 1) and (Pos('no longer exists', LastFailure) > 0), Conn + ': model deleted for good');

  CleanUp;
  Queue.Route(TSendQueuedMail, 'emails', Conn);
  Dir := TempDir('smtp-queue-' + Conn);
  Process := Spawn('/usr/bin/env', ['python3', '-I', FixturesDir + 'smtp.py', '18325', 'pure', Dir]);
  try
    Ok(WaitPort(18325), 'test smtp');
    Mail.ToAddress('anna@example.com').Queue(THello.Create);
    Mail.ToAddress('anna@example.com').Later(100, THello.Create, 'other');
    SameInt(Queue.Connection(Conn).Size('emails'), 1, Conn + ': Mail.Queue becomes a job, on the routed queue');
    SameInt(Queue.Connection(Conn).DelayedSize('other'), 1, Conn + ': Mail.Later delays');
    Work(1, 'emails');
    Ok((Failures = 0) and FileExists(Dir + '/1.json') and not FileExists(Dir + '/2.json'), Conn + ': the worker delivers over SMTP');
    Mail.ToAddress('nobody@example.com').Queue(THello.Create);
    Work(1, 'emails');
    Ok((Failures = 1) and (Queue.Connection(Conn).Size('emails') = 0), Conn + ': permanent rejection fails without retrying');
    Mail.ToAddress('full@example.com').Queue(THello.Create);
    Work(1, 'emails');
    Ok((Failures = 1) and (Queue.Connection(Conn).DelayedSize('emails') = 1), Conn + ': temporary rejection is retried later');
  finally
    Stop(Process);
  end;
  Queue.Connection(Conn).Clear('emails');
  Queue.Connection(Conn).Clear('other');
end;

procedure TestChain;
var
  List, Json: TJson;
  Content: string;
begin
  CleanUp;
  Bus.Chain([TMark.Create('c', 1), TChainGrows.Create('c', 1), TMark.Create('c', 3)]).OnConnection(Conn).OnQueue('chain').Dispatch;
  Work(3, 'chain');
  List := Db.Select('SELECT n FROM marks ORDER BY id');
  Content := '';
  Json := List.First;
  while Json <> nil do
  begin
    Content := Content + Json.Get('n').AsString;
    Json := Json.Next;
  end;
  Same(Content, '11239', Conn + ': chain in order, on its own queue, with Prepend and Append');
  CleanUp;
  Bus.Chain([TMark.Create('c', 1), TFailure.Create('c', 2), TMark.Create('c', 3)]).OnConnection(Conn).CatchDo('chain').Dispatch;
  Work;
  Ok((Account('c') = 2) and (Account('chain:error:EConvertError') = 1), Conn + ': a failure stops the chain and calls CatchDo');
end;

procedure TestBatch;
var
  Batch: TBatch;
begin
  CleanUp;
  Batch := Bus.Batch([TMark.Create('l', 1), TMark.Create('l', 2), Bus.Chain([TMark.Create('l', 3), TMark.Create('l', 4)])])
    .Name('ok').OnConnection(Conn).ThenDo(BatchFinish).ThenDo(TBatchNotice.Create('l')).CatchDo(BatchError).FinallyDo('always')
    .ProgressDo(BatchStep).Dispatch;
  Ok((Batch.TotalJobs = 4) and (Batch.PendingJobs = 4) and (Batch.Progress = 0), Conn + ': batch with a chain counts every job');
  Work(3);
  Batch := Bus.FindBatch(Batch.Id);
  Ok((Batch.PendingJobs = 0) and Batch.Finished and (Batch.Progress = 100), Conn + ': batch finished');
  Ok((Account('l') = 4) and (Account('batch:ok:then') = 1) and (Account('batch:ok:finally') = 1) and (Account('batch:ok:progress') = 4) and
    (Account('l:notice') = 1), Conn + ': then, finally and progress once each; notification job');
  Ok(Pos('"total_jobs":4', ObjectToJson(Batch)) > 0, Conn + ': batch becomes JSON');

  Batch := Bus.Batch([TFailure.Create('f', 1), TFailure.Create('f', 2), TMark.Create('l2')]).Name('bad').OnConnection(Conn)
    .ThenDo('wrapUp').CatchDo(BatchError).FinallyDo(BatchAlways).Dispatch;
  Work;
  Batch := Batch.Fresh;
  Ok(Batch.Cancelled and (Batch.FailedJobs = 2) and (Batch.PendingJobs = 2), Conn + ': the first failure cancels the batch');
  Ok((Account('batch:bad:catch:EConvertError') = 1) and (Account('batch:bad:then') = 0) and (Account('batch:bad:finally') = 1),
    Conn + ': catch and finally once; then not called');
  SameInt(Length(Batch.FailedJobIds), 2, Conn + ': failed ids');
  Cli.Call('queue:retry-batch ' + Batch.Id + ' --quiet');
  SameInt(Failures, 0, Conn + ': queue:retry-batch');
  Queue.Connection(Conn).Clear;

  Batch := Bus.Batch([TFailure.Create('f'), TMark.Create('l3')]).Name('tolerate').OnConnection(Conn).AllowFailures.FinallyDo('always').Dispatch;
  Work;
  Ok(not Batch.Fresh.Cancelled and Batch.Fresh.Finished and (Account('batch:tolerate:finally') = 1), Conn + ': AllowFailures');

  Batch := Bus.Batch([TBatchGrows.Create('grows')]).Name('grows').OnConnection(Conn).ThenDo('wrapUp').Dispatch;
  Work(2);
  Ok((Batch.Fresh.TotalJobs = 3) and (Account('grows') = 3) and (Account('batch:grows:then') = 1), Conn + ': Batch.Add from inside the job');

  Batch := Bus.Batch([TBatchCancel.Create('canceled', 1), TBatchCancel.Create('canceled', 2), TBatchCancel.Create('canceled', 3)]).OnConnection(Conn).Dispatch;
  Work;
  Ok(Batch.Fresh.Cancelled and (Account('canceled') = 1), Conn + ': cancel and TSkipIfBatchCancelled');

  Bus.Chain([TMark.Create('m', 1), Bus.Batch([TMark.Create('m', 2), TMark.Create('m', 3)]).Name('middle').ThenDo('wrapUp'), TMark.Create('m', 4)])
    .OnConnection(Conn).Dispatch;
  Work(2);
  Ok((Account('m') = 4) and (Account('batch:middle:then') = 1), Conn + ': batch inside a chain');
  SameInt(Db.Scalar('SELECT n FROM marks WHERE label = ? ORDER BY id DESC LIMIT 1', DbParams(['m'])).AsInt, 4, Conn + ': the rest waits for the batch');

  Batch := Bus.Batch([]).Name('empty').OnConnection(Conn).Dispatch;
  Ok(Batch.Finished, Conn + ': empty batch is finished from the start');
  Ok(Queue.Batches.Prune(1, 1, 1) = 0, Conn + ': prune-batches respects the age');
  Carbon.Travel(3601);
  Ok(Queue.Batches.Prune(1, 1, 1) > 0, Conn + ': prune-batches deletes');
  Carbon.SetTestNow;
end;

procedure TestMiddleware;

  procedure Go(const Kind: string; Count: Integer = 1);
  var
    Middle: TMiddle;
  begin
    Middle := TMiddle.Create('middle:' + Kind, Count);
    Middle.Kind := Kind;
    Middle.OnConnection(Conn).Dispatch;
  end;

begin
  CleanUp;
  Go('own', 21);
  Go('skip');
  Go('release');
  Work(1, 'default', 3);
  Ok((Account('before') = 1) and (Account('middle:own') = 1) and (Account('after') = 1) and
    (Db.Scalar('SELECT n FROM marks WHERE label = ?', DbParams(['before'])).AsInt = 42), Conn + ': custom middleware with a dependency');
  Ok((Account('middle:skip') = 0) and (Account('middle:release') = 1) and (Failures = 0), Conn + ': TSkip and TRelease');
  Go('limit');
  Go('limit');
  Go('limit');
  Work(1, 'default', 3);
  Ok((Account('middle:limit') = 2) and (Failures = 1), Conn + ': TRateLimited holds back the third');
  Go('brake');
  Work(1, 'default', 9);
  Ok((Account('middle:brake') = 1) and (Queue.Connection(Conn).DelayedSize = 1), Conn + ': TThrottlesExceptions delays');
  CleanUp;
  Go('giveUp');
  Work(1, 'default', 9);
  Ok((Account('middle:giveUp') = 1) and (Failures = 1), Conn + ': TFailOnException');
end;

{ ---------- after commit ---------- }

procedure Undo(Index: Integer);
var
  Tx: TTransaction;
begin
  Tx := Db.BeginTransaction;
  TUnique.Create('rb', 77).OnConnection(Conn).AfterCommit.Dispatch;
  Tx.Rollback;
end;

procedure TestCommit;
var
  Tx: TTransaction;
begin
  CleanUp;
  BeginScope;
  Tx := Db.BeginTransaction;
  { the dispatch scope ends before the commit }
  BeginScope;
  TMark.Create('commit').OnConnection(Conn).AfterCommit.Dispatch;
  EndScope;
  SameInt(Size, 0, Conn + ': AfterCommit waits');
  Tx.Commit;
  SameInt(Size, 1, Conn + ': and goes out on commit');
  EndScope;

  InThreads(1, Undo);
  SameInt(Size, 1, Conn + ': rollback discards');
  Ok(TUnique.Create('rb', 77).OnConnection(Conn).Dispatch <> '', Conn + ': and releases the unique lock');
  if Conn = 'database' then
  begin
    CleanUp;
    BeginScope;
    Tx := Db.BeginTransaction;
    TMark.Create('together').OnConnection(Conn).Dispatch;
    Tx.Rollback;
    EndScope;
    SameInt(Size, 0, 'database: a regular Dispatch joins the app transaction');
  end;
end;

procedure PPushed;
begin
  Queue.AssertPushed(TFailure);
end;

procedure PValues;
begin
  Queue.AssertPushed(TMark, ['Key', 'fake', 'Number', 4]);
end;

procedure TestFake;
var
  Mark: TMark;
  Batch: TBatch;
begin
  CleanUp;
  Queue.Fake;
  TMark.Create('fake', 3).OnConnection(Conn).OnQueue('q').Dispatch;
  Bus.Chain([TMark.Create('a'), TFailure.Create('b')]).Dispatch;
  Bus.Batch([TMark.Create('a'), TMark.Create('b')]).Name('L').Dispatch;
  SameInt(Size, 0, 'fake: nothing goes to the queue');
  Queue.AssertPushed(TMark, 4);
  Queue.AssertPushed(TMark, ['Key', 'fake', 'Number', 3]);
  Queue.AssertPushedOn('q', TMark);
  Queue.AssertNotPushed(TUnique);
  Queue.AssertCount(4);
  Bus.AssertChained([TMark, TFailure]);
  Bus.AssertDispatchedWithoutChain(TMark);
  Bus.AssertBatched('L', 2);
  Bus.AssertBatchCount(1);
  Mark := TMark(Queue.Pushed(TMark)[0]);
  Same(Mark.Key, 'fake', 'fake: Queue.Pushed rebuilds the job');
  Raises(PPushed, EAssertionFailed, 'fake: AssertPushed fails when it should');
  Raises(PValues, EAssertionFailed, 'fake: different values');
  Queue.Fake([TFailure]);
  TMark.Create('real').OnConnection('sync').Dispatch;
  TFailure.Create('x').OnConnection('sync').Dispatch;
  Queue.AssertPushed(TFailure, 1);
  SameInt(Account('real'), 1, 'fake: only the listed classes');
  Queue.Restore;

  Mark := TBack.Create('i', 30);
  Mark.WithFakeQueueInteractions;
  Mark.Handle;
  Mark.AssertReleased(30);
  Mark.AssertNotFailed;
  Mark.AssertNotDeleted;
  Mark := TBatchCancel.Create('i', 1);
  Batch := Mark.WithFakeBatch;
  Mark.Handle;
  Ok(Batch.Cancelled, 'WithFakeQueueInteractions and WithFakeBatch');
end;

{ ---------- volume ---------- }

procedure Repeated(Total: Int64; const Name: string);
begin
  Ok((Account('v') = Total) and (Db.Scalar('SELECT COUNT(DISTINCT n) FROM marks WHERE label = ?', DbParams(['v'])).AsInt = Total) and
    (Size = 0) and (Failures = 0), Name + ' | ran ' + IntToStr(Account('v')) + ' of ' + IntToStr(Total) + ', left ' + IntToStr(Size) +
    ', failed ' + IntToStr(Failures));
end;

procedure Fill(Total: Integer);
var
  Jobs: array of TJob;
  I: Integer;
begin
  BeginScope;
  SetLength(Jobs, Total);
  for I := 0 to High(Jobs) do Jobs[I] := TMark.Create('v', I).OnConnection(Conn);
  Bus.Bulk(Jobs);
  EndScope;
end;

procedure Dispatch50(Index: Integer);
var
  I: Integer;
begin
  for I := 0 to 49 do TMark.Create('v', Index * 50 + I).OnConnection(Conn).Dispatch;
end;

function Worker(const Extra: array of string; const Retry: string = '90'): TProcess;
var
  I: Integer;
begin
  Result := TProcess.Create(nil);
  Result.Executable := SelfPath;
  Result.Parameters.Add('queue:work');
  Result.Parameters.Add(Conn);
  for I := 0 to High(Extra) do Result.Parameters.Add(Extra[I]);
  for I := 1 to GetEnvironmentVariableCount do
    if Copy(GetEnvironmentString(I), 1, 7) <> 'HEAPTRC' then Result.Environment.Add(GetEnvironmentString(I));
  Result.Environment.Add('HEAPTRC=disabled');
  Result.Environment.Add('TEST_RETRY=' + Retry);
  if GetEnvironmentVariable('VERBOSE') = '' then Result.Options := [poUsePipes, poStderrToOutPut, poNoConsole];
  Result.Execute;
end;

function Output(Process: TProcess): string;
var
  Buffer: array[0..4095] of Char;
  Count: Integer;
begin
  Result := '';
  if Process.Output = nil then Exit;
  repeat
    Count := Process.Output.Read(Buffer, SizeOf(Buffer));
    if Count > 0 then Result := Result + Copy(string(Buffer), 1, Count);
  until Count <= 0;
end;

function WrapUp(Process: TProcess; Ms: Integer; const Name: string): Integer;
var
  Limit: QWord;
begin
  Limit := GetTickCount64 + QWord(Ms);
  while Process.Running and (GetTickCount64 < Limit) do Sleep(20);
  if Process.Running then
  begin
    Ok(False, Name + ' did not finish in time');
    Process.Terminate(9);
  end;
  Result := Process.ExitCode;
end;

function Wait(const Key: string; Count: Integer; Ms: Integer): Boolean;
var
  Limit: QWord;
begin
  Limit := GetTickCount64 + QWord(Ms);
  repeat
    if Account(Key) >= Count then Exit(True);
    Sleep(30);
  until GetTickCount64 > Limit;
  Result := False;
end;

procedure TestVolume;
var
  Process: array[0..2] of TProcess;
  I: Integer;
begin
  CleanUp;
  Fill(3000);
  Work(8);
  Repeated(3000, Conn + ': 3000 jobs, 8 threads, each one once');

  CleanUp;
  Ok(InThreads(8, Dispatch50), Conn + ': dispatch from 8 threads');
  for I := 0 to High(Process) do Process[I] := Worker(['--workers=3', '--stop-when-empty', '--quiet', '--sleep=0.1']);
  Fill(0);
  for I := 0 to High(Process) do
  begin
    SameInt(WrapUp(Process[I], 60000, 'worker'), 0, Conn + ': process ' + IntToStr(I) + ' exits with 0');
    Process[I].Free;
  end;
  Repeated(400, Conn + ': 3 processes x 3 threads');

  if Conn = 'database' then
  begin
    CleanUp;
    Fill(600);
    TDatabaseQueue(Queue.Connection(Conn)).WithoutSkipLocked := True;
    Work(6);
    TDatabaseQueue(Queue.Connection(Conn)).WithoutSkipLocked := False;
    Repeated(600, 'database: reserve without SKIP LOCKED');
  end;
end;

var
  Killed: Integer = 0;

{ the server kills the connections of this user while the workers run }
procedure TakeDown(Index: Integer);
var
  Json: TJson;
  I, K: Integer;
begin
  if Index = 0 then
  begin
    Work(6, 'default', 5);
    Exit;
  end;
  for K := 1 to 6 do
  begin
    Sleep(60);
    Json := Db.Select('SELECT id FROM information_schema.processlist WHERE db = database() AND id <> connection_id()');
    for I := 0 to Json.Count - 1 do
      try
        Db.Execute('KILL ' + Json[I].Get('id').AsString);
        Inc(Killed);
      except
        on EDb do ;
      end;
  end;
end;

procedure TestConnection;
begin
  if Conn <> 'database' then Exit;
  CleanUp;
  Fill(1500);
  Queue.Connection(Conn).RetryAfter := 2;
  InThreads(2, TakeDown);
  Sleep(2100);
  Work(6, 'default', 5);
  Queue.Connection(Conn).RetryAfter := 90;
  Ok((Db.Scalar('SELECT COUNT(DISTINCT n) FROM marks WHERE label = ?', DbParams(['v'])).AsInt = 1500) and (Size = 0) and (Failures = 0) and (Killed > 0),
    'database: ' + IntToStr(Killed) + ' connections killed midway, no job lost; repeated: ' + IntToStr(Account('v') - 1500) + ', left ' + IntToStr(Size) +
    ', failed ' + IntToStr(Failures));
end;

{ ---------- processes ---------- }

procedure TestCrash;
var
  Process: TProcess;
  I: Integer;
begin
  CleanUp;
  for I := 1 to 40 do TMark.Create('v', I, 100).OnConnection(Conn).Dispatch;
  Process := Worker(['--workers=4', '--tries=3', '--no-supervisor', '--quiet'], '2');
  Wait('v', 8, 10000);
  fpKill(Process.ProcessID, SIGKILL);
  Process.WaitOnExit;
  Process.Free;
  Ok((Account('v') < 40) and (Size > 0), Conn + ': kill -9 midway, with ' + IntToStr(Account('v')) + ' done');
  Sleep(2100);
  Process := Worker(['--workers=4', '--tries=3', '--stop-when-empty', '--quiet', '--sleep=0.2'], '2');
  WrapUp(Process, 30000, 'resumed');
  Process.Free;
  { the ones that were running may still have reservations to expire }
  Sleep(1100);
  Process := Worker(['--tries=3', '--stop-when-empty', '--quiet'], '2');
  WrapUp(Process, 30000, 'leftover');
  Process.Free;
  Ok((Db.Scalar('SELECT COUNT(DISTINCT n) FROM marks WHERE label = ?', DbParams(['v'])).AsInt = 40) and (Size = 0) and (Failures = 0),
    Conn + ': no job lost; repeated: ' + IntToStr(Account('v') - 40));
end;

procedure TestStop;
var
  Process: TProcess;
  I: Integer;
  DoneJobs: Int64;
begin
  CleanUp;
  for I := 1 to 20 do TMark.Create('v', I, 300).OnConnection(Conn).Dispatch;
  Process := Worker(['--workers=2', '--quiet']);
  Wait('v', 2, 10000);
  fpKill(Process.ProcessID, SIGTERM);
  SameInt(WrapUp(Process, 10000, 'SIGTERM'), 0, Conn + ': SIGTERM exits with 0');
  Process.Free;
  DoneJobs := Account('v');
  Ok((DoneJobs >= 2) and (DoneJobs < 20) and (Size = 20 - DoneJobs) and (Queue.Connection(Conn).ReservedSize = 0),
    Conn + ': the running job finishes and none stays reserved (' + IntToStr(DoneJobs) + ' done)');

  CleanUp;
  TPolite.Create('ed').OnConnection(Conn).Dispatch;
  Process := Worker(['--quiet']);
  Wait('ed:start', 1, 10000);
  fpKill(Process.ProcessID, SIGINT);
  WrapUp(Process, 5000, 'Interrupted');
  Process.Free;
  SameInt(Account('ed:interrupted'), 1, Conn + ': Interrupted notifies the job');
end;

procedure TestTime;
var
  Process: TProcess;
  Started: QWord;
  Content: string;
begin
  CleanUp;
  TStuck.Create('stuck').OnConnection(Conn).Dispatch;
  TMark.Create('neighbor', 1, 2000).OnConnection(Conn).Dispatch;
  Process := Worker(['--workers=2', '--sleep=0.1']);
  Started := GetTickCount64;
  Ok(Wait('stuck:wrapUp', 1, 12000), Conn + ': stuck job is redone by another process');
  Started := GetTickCount64 - Started;
  Ok(Started < 9000, Conn + ': without waiting out the 15 s of the stuck thread (' + IntToStr(Started) + ' ms)');
  SameInt(Account('neighbor'), 1, Conn + ': the job on the other thread finished undisturbed');
  TStuckFailure.Create('pf').OnConnection(Conn).Dispatch;
  Ok(Wait('pf:failed:ETimeoutExceeded', 1, 10000), Conn + ': FailOnTimeout records the failure');
  TMark.Create('alive').OnConnection(Conn).Dispatch;
  Ok(Wait('alive', 1, 5000), Conn + ': the queue keeps moving');
  fpKill(Process.ProcessID, SIGTERM);
  WrapUp(Process, 10000, 'supervisor');
  Content := Output(Process);
  Process.Free;
  Ok((Account('stuck') = 2) and (Account('stuck:wrapUp') = 1) and (Failures = 1) and (Account('pf:wrapUp') = 0) and (Account('pf') = 1),
    Conn + ': one extra attempt and no more');
  if Content <> '' then Ok(Pos('TIMEOUT', Content) > 0, Conn + ': shows up in the output');
  { the supervisor replaces a child that died }
  Process := Worker(['--workers=1', '--quiet', '--sleep=0.1']);
  Sleep(700);
  RunCommand('/usr/bin/pkill', ['-9', '-P', IntToStr(Process.ProcessID)], Content);
  TMark.Create('restored').OnConnection(Conn).Dispatch;
  Ok(Wait('restored', 1, 8000), Conn + ': supervisor replaces the dead process');
  fpKill(Process.ProcessID, SIGTERM);
  WrapUp(Process, 10000, 'supervisor');
  Process.Free;
end;

procedure TestCommands;
var
  Process: TProcess;
  Content: string;
  Started: QWord;
begin
  CleanUp;
  Process := Worker(['--quiet', '--sleep=0.1']);
  TMark.Create('cmd', 1).OnConnection(Conn).Dispatch;
  Wait('cmd', 1, 8000);
  Cli.Call('queue:pause ' + Conn + ':default --quiet');
  Sleep(1300);
  TMark.Create('cmd', 2).OnConnection(Conn).Dispatch;
  Sleep(700);
  SameInt(Account('cmd'), 1, Conn + ': queue:pause');
  Cli.Call('queue:continue ' + Conn + ':default --quiet');
  Ok(Wait('cmd', 2, 4000), Conn + ': queue:continue');
  Cli.Call('queue:restart --quiet');
  SameInt(WrapUp(Process, 5000, 'queue:restart'), 0, Conn + ': queue:restart exits with 0');
  Process.Free;

  Process := Worker(['--quiet', '--max-jobs=3', '--workers=3']);
  for Started := 1 to 6 do TMark.Create('max', Started).OnConnection(Conn).Dispatch;
  WrapUp(Process, 10000, '--max-jobs');
  Process.Free;
  SameInt(Account('max'), 3, Conn + ': --max-jobs applies to the whole process');
  Process := Worker(['--quiet', '--once']);
  WrapUp(Process, 5000, '--once');
  Process.Free;
  SameInt(Account('max'), 4, Conn + ': --once');
  Started := GetTickCount64;
  Process := Worker(['--quiet', '--max-time=1']);
  WrapUp(Process, 6000, '--max-time');
  Process.Free;
  Ok(GetTickCount64 - Started >= 1000, Conn + ': --max-time');

  TMark.Create('x').OnConnection(Conn).Delay(100).Dispatch;
  Cli.Call('queue:monitor', [Conn + ':default', '--max=1'], Content);
  Ok(Pos('ALERT', Content) > 0, Conn + ': queue:monitor');
  Cli.Call('queue:clear', [Conn, '--force'], Content);
  Ok((Pos('1 job', Content) > 0) and (Size = 0), Conn + ': queue:clear');
  TFailure.Create('f').OnConnection(Conn).Dispatch;
  Work;
  Cli.Call('queue:failed', [], Content);
  Ok((Pos('TFailure', Content) > 0) and (Pos('broke', Content) > 0), Conn + ': queue:failed');
  Cli.Call('queue:prune-failed --hours=1 --quiet');
  SameInt(Failures, 1, Conn + ': queue:prune-failed keeps the recent ones');
  SameInt(Cli.Call('queue:forget ' + Db.Scalar('SELECT uuid FROM failed_jobs', nil).AsText + ' --quiet'), 0, Conn + ': queue:forget');
  TFailure.Create('f').OnConnection(Conn).Dispatch;
  Work;
  Cli.Call('queue:flush --quiet');
  SameInt(Failures, 0, Conn + ': queue:flush');
end;

procedure Measure;
var
  Started: QWord;
  Count, I, Width: Integer;
  Jobs: array of TJob;
begin
  Count := StrToInt(ParamStr(2));
  Conn := 'database';
  TDatabaseQueue(Queue.Connection(Conn)).WithoutSkipLocked := GetEnvironmentVariable('NO_SKIP') <> '';
  repeat
    for Width := 0 to 2 do
    begin
      CleanUp;
      Started := GetTickCount64;
      BeginScope;
      if Width = 0 then
        for I := 1 to Count do TNothing.Create.OnConnection(Conn).Dispatch
      else
      begin
        SetLength(Jobs, Count);
        for I := 0 to Count - 1 do Jobs[I] := TNothing.Create.OnConnection(Conn);
        Bus.Bulk(Jobs);
      end;
      EndScope;
      Started := GetTickCount64 - Started;
      Write(Conn, ': ', Count, ' jobs, dispatch ');
      if Width = 0 then Write('one by one') else Write('in bulk');
      WriteLn(' ', Round(Count / Started * 1000), '/s');
      Started := GetTickCount64;
      Work(1 shl (Width * 2));
      Started := GetTickCount64 - Started;
      WriteLn(Conn, ': ', 1 shl (Width * 2), ' thread(s), ', Round(Count / Started * 1000), ' jobs/s');
    end;
    if Conn = 'redis' then Break;
    Conn := 'redis';
  until False;
end;

procedure Silence(const Level, Msg: string);
begin
end;

{ ONLY=TestVolume,TestCrash runs just these }
function Want(const Name: string): Boolean;
var
  Content: string;
begin
  Content := GetEnvironmentVariable('ONLY');
  Result := (Content = '') or (Pos(',' + Name + ',', ',' + Content + ',') > 0);
end;

procedure TestEverything;
var
  Process: TProcess;
begin
  Process := nil;
  if not WaitPort(6390, 100) then
  begin
    Process := Spawn('/usr/bin/redis-server', ['--port', '6390', '--save', '""', '--appendonly', 'no', '--daemonize', 'no', '--loglevel', 'warning']);
    WaitPort(6390);
  end;
  App.Boot;
  if GetEnvironmentVariable('VERBOSE') = '' then LogHook := Silence;
  BeginScope;
  try
    if Copy(Db.Config.Database, 1, 8) <> 'fw_queue' then raise Exception.Create('Use DB_DATABASE=fw_queue');
    Tables;
    if ParamStr(1) = 'measure' then Measure
    else
    begin
      CleanUp;
      if Want('TestSerialization') then TestSerialization;
      if Want('TestSync') then TestSync;
      if Want('TestAfterResponse') then TestAfterResponse;
      Conn := 'database';
      repeat
        if Want('TestCycle') then TestCycle;
        if Want('TestDelay') then TestDelay;
        if Want('TestReservation') then TestReservation;
        if Want('TestPriority') then TestPriority;
        if Want('TestUnique') then TestUnique;
        if Want('TestData') then TestData;
        if Want('TestOrm') then TestOrm;
        if Want('TestChain') then TestChain;
        if Want('TestBatch') then TestBatch;
        if Want('TestMiddleware') then TestMiddleware;
        if Want('TestCommit') then TestCommit;
        if Want('TestFake') then TestFake;
        if Want('TestVolume') then TestVolume;
        if Want('TestConnection') then TestConnection;
        if Want('TestCrash') then TestCrash;
        if Want('TestStop') then TestStop;
        if Want('TestTime') then TestTime;
        if Want('TestCommands') then TestCommands;
        if Conn = 'redis' then Break;
        Conn := 'redis';
      until False;
    end;
  finally
    UnwindScope(nil);
    Stop(Process);
  end;
  App.Shutdown;
  if ParamStr(1) <> 'measure' then Finish;
end;

begin
  RegisterJob([TAll, TMark, TFlaky, TFailure, TManualFailure, TTwoExceptions, TDeadline, TBack, TDeleteAndTransaction, TUnique, TUniqueFailure,
    TUniqueUntil, TSecret, TWithModel, TWithModelSilent, TChainGrows, TBatchGrows, TBatchCancel, TBatchNotice, TStuck, TStuckFailure,
    TPolite, TMiddle, TNothing, TWithProduct]);
  RegisterTypes([TCustomer, TProduct]);
  App.Booted(Prepare);
  if (ParamCount > 0) and (ParamStr(1) <> 'measure') then App.Run else TestEverything;
end.
