{ Ready-made job middleware:
    function TSendInvoice.Middleware: TJobMiddlewares;
    begin
      Result := [TWithoutOverlapping.Create(IntToStr(InvoiceId)).ReleaseAfter(60), TRateLimited.Create('tax-api')];
    end; }
unit Clermont.Queue.Middleware;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Queue;

type
  TExceptionClasses = array of ExceptClass;
  TExceptionTest = function(E: Exception): Boolean;

  { Limit defined with RateLimiter.Define; the function receives the job. With no slot free, the job goes back to the queue (and uses
    up an attempt: adjust Tries or RetryFor) }
  TRateLimited = class(TJobMiddleware)
  private
    FName: string;
    FAfter: Int64;
    FDrop: Boolean;
  public
    constructor Create(const Limiter: string); reintroduce;
    { fixed seconds, instead of waiting for a slot to open }
    function ReleaseAfter(Seconds: Int64): TRateLimited;
    { discards instead of releasing }
    function DontRelease: TRateLimited;
    procedure Handle(Job: TJob; Next: TJobNext); override;
  end;

  { One at a time with the same key (and the same class, unless Shared) }
  TWithoutOverlapping = class(TJobMiddleware)
  private
    FKey: string;
    FAfter, FExpire: Int64;
    FDrop, FShared: Boolean;
  public
    constructor Create(const Key: string = ''); reintroduce;
    function ReleaseAfter(Seconds: Int64): TWithoutOverlapping;
    function DontRelease: TWithoutOverlapping;
    { Lock expiry, in case the process dies. If not set: the job's Timeout, or the worker's
      --timeout, + 60 s. With no time limit: 24 h in the worker, 10 min outside it }
    function ExpireAfter(Seconds: Int64): TWithoutOverlapping;
    function Shared: TWithoutOverlapping;
    procedure Handle(Job: TJob; Next: TJobNext); override;
  end;

  { After MaxAttempts exceptions in a row, stops trying for DecaySeconds. Combine with RetryFor }
  TThrottlesExceptions = class(TJobMiddleware)
  private
    FMax, FDecay, FBackoff: Int64;
    FKey: string;
    FByJob, FReport: Boolean;
    FWhen: TExceptionTest;
    FDelete, FFail: TExceptionClasses;
  public
    constructor Create(MaxAttempts: Int64 = 10; DecaySeconds: Int64 = 600); reintroduce;
    { minutes until the next attempt while the limit has not been reached }
    function Backoff(Minutes: Int64): TThrottlesExceptions;
    { key shared between classes }
    function By(const Key: string): TThrottlesExceptions;
    function ByJob: TThrottlesExceptions;
    { only counts exceptions for which Test returns True; the others follow the normal path }
    function When(Test: TExceptionTest): TThrottlesExceptions;
    function DeleteWhen(Value: ExceptClass): TThrottlesExceptions;
    function FailWhen(Value: ExceptClass): TThrottlesExceptions;
    { logs the exceptions contained here }
    function Report: TThrottlesExceptions;
    procedure Handle(Job: TJob; Next: TJobNext); override;
  end;

  { TSkip.When(Condition): finishes without running }
  TSkip = class(TJobMiddleware)
  private
    FSkip: Boolean;
  public
    class function When(Condition: Boolean): TSkip; static;
    class function Unless(Condition: Boolean): TSkip; static;
    procedure Handle(Job: TJob; Next: TJobNext); override;
  end;

  { TRelease.When(Condition, 60): goes back to the queue without running }
  TRelease = class(TJobMiddleware)
  private
    FRelease: Boolean;
    FAfter: Int64;
  public
    class function When(Condition: Boolean; Seconds: Int64 = 0): TRelease; static;
    class function Unless(Condition: Boolean; Seconds: Int64 = 0): TRelease; static;
    procedure Handle(Job: TJob; Next: TJobNext); override;
  end;

  { on these exceptions the job fails for good, with no retry }
  TFailOnException = class(TJobMiddleware)
  private
    FList: TExceptionClasses;
  public
    constructor Create(const List: array of ExceptClass); reintroduce;
    procedure Handle(Job: TJob; Next: TJobNext); override;
  end;

  TSkipIfBatchCancelled = class(TJobMiddleware)
  public
    procedure Handle(Job: TJob; Next: TJobNext); override;
  end;

implementation

uses
  Clermont.Cache, Clermont.RateLimiter, Clermont.Exceptions;

function Listed(E: Exception; const Classes: TExceptionClasses): Boolean;
var
  Value: ExceptClass;
begin
  for Value in Classes do
    if E is Value then Exit(True);
  Result := False;
end;

{ TRateLimited }

constructor TRateLimited.Create(const Limiter: string);
begin
  FName := Limiter;
  FAfter := -1;
end;

function TRateLimited.ReleaseAfter(Seconds: Int64): TRateLimited;
begin
  FAfter := Seconds;
  Result := Self;
end;

function TRateLimited.DontRelease: TRateLimited;
begin
  FDrop := True;
  Result := Self;
end;

procedure TRateLimited.Handle(Job: TJob; Next: TJobNext);
var
  Throttle: TThrottleResult;
begin
  Throttle := RateLimiter.Throttle('job:' + FName, RateLimiter.Resolve(FName, Job));
  if Throttle.Allowed then Next(Job)
  else if FDrop then Job.Delete
  else if FAfter >= 0 then Job.Release(FAfter)
  else Job.Release(Throttle.RetryAfter);
end;

{ TWithoutOverlapping }

constructor TWithoutOverlapping.Create(const Key: string);
begin
  FKey := Key;
end;

function TWithoutOverlapping.ReleaseAfter(Seconds: Int64): TWithoutOverlapping;
begin
  FAfter := Seconds;
  Result := Self;
