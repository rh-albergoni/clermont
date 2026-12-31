{ The process that consumes the queue: several threads, a monitor and a supervisor.

  Timeouts: a thread cannot be killed safely. So, when a job exceeds its limit:
    1. the monitor takes over the job; whatever the stuck thread still does no longer counts;
    2. the process stops taking jobs and asks the supervisor for a replacement, which starts working right away;
    3. the jobs in the other threads finish, each within its own limit;
    4. the stuck job goes back to the queue (or becomes failed) and the process exits, taking the thread with it.
  If the process dies before that, the job reappears on its own after retry_after. }
unit Clermont.Queue.Worker;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Clermont.Contracts, Clermont.Queue;

type
  TWorkerOptions = record
    Connection: string;
    { in priority order }
    Queues: TStringArray;
    Workers: Integer;
    Run: TRunOptions;
    { ms with an empty queue and ms between two jobs }
    Sleep, Rest: Integer;
    MaxJobs, MaxTime, MemoryMb: Integer; { 0 = no limit }
    Once, StopWhenEmpty, Force, Quiet: Boolean;
  end;

const
  ExitTimeout = 1;
  ExitMemory = 12;

function DefaultWorkerOptions: TWorkerOptions;
{ Works until it receives SIGTERM/SIGINT/SIGQUIT, queue:restart or hits one of the limits; returns the exit code.
  If a job timed out and its thread did not return, it EXITS the process with ExitTimeout }
function RunWorker(const Options: TWorkerOptions): Integer;
{ Runs Args in this same program and replaces it when it dies or times out. Returns when it exits with 0 }
function Supervise(const Args: TStringArray): Integer;
{ was this process started by Supervise? }
function IsSupervised: Boolean;
{ same as SIGTERM }
procedure StopWorker;

{ ---- signals between processes, through the cache ---- }
{ raises EQueue if the default cache is not shared between processes }
procedure NeedSharedCache;
procedure RestartWorkers;
{ QueueName '' and ConnectionName '' = everything }
procedure PauseQueue(const ConnectionName, QueueName: string);
procedure ResumeQueue(const ConnectionName, QueueName: string);
function QueuePaused(const ConnectionName, QueueName: string): Boolean;
{ path of the executable, even if the file was replaced by a deploy }
function SelfPath: string;

implementation

uses
  BaseUnix, Process, Clermont.Scope, Clermont.Support, Clermont.Cache, Clermont.Config, Clermont.Exceptions, Clermont.Log, Clermont.Http, Clermont.Middleware;

const
  ChildVar = 'CLERMONT_QUEUE_CHILD';
  RestartKey = 'fw:queue:restart';
  PauseKey = 'fw:queue:paused:';
  Tick = 25;
  { time to save the outcome of timed-out jobs before the system itself ends the process }
  SettleSeconds = 20;