end;

function TWithoutOverlapping.DontRelease: TWithoutOverlapping;
begin
  FDrop := True;
  Result := Self;
end;

function TWithoutOverlapping.ExpireAfter(Seconds: Int64): TWithoutOverlapping;
begin
  FExpire := Seconds;
  Result := Self;
end;

function TWithoutOverlapping.Shared: TWithoutOverlapping;
begin
  FShared := True;
  Result := Self;
end;

procedure TWithoutOverlapping.Handle(Job: TJob; Next: TJobNext);
var
  CacheLock: TCacheLock;
  Name: string;
  Seconds: Int64;
begin
  Name := 'clermont-queue-overlap:';
  if not FShared then Name := Name + Job.DisplayName + ':';
  Seconds := FExpire;
  if Seconds <= 0 then
  begin
    Seconds := Job.Timeout;
    if (Job.QueuedJob <> nil) and (Job.QueuedJob.TimeLimit >= 0) then Seconds := Job.QueuedJob.TimeLimit;
    if Seconds > 0 then Inc(Seconds, 60)
    else if (Job.QueuedJob = nil) or (Job.QueuedJob.TimeLimit < 0) then Seconds := 600
    else Seconds := 86400;
  end;
  CacheLock := Cache.Lock(Name + FKey, Seconds);
  if CacheLock.Get then
    try
      Next(Job);
    finally
      CacheLock.Release;
    end
  else if FDrop then Job.Delete
  else Job.Release(FAfter);
end;

{ TThrottlesExceptions }

constructor TThrottlesExceptions.Create(MaxAttempts, DecaySeconds: Int64);
begin
  FMax := MaxAttempts;
  FDecay := DecaySeconds;
end;

function TThrottlesExceptions.Backoff(Minutes: Int64): TThrottlesExceptions;
begin
  FBackoff := Minutes;
  Result := Self;
end;

function TThrottlesExceptions.By(const Key: string): TThrottlesExceptions;
begin
  FKey := Key;
  Result := Self;
end;

function TThrottlesExceptions.ByJob: TThrottlesExceptions;
begin
  FByJob := True;
  Result := Self;
end;

function TThrottlesExceptions.When(Test: TExceptionTest): TThrottlesExceptions;
begin
  FWhen := Test;
  Result := Self;
end;

function TThrottlesExceptions.DeleteWhen(Value: ExceptClass): TThrottlesExceptions;
begin
  SetLength(FDelete, Length(FDelete) + 1);
  FDelete[High(FDelete)] := Value;
  Result := Self;
end;

function TThrottlesExceptions.FailWhen(Value: ExceptClass): TThrottlesExceptions;
begin
  SetLength(FFail, Length(FFail) + 1);
  FFail[High(FFail)] := Value;
  Result := Self;
end;

function TThrottlesExceptions.Report: TThrottlesExceptions;
begin
  FReport := True;
  Result := Self;
end;

procedure TThrottlesExceptions.Handle(Job: TJob; Next: TJobNext);
var
  Key: string;
begin
  Key := 'clermont_throttles_exceptions:';
  if FKey <> '' then Key := Key + FKey
  else if FByJob and (Job.QueuedJob <> nil) then Key := Key + Job.QueuedJob.Uuid
  else Key := Key + Job.DisplayName;
  if RateLimiter.TooManyAttempts(Key, FMax) then
  begin
    Job.Release(RateLimiter.AvailableIn(Key) + 1);
    Exit;
  end;
  try
    Next(Job);
    RateLimiter.Clear(Key);
  except
    on E: Exception do
    begin
      if Assigned(FWhen) and not FWhen(E) then raise;
      if FReport then Clermont.Exceptions.Report(E);
      if Listed(E, FDelete) then Job.Delete
      else if Listed(E, FFail) then Job.Fail(E)
      else
      begin
        RateLimiter.Hit(Key, FDecay);
        Job.Release(FBackoff * 60);
      end;
    end;
  end;
end;

{ TSkip and TRelease }

class function TSkip.When(Condition: Boolean): TSkip;
begin
  Result := TSkip.Create;
  Result.FSkip := Condition;
end;

class function TSkip.Unless(Condition: Boolean): TSkip;
begin
  Result := When(not Condition);
end;

procedure TSkip.Handle(Job: TJob; Next: TJobNext);
begin
  if FSkip then Job.Delete else Next(Job);
end;

class function TRelease.When(Condition: Boolean; Seconds: Int64): TRelease;
begin
  Result := TRelease.Create;
  Result.FRelease := Condition;
  Result.FAfter := Seconds;
end;

class function TRelease.Unless(Condition: Boolean; Seconds: Int64): TRelease;
begin
  Result := When(not Condition, Seconds);
end;

procedure TRelease.Handle(Job: TJob; Next: TJobNext);
begin
  if FRelease then Job.Release(FAfter) else Next(Job);
end;

{ TFailOnException }

constructor TFailOnException.Create(const List: array of ExceptClass);
var
  I: Integer;
begin
  SetLength(FList, Length(List));
  for I := 0 to High(List) do FList[I] := List[I];
end;

procedure TFailOnException.Handle(Job: TJob; Next: TJobNext);
begin
  try
    Next(Job);
  except
    on E: Exception do
    begin
      { the exception propagates: it shows up in the log and reaches Failed }
      if Listed(E, FList) then Job.Fail(E);
      raise;
    end;
  end;
end;

procedure TSkipIfBatchCancelled.Handle(Job: TJob; Next: TJobNext);
var
  Batch: TBatch;
begin
  Batch := Job.Batch;
  if (Batch <> nil) and Batch.Cancelled then Exit;
  Next(Job);
end;

end.