type
  { Job running in a thread. Keeps copies: the job object belongs to the thread's scope }
  TSlot = class
  public
    Lock: TRTLCriticalSection;
    Active, Taken, Finished: Boolean;
    State: LongInt;
    Deadline: QWord;
    Queue, Id, Body, Reserved: string;
    Attempts: Integer;
    constructor Create;
    destructor Destroy; override;
  end;

  TWorkThread = class(TThread)
  public
    Slot: TSlot;
    procedure Execute; override;
  private
    function Work: Boolean;
    procedure Pause(Ms: Integer);
  end;

var
  { set by signals; simple variables only }
  GotStop: LongInt = 0;
  GotPause: LongInt = 0;
  GotReplace: LongInt = 0;

  Opt: TWorkerOptions;
  Conn: TQueueConnection;
  { takes no more jobs }
  Closing: Boolean;
  { notifies the running jobs (Interrupted) }
  StopFlag: LongInt;
  Down: Boolean;
  Paused: array of LongInt;
  Busy, Taken_, Done_: LongInt;

function prctl(Option: cint; A2, A3, A4, A5: culong): cint; cdecl; external 'c' name 'prctl';
procedure QuickExit(Code: cint); cdecl; external 'c' name '_exit';

procedure OnStop(Sig: cint); cdecl;
begin
  GotStop := 1;
end;

procedure OnPause(Sig: cint); cdecl;
begin
  if Sig = SIGCONT then GotPause := 0 else GotPause := 1;
end;

procedure OnReplace(Sig: cint); cdecl;
begin
  GotReplace := 1;
end;

procedure StopWorker;
begin
  GotStop := 1;
end;

function DefaultWorkerOptions: TWorkerOptions;
begin
  Result := Default(TWorkerOptions);
  Result.Workers := 1;
  Result.Run.Tries := 1;
  Result.Run.Timeout := 60;
  Result.Sleep := 3000;
  Result.MemoryMb := 128;
end;

function IsSupervised: Boolean;
begin
  Result := GetEnvironmentVariable(ChildVar) <> '';
end;

{ ---------- cache ---------- }

procedure NeedSharedCache;
begin
  if (Cache.Driver is TArrayStore) or (Cache.Driver is TNullStore) then
    raise EQueue.Create('Signals to other processes go through the cache, and CACHE_STORE=' + Cache.Name +
      ' is not visible to other processes. Use file, database or redis');
end;

procedure RestartWorkers;
begin
  NeedSharedCache;
  Cache.Forever(RestartKey, IntToStr(ClockMs) + '-' + Str.Random(6));
end;

function PauseName(const ConnectionName, QueueName: string): string;
begin
  if (ConnectionName = '') and (QueueName = '') then Exit(PauseKey + '*');
  Result := PauseKey + ConnectionName + ':' + QueueName;
end;

procedure PauseQueue(const ConnectionName, QueueName: string);
begin
  NeedSharedCache;
  Cache.Forever(PauseName(ConnectionName, QueueName), True);
end;

procedure ResumeQueue(const ConnectionName, QueueName: string);
begin
  NeedSharedCache;
  Cache.Forget(PauseName(ConnectionName, QueueName));
end;

function QueuePaused(const ConnectionName, QueueName: string): Boolean;
begin
  Result := Cache.Has(PauseName('', '')) or Cache.Has(PauseName(ConnectionName, QueueName));
end;

{ ---------- threads ---------- }

constructor TSlot.Create;
begin
  InitCriticalSection(Lock);
end;

destructor TSlot.Destroy;
begin
  DoneCriticalSection(Lock);
  inherited Destroy;
end;

{ a single write per line: threads do not get mixed up }
procedure Print(const S: string);
var
  L: string;
begin
  if Opt.Quiet then Exit;
  L := '  ' + Carbon.Now.ToDateTimeString + ' ' + S + #10;
  fpWrite(1, PChar(L)^, Length(L));
end;

{ sleeps in slices, so it can stop quickly }
procedure TWorkThread.Pause(Ms: Integer);
var
  Limit: QWord;
begin
  Limit := GetTickCount64 + QWord(Ms);
  while not Closing and (GetTickCount64 < Limit) do Sleep(Tick);
end;

{ False = there was no job }
function TWorkThread.Work: Boolean;
var
  J: TQueuedJob;
  I, Limit: Integer;
  Began: QWord;
  Ok: Boolean;
  Tag: string;
begin
  Result := False;
  J := nil;
  BeginScope;
  try
    for I := 0 to High(Opt.Queues) do
    begin
      if Paused[I] <> 0 then Continue;
      J := Conn.Pop(Opt.Queues[I], I);
      if J <> nil then Break;
    end;
    if J = nil then Exit;
    Result := True;
    { each job is like a request for what the database keeps per thread (read after write, accumulated time) }
    if RequestStarting <> nil then RequestStarting();
    Began := GetTickCount64;
    Limit := EffectiveTimeout(J.Envelope, Opt.Run);
    EnterCriticalSection(Slot.Lock);
    Slot.State := JobRunning;
    Slot.Queue := J.Queue;
    Slot.Id := J.Id;
    Slot.Body := J.RawBody;
    Slot.Reserved := J.Reserved;
    Slot.Attempts := J.Attempts;
    Slot.Deadline := 0;
    if Limit > 0 then Slot.Deadline := Began + QWord(Limit) * 1000;
    Slot.Active := True;
    LeaveCriticalSection(Slot.Lock);
    J.TimeLimit := Limit;
    J.State := @Slot.State;
    J.Stop := @StopFlag;
    Ok := RunQueuedJob(J, Opt.Run);
    EnterCriticalSection(Slot.Lock);
    Slot.Active := False;
    LeaveCriticalSection(Slot.Lock);
    if Slot.Taken then Exit;
    if J.IsReleased then Tag := 'RELEASED' else if Ok then Tag := 'DONE' else Tag := 'FAIL';
    if not Opt.Quiet then
      Print(J.Name + ' ' + J.Uuid + ' ' + IntToStr(GetTickCount64 - Began) + 'ms ' + Tag);
  finally
    UnwindScope(nil);
  end;
end;

procedure TWorkThread.Execute;
var
  Errors: Integer;
  Got: Boolean;
  Queued: Boolean;
begin
  Errors := 0;
  while not Closing do
  begin
    Got := False;
    Queued := False;
    try
      if Down or (GotPause <> 0) or not Clermont.Queue.Queue.MayLoop then
      begin
        if Opt.Once then Break;
        Pause(500);
        Continue;
      end;
      { slot reserved before taking a job: several threads never exceed --max-jobs }
      if (Opt.MaxJobs > 0) and (InterlockedIncrement(Taken_) > Opt.MaxJobs) then
      begin
        InterlockedDecrement(Taken_);
        if Done_ >= Opt.MaxJobs then Break;
        { the slots are held by threads that may still find no job }
        if Opt.StopWhenEmpty and (Busy = 0) then Break;
        Pause(20);
        Continue;
      end;
      InterlockedIncrement(Busy);
      try
        Got := Work;
      finally
        InterlockedDecrement(Busy);
      end;
      if Got then InterlockedIncrement(Done_)
      else if Opt.MaxJobs > 0 then InterlockedDecrement(Taken_);
      Errors := 0;
      if Slot.Taken or Opt.Once then Break;
      if Got then
      begin
        if Opt.Rest > 0 then Pause(Opt.Rest);
        Continue;
      end;
      if Opt.StopWhenEmpty then
      begin
        { another thread may be creating jobs right now }
        if Busy = 0 then Break;
        Pause(20);
        Continue;
      end;
      if not Closing then Queued := Conn.WaitForJob(Opt.Queues);
      if not Queued then Pause(Opt.Sleep);
    except
      { database or redis down: keep trying, more and more slowly }
      on E: Exception do
      begin
        if not Got and (Opt.MaxJobs > 0) and (Taken_ > 0) then InterlockedDecrement(Taken_);
        Report(E);
        if Errors < 10 then Inc(Errors);
        if Opt.Once then Break;
        Pause(Errors * 1000);
      end;
    end;
  end;
  ReleaseThreadScope;
  Slot.Finished := True;
end;

{ ---------- monitor ---------- }

function MemoryMb: Integer;
var
  F: TextFile;
  S: string;
  A: TStringArray;
begin
  Result := 0;
  {$push}{$I-}
  AssignFile(F, '/proc/self/statm');
  Reset(F);
  if IOResult <> 0 then Exit;
  ReadLn(F, S);
  CloseFile(F);
  if IOResult <> 0 then Exit;
  {$pop}
  A := SplitList(StringReplace(S, ' ', ',', [rfReplaceAll]));
  if Length(A) > 1 then Result := StrToInt64Def(A[1], 0) * 4 div 1024;
end;

{ with the cache down, the last answer stands }
procedure Poll(Shared: Boolean);
var
  I: Integer;
begin
  Down := not Opt.Force and FileExists(MaintenanceFile);
  if not Shared then Exit;
  BeginScope;
  try
    try
      for I := 0 to High(Opt.Queues) do Paused[I] := Ord(QueuePaused(Conn.Name, Opt.Queues[I]));
    except
      on E: Exception do Report(E);
    end;
  finally
    EndScope;
  end;
end;

{ False = the cache did not respond }
function ReadRestartMark(Shared: Boolean; out Mark: string): Boolean;
begin
  Mark := '';
  Result := not Shared;
  if Result then Exit;
  BeginScope;
  try
    try
      Mark := Cache.Get(RestartKey, '').AsString;
      Result := True;
    except
      on E: Exception do Report(E);
    end;
  finally
    EndScope;
  end;
end;

{ does the stuck job now belong to the monitor? }
function TakeExpired(S: TSlot): Boolean;
begin
  EnterCriticalSection(S.Lock);
  Result := S.Active and not S.Taken and (S.Deadline <> 0) and (GetTickCount64 > S.Deadline) and
    (InterlockedCompareExchange(S.State, JobSettling, JobRunning) = JobRunning);
  if Result then S.Taken := True;
  LeaveCriticalSection(S.Lock);
end;

procedure SettleTaken(S: TSlot);
var
  J: TQueuedJob;
begin
  BeginScope;
  try
    J := TQueuedJob.Create(Conn, S.Queue, S.Id, S.Body, S.Attempts);
    J.Reserved := S.Reserved;
    Print(J.Name + ' ' + J.Uuid + ' TIMEOUT');
    SettleTimedOut(J, Opt.Run);
  finally
    UnwindScope(nil);
  end;
end;

function RunWorker(const Options: TWorkerOptions): Integer;
var
  Threads: array of TWorkThread;
  Slots: array of TSlot;
  I, Expired: Integer;
  Began, NextPoll: QWord;
  Shared, Known, All: Boolean;
  Mark, Current: string;
  Previous: TScope;
begin
  Opt := Options;
  Conn := Queue.Connection(Opt.Connection);
  if Conn.Immediate then raise EQueue.CreateFmt('Connection "%s" runs jobs immediately: it has no worker', [Conn.Name]);
  if Opt.Queues = nil then
  begin
    SetLength(Opt.Queues, 1);
    Opt.Queues[0] := Conn.QueueOr('');
  end;
  if Opt.Workers < 1 then Opt.Workers := 1;
  if Opt.Once then Opt.Workers := 1;
  if (Opt.Run.Timeout > 0) and (Opt.Run.Timeout >= Conn.RetryAfter) then
    Print(Format('WARNING: --timeout (%d) must be less than retry_after (%d), or a job may run twice',
      [Opt.Run.Timeout, Conn.RetryAfter]));

  GotPause := 0;
  Closing := False;
  StopFlag := 0;
  Busy := 0;
  Taken_ := 0;
  Done_ := 0;
  Result := 0;
  Expired := 0;
  fpSignal(SIGTERM, @OnStop);
  fpSignal(SIGINT, @OnStop);
  fpSignal(SIGQUIT, @OnStop);
  fpSignal(SIGUSR2, @OnPause);
  fpSignal(SIGCONT, @OnPause);
  fpSignal(SIGPIPE, SignalHandler(SIG_IGN));
  if IsSupervised then
  begin
    { did the supervisor die? Finish the jobs and exit, instead of being orphaned }
    prctl(1, SIGTERM, 0, 0, 0);
    if fpGetPPid = 1 then GotStop := 1;
  end;

  Paused := nil;
  SetLength(Paused, Length(Opt.Queues));
  Shared := not ((Cache.Driver is TArrayStore) or (Cache.Driver is TNullStore));
  { outside the command's scope: the monitor opens and closes its own }
  Previous := SwitchScope(nil);
  try
    Poll(Shared);
    Known := ReadRestartMark(Shared, Mark);
    Began := GetTickCount64;
    NextPoll := Began + 1000;
    Threads := nil;
    Slots := nil;
    SetLength(Threads, Opt.Workers);
    SetLength(Slots, Opt.Workers);
    for I := 0 to High(Threads) do
    begin
      Slots[I] := TSlot.Create;
      Threads[I] := TWorkThread.Create(True);
      Threads[I].Slot := Slots[I];
    end;
    for I := 0 to High(Threads) do Threads[I].Start;

    repeat
      Sleep(Tick);
      if GotStop <> 0 then
      begin
        Closing := True;
        StopFlag := 1;
      end;
      for I := 0 to High(Slots) do
        if TakeExpired(Slots[I]) then
        begin
          Inc(Expired);
          { the other jobs finish undisturbed: Closing, without StopFlag }
          Closing := True;
          if (Expired = 1) and IsSupervised then fpKill(fpGetPPid, SIGUSR1);
        end;
      if GetTickCount64 >= NextPoll then
      begin
        NextPoll := GetTickCount64 + 1000;
        Poll(Shared);
        if ReadRestartMark(Shared, Current) then
        begin
          { cache down at startup: the first read is the baseline, not a queue:restart }
          if not Known then Mark := Current;
          Known := True;
          if Current <> Mark then Closing := True;
        end;
        if (Opt.MaxTime > 0) and (GetTickCount64 - Began >= QWord(Opt.MaxTime) * 1000) then Closing := True;
        if (Opt.MemoryMb > 0) and not Closing and (MemoryMb >= Opt.MemoryMb) then
        begin
          Closing := True;
          Result := ExitMemory;
        end;
      end;
      All := True;
      for I := 0 to High(Slots) do
        if not Slots[I].Finished and not Slots[I].Taken then All := False;
    until All;

    if Expired > 0 then
    begin
      Result := ExitTimeout;
      { the stuck thread may be holding something the monitor needs: the system ends the process if this takes too long }
      fpSignal(SIGALRM, SignalHandler(SIG_DFL));
      fpAlarm(SettleSeconds);
      for I := 0 to High(Slots) do
        if Slots[I].Taken then SettleTaken(Slots[I]);
      Log.FlushAll;
      { one is still stuck: we cannot wait for it or free what it uses }
      for I := 0 to High(Slots) do
        if not Slots[I].Finished then QuickExit(ExitTimeout);
      fpAlarm(0);
    end;
    for I := 0 to High(Threads) do
    begin
      Threads[I].WaitFor;
      Threads[I].Free;
      Slots[I].Free;
    end;
  finally
    SwitchScope(Previous);
    GotStop := 0;
    Opt := Default(TWorkerOptions);
    Paused := nil;
  end;
end;

{ ---------- supervisor ---------- }

function SelfPath: string;
begin
  Result := fpReadLink('/proc/self/exe');
  if Copy(Result, Length(Result) - 9, 10) = ' (deleted)' then SetLength(Result, Length(Result) - 10);
  if Result = '' then Result := ExpandFileName(ParamStr(0));
end;

function Launch(const Args: TStringArray): TProcess;
var
  I: Integer;
begin
  Result := TProcess.Create(nil);
  Result.Executable := SelfPath;
  for I := 0 to High(Args) do Result.Parameters.Add(Args[I]);
  for I := 1 to GetEnvironmentVariableCount do Result.Environment.Add(GetEnvironmentString(I));
  Result.Environment.Add(ChildVar + '=1');
  Result.Options := [];
  Result.Execute;
end;

function Supervise(const Args: TStringArray): Integer;
var
  Child: TProcess;
  Old: array of TProcess;
  I, Fast: Integer;
  Began: QWord;
  Signaled: Boolean;
  WasPaused: LongInt;

  procedure Tell(P: TProcess; Sig: cint);
  begin
    if P.Running then fpKill(P.ProcessID, Sig);
  end;

  procedure TellAll(Sig: cint);
  var
    N: Integer;
  begin
    if Child <> nil then Tell(Child, Sig);
    for N := 0 to High(Old) do Tell(Old[N], Sig);
  end;

  { removes those that have already exited }
  procedure Sweep;
  var
    N, K: Integer;
  begin
    K := 0;
    for N := 0 to High(Old) do
      if Old[N].Running then
      begin
        Old[K] := Old[N];
        Inc(K);
      end
      else Old[N].Free;
    SetLength(Old, K);
  end;

  procedure Wait(Ms: Integer);
  var
    Limit: QWord;
  begin
    Limit := GetTickCount64 + QWord(Ms);
    while (GotStop = 0) and (GetTickCount64 < Limit) do Sleep(Tick);
  end;

begin
  Result := 0;
  GotStop := 0;
  GotReplace := 0;
  GotPause := 0;
  WasPaused := 0;
  fpSignal(SIGTERM, @OnStop);
  fpSignal(SIGINT, @OnStop);
  fpSignal(SIGQUIT, @OnStop);
  fpSignal(SIGUSR1, @OnReplace);
  fpSignal(SIGUSR2, @OnPause);
  fpSignal(SIGCONT, @OnPause);
  Old := nil;
  Fast := 0;
  Child := Launch(Args);
  Began := GetTickCount64;
  try
    repeat
      Sleep(Tick);
      Sweep;
      if GotPause <> WasPaused then
      begin
        WasPaused := GotPause;
        if WasPaused <> 0 then TellAll(SIGUSR2) else TellAll(SIGCONT);
      end;
      if GotReplace <> 0 then
      begin
        { the current one has a stuck job: it finishes the others on its own, and a new one takes over the queue }
        GotReplace := 0;
        SetLength(Old, Length(Old) + 1);
        Old[High(Old)] := Child;
        Child := nil;
        Child := Launch(Args);
        Began := GetTickCount64;
      end;
      if not Child.Running and (GotReplace = 0) then
      begin
        Signaled := (Child.ExitStatus and $7F) <> 0;
        Result := Child.ExitCode;
        if not Signaled and (Result = 0) then Break;
        if GetTickCount64 - Began > 5000 then Fast := 0 else Inc(Fast);
        { configuration error: retrying does not help }
        if (Fast >= 5) and not Signaled and (Result <> ExitMemory) then Break;
        WriteLn(StdErr, 'Worker stopped (code ', Child.ExitStatus, '); starting another');
        if Fast > 0 then Wait(Fast * 500);
        if GotStop <> 0 then Break;
        Result := 0;
        FreeAndNil(Child);
        Child := Launch(Args);
        Began := GetTickCount64;
      end;
    until GotStop <> 0;
    if GotStop <> 0 then
    begin
      Result := 0;
      TellAll(SIGTERM);
    end;
    { waits for those still working }
    while (Child <> nil) and Child.Running do Sleep(Tick);
    while Old <> nil do
    begin
      Sleep(Tick);
      Sweep;
    end;
  finally
    Child.Free;
    for I := 0 to High(Old) do Old[I].Free;
    GotStop := 0;
  end;
end;

end.
