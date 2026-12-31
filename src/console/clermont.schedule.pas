{ Scheduler. In routes/console.pas:
    Schedule.Command('report:generate --month').DailyAt('13:00').Weekdays;
    Schedule.Job(TCleanTrash).Hourly;
    Schedule.Call(@Backup).Name('backup').Weekly.OnOneServer;
  On the server, one cron line:  * * * * * /path/to/app schedule:run >> /dev/null 2>&1
  or a long-running process: ./app schedule:work.
  Adding this unit to the uses clause of the app registers the schedule:* commands. }
unit Clermont.Schedule;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Clermont.Contracts, Clermont.Console, Clermont.Queue, Clermont.Support, Clermont.Cron, Clermont.Events;

type
  ESchedule = class(Exception);
  TScheduleProc = procedure;
  { receives what the command wrote }
  TScheduleOutputProc = procedure(const Output: string);
  TScheduleTest = function: Boolean;

  TTaskKind = (tkShared, tkCommand, tkExec, tkCall, tkJob);

  TTaskHook = record
    When: (hwBefore, hwAfter, hwSuccess, hwFailure);
    Proc: TScheduleProc;
    WithOutput: TScheduleOutputProc;
    Ping: string;
  end;

  TTaskFilter = record
    Test: TScheduleTest;
    Negate: Boolean;
    { time range, in minutes of the day }
    IsTime: Boolean;
    From, Until_: Integer;
  end;

  { A task. The methods chain }
  TScheduledEvent = class
  private
    FKind: TTaskKind;
    FLine: string;
    FArgs: TStringArray;
    FProc: TScheduleProc;
    FJobClass: TJobClass;
    FEnvelope: TJobEnvelope;
    FJobQueue, FJobConnection: string;
    FFields: array[0..4] of string;
    FRepeat: Integer;
    FZone, FName, FOutput: string;
    FAppend, FNoOverlap, FOneServer, FBackground, FInMaintenance, FWhenPaused: Boolean;
    FExpires: Integer;
    FEnvironments: TStringArray;
    FFilters: array of TTaskFilter;
    FHooks: array of TTaskHook;
    { seconds div FRepeat of the last run in this minute }
    FSlot: Integer;
    { OnOneServer answer for this run: 0 = not asked, 1 = runs here, 2 = another server }
    FElected: Integer;
    procedure CopyShared(From: TScheduledEvent);
    function Put(const Minute, Hour: string; const Day: string = ''; const Month: string = ''; const Week: string = ''): TScheduledEvent;
    function AddFilter(const F: TTaskFilter): TScheduledEvent;
    function AddTime(const A, B: string; Negate: Boolean): TScheduledEvent;
    function AddHook(const H: TTaskHook): TScheduledEvent;
    function Ping(AWhen: Integer; Condition: Boolean; const Url: string): TScheduledEvent;
    procedure CheckKind(const What: string);
    procedure RunHooks(const Moments: array of Integer; const Output: string);
    function LocalNow: Carbon;
  public
    { ---- frequency ---- }
    function Cron(const Expression: string): TScheduledEvent;
    function RepeatEvery(Seconds: Integer): TScheduledEvent;
    function EverySecond: TScheduledEvent;
    function EveryTwoSeconds: TScheduledEvent;
    function EveryFiveSeconds: TScheduledEvent;
    function EveryTenSeconds: TScheduledEvent;
    function EveryFifteenSeconds: TScheduledEvent;
    function EveryTwentySeconds: TScheduledEvent;
    function EveryThirtySeconds: TScheduledEvent;
    function EveryMinute: TScheduledEvent;
    function EveryTwoMinutes: TScheduledEvent;
    function EveryThreeMinutes: TScheduledEvent;
    function EveryFourMinutes: TScheduledEvent;
    function EveryFiveMinutes: TScheduledEvent;
    function EveryTenMinutes: TScheduledEvent;
    function EveryFifteenMinutes: TScheduledEvent;
    function EveryThirtyMinutes: TScheduledEvent;
    function Hourly: TScheduledEvent;
    function HourlyAt(Minute: Integer): TScheduledEvent;
    function HourlyAt(const Minutes: array of Integer): TScheduledEvent;
    function EveryOddHour(Minute: Integer = 0): TScheduledEvent;
    function EveryTwoHours(Minute: Integer = 0): TScheduledEvent;
    function EveryThreeHours(Minute: Integer = 0): TScheduledEvent;
    function EveryFourHours(Minute: Integer = 0): TScheduledEvent;
    function EverySixHours(Minute: Integer = 0): TScheduledEvent;
    function Daily: TScheduledEvent;
    function DailyAt(const Time: string): TScheduledEvent;
    { changes only the time: .Weekly.Mondays.At('13:00') }
    function At(const Time: string): TScheduledEvent;
    function TwiceDaily(First: Integer = 1; Second: Integer = 13): TScheduledEvent;
    function TwiceDailyAt(First: Integer = 1; Second: Integer = 13; Minute: Integer = 0): TScheduledEvent;
    function DaysOfMonth(const List: array of Integer): TScheduledEvent;
    function Weekly: TScheduledEvent;
    { 0 = Sunday }
    function WeeklyOn(Day: Integer; const Time: string = '0:0'): TScheduledEvent;
    function Monthly: TScheduledEvent;
    function MonthlyOn(Day: Integer = 1; const Time: string = '0:0'): TScheduledEvent;
    function TwiceMonthly(First: Integer = 1; Second: Integer = 16; const Time: string = '0:0'): TScheduledEvent;
    function LastDayOfMonth(const Time: string = '0:0'): TScheduledEvent;
    function Quarterly: TScheduledEvent;
    function QuarterlyOn(Day: Integer = 1; const Time: string = '0:0'): TScheduledEvent;
    function Yearly: TScheduledEvent;
    function YearlyOn(Month: Integer = 1; Day: Integer = 1; const Time: string = '0:0'): TScheduledEvent;
    { default: app.schedule_timezone, or the app time zone }
    function Timezone(const Name_: string): TScheduledEvent;

    { ---- constraints; all of them must pass ---- }
    function Weekdays: TScheduledEvent;
    function Weekends: TScheduledEvent;
    function Sundays: TScheduledEvent;
    function Mondays: TScheduledEvent;
    function Tuesdays: TScheduledEvent;
    function Wednesdays: TScheduledEvent;
    function Thursdays: TScheduledEvent;
    function Fridays: TScheduledEvent;
    function Saturdays: TScheduledEvent;
    function Days(const List: array of Integer): TScheduledEvent;
    { includes both ends; may cross midnight: ('23:00', '4:00') }
    function Between(const A, B: string): TScheduledEvent;
    function UnlessBetween(const A, B: string): TScheduledEvent;
    { functions only, evaluated every time. A Boolean here would be computed once, at boot }
    function When(Test: TScheduleTest): TScheduledEvent;
    function Skip(Test: TScheduleTest): TScheduledEvent;
    function Environments(const List: array of string): TScheduledEvent;

    { ---- execution ---- }
    { identifies the task in schedule:list and in the locks. Required for Call with WithoutOverlapping or OnOneServer }
    function Name(const S: string): TScheduledEvent;
    { does not start while the previous run is still going. The lock expires on its own after Minutes }
    function WithoutOverlapping(Minutes: Integer = 1440): TScheduledEvent;
    function OnOneServer: TScheduledEvent;
    { Command and Exec only: does not hold up the other tasks of the same minute }
    function RunInBackground: TScheduledEvent;
    function EvenInMaintenanceMode: TScheduledEvent;
    function EvenWhenPaused: TScheduledEvent;

    { ---- output (Command and Exec only) ---- }
    function SendOutputTo(const FileName: string): TScheduledEvent;
    function AppendOutputTo(const FileName: string): TScheduledEvent;

    { ---- before and after ---- }
    function Before(Proc: TScheduleProc): TScheduledEvent;
    function After(Proc: TScheduleProc): TScheduledEvent;
    function After(Proc: TScheduleOutputProc): TScheduledEvent;
    { exit code 0, or a function that raised no exception }
    function OnSuccess(Proc: TScheduleProc): TScheduledEvent;
    function OnSuccess(Proc: TScheduleOutputProc): TScheduledEvent;
    function OnFailure(Proc: TScheduleProc): TScheduledEvent;
    function OnFailure(Proc: TScheduleOutputProc): TScheduledEvent;
    function PingBefore(const Url: string): TScheduledEvent;
    function PingBeforeIf(Condition: Boolean; const Url: string): TScheduledEvent;
    function ThenPing(const Url: string): TScheduledEvent;
    function ThenPingIf(Condition: Boolean; const Url: string): TScheduledEvent;
    function PingOnSuccess(const Url: string): TScheduledEvent;
    function PingOnSuccessIf(Condition: Boolean; const Url: string): TScheduledEvent;
    function PingOnFailure(const Url: string): TScheduledEvent;
    function PingOnFailureIf(Condition: Boolean; const Url: string): TScheduledEvent;

    { only on Schedule.Shared: tasks created in Proc start with these options }
    procedure Group(Proc: TScheduleProc);

    { ---- lookup ---- }
    function Expression: string;
    { the name, or the command }
    function Summary: string;
    function MutexName: string;
    { does the expression match now, in the task time zone? Also checks the environment and maintenance mode }
    function IsDue: Boolean;
    function FiltersPass: Boolean;
    function NextRun(out AWhen: Carbon): Boolean;
    property Kind: TTaskKind read FKind;
    property RepeatSeconds: Integer read FRepeat;
  end;

  TSchedule = class
  private
    FEvents: array of TScheduledEvent;
    FGroup, FShared: TScheduledEvent;
    FCache: string;
    FAllOnOne: Boolean;
    FPrint: TScheduleOutputProc;
    function Add(Kind: TTaskKind): TScheduledEvent;
    procedure Say(const S: string);
    function StoreName: string;
    function Execute(E: TScheduledEvent; out Output: string): Integer;
    procedure Launch(E: TScheduledEvent; const Owner: string);
    procedure Start(E: TScheduledEvent);
    function Elected(E: TScheduledEvent; const Began: Carbon): Boolean;
    procedure Consider(E: TScheduledEvent; const Began: Carbon; IsPaused: Boolean);
    procedure Check;
  public
    destructor Destroy; override;
    { clermont command: Schedule.Command('emails:send anna --force') }
    function Command(const Line: string): TScheduledEvent; overload;
    function Command(const AName: string; const Args: array of string): TScheduledEvent; overload;
    { system command }
    function Exec(const Line: string): TScheduledEvent;
    function Call(Proc: TScheduleProc): TScheduledEvent;
    { a new job every time }
    function Job(C: TJobClass; const QueueName: string = ''; const ConnectionName: string = ''): TScheduledEvent; overload;
    { with data: stores the job as it is now }
    function Job(J: TJob; const QueueName: string = ''; const ConnectionName: string = ''): TScheduledEvent; overload;
    { options for several tasks: Schedule.Shared.Daily.OnOneServer.Group(@Reports) }
    function Shared: TScheduledEvent;
    { cache for the locks; '' = the default }
    procedure UseCache(const Store: string);
    procedure AlwaysOnOneServer;

    { ---- execution: what the commands use ---- }
    { runs what is due this minute. If there are sub-minute tasks, stays until the minute ends }
    procedure Run(Print: TScheduleOutputProc = nil);
    { runs one now, ignoring schedule and constraints }
    procedure RunNow(E: TScheduledEvent; Print: TScheduleOutputProc = nil);
    procedure Finish(const Mutex, Owner: string; Code: Integer);
    procedure Pause;
    procedure Resume;
    function Paused: Boolean;
    { stops the schedule:run processes in progress }
    procedure Interrupt;
    { releases the WithoutOverlapping locks. Returns how many }
    function ClearCache: Integer;
    { deletes everything (tests) }
    procedure Clear;
    function Count: Integer;
    function Item(I: Integer): TScheduledEvent;
  end;

  { events dispatched through Clermont.Events. Task is valid during the event }
  TScheduledTaskEvent = class(TEvent)
  public
    Task: TScheduledEvent;
    ExitCode: Integer;
    Millis: Int64;
  end;
  TScheduledTaskStarting = class(TScheduledTaskEvent) end;
  TScheduledTaskFinished = class(TScheduledTaskEvent) end;
  TScheduledTaskFailed = class(TScheduledTaskEvent) end;
  TScheduledTaskSkipped = class(TScheduledTaskEvent) end;

  TScheduleRunCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;
  TScheduleWorkCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;
  TScheduleListCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;
  TScheduleTestCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;
  TScheduleInterruptCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;
  TScheduleClearCacheCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;
  TSchedulePauseCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;
  TScheduleContinueCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;
  { called by the background process when it finishes }
  TScheduleFinishCommand = class(TCommand)
  public
    function Signature: string; override;
    function Hidden: Boolean; override;
    function Handle: Integer; override;
  end;

const
  Sunday = 0; Monday = 1; Tuesday = 2; Wednesday = 3; Thursday = 4; Friday = 5; Saturday = 6;

var
  { PingBefore, ThenPing...; nil = Http.Get with a 10 s limit }
  SchedulePingHook: procedure(const Url: string) = nil;
  { wait between checks of sub-minute tasks (tests move the clock forward here); nil = Sleep }
  ScheduleSleepHook: procedure(Ms: Integer) = nil;

function Schedule: TSchedule;

{ schedule:work: did the minute change? A clock set well back restarts from there; a shift of seconds does not repeat the minute }
function NewMinute(var Last: Int64; Minute: Int64): Boolean;

implementation

uses
  BaseUnix, Process, Clermont.Scope, Clermont.Config, Clermont.App, Clermont.Cache, Clermont.Encryption, Clermont.Exceptions, Clermont.HttpClient, Clermont.Middleware,
  Clermont.Queue.Worker;

const
  MutexPrefix = 'framework/schedule-';
  PausedKey = 'framework/schedule-paused';
  InterruptKey = 'framework/schedule-interrupt';
  hmBefore = 0;
  hmAfter = 1;
  hmSuccess = 2;
  hmFailure = 3;

var
  Main: TSchedule;
  GotStop: LongInt = 0;

function Schedule: TSchedule;
begin
  Result := Main;
end;

procedure OnStop(Sig: cint); cdecl;
begin
  GotStop := 1;
end;

{ a scheduled command may have replaced the handlers }
procedure CatchSignals;
begin
  fpSignal(SIGTERM, @OnStop);
  fpSignal(SIGINT, @OnStop);
  fpSignal(SIGQUIT, @OnStop);
end;

function JoinInts(const A: array of Integer): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(A) do
  begin
    if I > 0 then Result := Result + ',';
    Result := Result + IntToStr(A[I]);
  end;
end;

{ '13:00', '8:5' or '8' }
procedure ReadTime(const S: string; out Hour, Minute: Integer);
var
  P: Integer;
begin
  P := Pos(':', S);
  if P = 0 then P := Length(S) + 1;
  Hour := StrToIntDef(Copy(S, 1, P - 1), -1);
  if P > Length(S) then Minute := 0 else Minute := StrToIntDef(Copy(S, P + 1, MaxInt), -1);
  if (Hour < 0) or (Hour > 23) or (Minute < 0) or (Minute > 59) then
    raise ESchedule.Create('Invalid time: ' + S + '. Use HH:MM');
end;

function ShellQuote(const S: string): string;
begin
  Result := '''' + StringReplace(S, '''', '''\''''', [rfReplaceAll]) + '''';
end;

function ReadAll(const FileName: string): string;
var
  F: TFileStream;
begin
  Result := '';
  if not FileExists(FileName) then Exit;
  F := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, F.Size);
    if Result <> '' then F.ReadBuffer(Result[1], Length(Result));
  finally
    F.Free;
  end;
end;

procedure WriteOutput(E: TScheduledEvent; const Text: string);
var
  F: TFileStream;
  Mode: Word;
begin
  if E.FOutput = '' then Exit;
  if ExtractFileDir(E.FOutput) <> '' then ForceDirectories(ExtractFileDir(E.FOutput));
  Mode := fmCreate;
  if E.FAppend and FileExists(E.FOutput) then Mode := fmOpenWrite or fmShareDenyNone;
  F := TFileStream.Create(E.FOutput, Mode);
  try
    F.Seek(0, soEnd);
    if Text <> '' then F.WriteBuffer(Text[1], Length(Text));
  finally
    F.Free;
  end;
end;

{ ---------- TScheduledEvent ---------- }

procedure TScheduledEvent.CopyShared(From: TScheduledEvent);
begin
  FFields := From.FFields;
  FRepeat := From.FRepeat;
  FZone := From.FZone;
  FOutput := From.FOutput;
  FAppend := From.FAppend;
  FNoOverlap := From.FNoOverlap;
  FExpires := From.FExpires;
  FOneServer := From.FOneServer;
  FBackground := From.FBackground;
  FInMaintenance := From.FInMaintenance;
  FWhenPaused := From.FWhenPaused;
  FEnvironments := Copy(From.FEnvironments);
  FFilters := Copy(From.FFilters);
  FHooks := Copy(From.FHooks);
end;

{ '' = leaves the field alone }
function TScheduledEvent.Put(const Minute, Hour, Day, Month, Week: string): TScheduledEvent;
begin
  if Minute <> '' then FFields[0] := Minute;
  if Hour <> '' then FFields[1] := Hour;
  if Day <> '' then FFields[2] := Day;
  if Month <> '' then FFields[3] := Month;
  if Week <> '' then FFields[4] := Week;
  { fails at boot, not when it is time to run }
  TCron.Parse(Expression);
  Result := Self;
end;

function TScheduledEvent.Cron(const Expression: string): TScheduledEvent;
var
  S: string;
  I, N: Integer;
begin
  TCron.Parse(Expression);
  S := Trim(Expression);
  if S[1] = '@' then
    case LowerCase(S) of
      '@yearly', '@annually': S := '0 0 1 1 *';
      '@monthly': S := '0 0 1 * *';
      '@weekly': S := '0 0 * * 0';
      '@hourly': S := '0 * * * *';
    else
      S := '0 0 * * *';
    end;
  for I := 0 to 4 do FFields[I] := '';
  N := 0;
  for I := 1 to Length(S) do
    if S[I] in [' ', #9] then
    begin
      if not (S[I - 1] in [' ', #9]) then Inc(N);
    end
    else FFields[N] := FFields[N] + S[I];
  Result := Self;
end;

function TScheduledEvent.RepeatEvery(Seconds: Integer): TScheduledEvent;
begin
  if (Seconds < 1) or (60 mod Seconds <> 0) then
    raise ESchedule.CreateFmt('RepeatEvery(%d): use a divisor of 60', [Seconds]);
  FRepeat := Seconds;
  Result := EveryMinute;
end;

function TScheduledEvent.EverySecond: TScheduledEvent;
begin
  Result := RepeatEvery(1);
end;

function TScheduledEvent.EveryTwoSeconds: TScheduledEvent;
begin
  Result := RepeatEvery(2);
end;

function TScheduledEvent.EveryFiveSeconds: TScheduledEvent;
begin
  Result := RepeatEvery(5);
end;

function TScheduledEvent.EveryTenSeconds: TScheduledEvent;
begin
  Result := RepeatEvery(10);
end;

function TScheduledEvent.EveryFifteenSeconds: TScheduledEvent;
begin
  Result := RepeatEvery(15);
end;

function TScheduledEvent.EveryTwentySeconds: TScheduledEvent;
begin
  Result := RepeatEvery(20);
end;

function TScheduledEvent.EveryThirtySeconds: TScheduledEvent;
begin
  Result := RepeatEvery(30);
end;

function TScheduledEvent.EveryMinute: TScheduledEvent;
begin
  Result := Put('*', '');
end;

function TScheduledEvent.EveryTwoMinutes: TScheduledEvent;
begin
  Result := Put('*/2', '');
end;

function TScheduledEvent.EveryThreeMinutes: TScheduledEvent;
begin
  Result := Put('*/3', '');
end;

function TScheduledEvent.EveryFourMinutes: TScheduledEvent;
begin
  Result := Put('*/4', '');
end;

function TScheduledEvent.EveryFiveMinutes: TScheduledEvent;
begin
  Result := Put('*/5', '');
end;

function TScheduledEvent.EveryTenMinutes: TScheduledEvent;
begin
  Result := Put('*/10', '');
end;

function TScheduledEvent.EveryFifteenMinutes: TScheduledEvent;
begin
  Result := Put('*/15', '');
end;

function TScheduledEvent.EveryThirtyMinutes: TScheduledEvent;
begin
  Result := Put('*/30', '');
end;

function TScheduledEvent.Hourly: TScheduledEvent;
begin
  Result := Put('0', '');
end;

function TScheduledEvent.HourlyAt(Minute: Integer): TScheduledEvent;
begin
  Result := Put(IntToStr(Minute), '');
end;

function TScheduledEvent.HourlyAt(const Minutes: array of Integer): TScheduledEvent;
begin
  Result := Put(JoinInts(Minutes), '');
end;

function TScheduledEvent.EveryOddHour(Minute: Integer): TScheduledEvent;
begin
  Result := Put(IntToStr(Minute), '1-23/2');
end;

function TScheduledEvent.EveryTwoHours(Minute: Integer): TScheduledEvent;
begin
  Result := Put(IntToStr(Minute), '*/2');
end;

function TScheduledEvent.EveryThreeHours(Minute: Integer): TScheduledEvent;
begin
  Result := Put(IntToStr(Minute), '*/3');
end;

function TScheduledEvent.EveryFourHours(Minute: Integer): TScheduledEvent;
begin
  Result := Put(IntToStr(Minute), '*/4');
end;

function TScheduledEvent.EverySixHours(Minute: Integer): TScheduledEvent;
begin
  Result := Put(IntToStr(Minute), '*/6');
end;

function TScheduledEvent.Daily: TScheduledEvent;
begin
  Result := Put('0', '0');
end;

function TScheduledEvent.DailyAt(const Time: string): TScheduledEvent;
var
  H, M: Integer;
begin
  ReadTime(Time, H, M);
  Result := Put(IntToStr(M), IntToStr(H));
end;

function TScheduledEvent.At(const Time: string): TScheduledEvent;
begin
  Result := DailyAt(Time);
end;

function TScheduledEvent.TwiceDaily(First, Second: Integer): TScheduledEvent;
begin
  Result := TwiceDailyAt(First, Second, 0);
end;

function TScheduledEvent.TwiceDailyAt(First, Second, Minute: Integer): TScheduledEvent;
begin
  Result := Put(IntToStr(Minute), JoinInts([First, Second]));
end;

function TScheduledEvent.DaysOfMonth(const List: array of Integer): TScheduledEvent;
begin
  Result := Put('0', '0', JoinInts(List), '*', '*');
end;

function TScheduledEvent.Weekly: TScheduledEvent;
begin
  Result := Put('0', '0', '', '', '0');
end;

function TScheduledEvent.WeeklyOn(Day: Integer; const Time: string): TScheduledEvent;
begin
  Result := DailyAt(Time).Days([Day]);
end;

function TScheduledEvent.Monthly: TScheduledEvent;
begin
  Result := Put('0', '0', '1');
end;

function TScheduledEvent.MonthlyOn(Day: Integer; const Time: string): TScheduledEvent;
begin
  Result := DailyAt(Time).Put('', '', IntToStr(Day));
end;

function TScheduledEvent.TwiceMonthly(First, Second: Integer; const Time: string): TScheduledEvent;
begin
  Result := DailyAt(Time).Put('', '', JoinInts([First, Second]));
end;

function TScheduledEvent.LastDayOfMonth(const Time: string): TScheduledEvent;
begin
  Result := DailyAt(Time).Put('', '', 'L');
end;

function TScheduledEvent.Quarterly: TScheduledEvent;
begin
  Result := Put('0', '0', '1', '1-12/3');
end;

function TScheduledEvent.QuarterlyOn(Day: Integer; const Time: string): TScheduledEvent;
begin
  Result := DailyAt(Time).Put('', '', IntToStr(Day), '1-12/3');
end;

function TScheduledEvent.Yearly: TScheduledEvent;
begin
  Result := Put('0', '0', '1', '1');
end;

function TScheduledEvent.YearlyOn(Month, Day: Integer; const Time: string): TScheduledEvent;
begin
  Result := DailyAt(Time).Put('', '', IntToStr(Day), IntToStr(Month));
end;

function TScheduledEvent.Timezone(const Name_: string): TScheduledEvent;
begin
  FindTimezone(Name_);
  FZone := Name_;
  Result := Self;
end;

function TScheduledEvent.Weekdays: TScheduledEvent;
begin
  Result := Put('', '', '', '', '1-5');
end;

function TScheduledEvent.Weekends: TScheduledEvent;
begin
  Result := Put('', '', '', '', '6,0');
end;

function TScheduledEvent.Sundays: TScheduledEvent;
begin
  Result := Days([0]);
end;

function TScheduledEvent.Mondays: TScheduledEvent;
begin
  Result := Days([1]);
end;

function TScheduledEvent.Tuesdays: TScheduledEvent;
begin
  Result := Days([2]);
end;

function TScheduledEvent.Wednesdays: TScheduledEvent;
begin
  Result := Days([3]);
end;

function TScheduledEvent.Thursdays: TScheduledEvent;
begin
  Result := Days([4]);
end;

function TScheduledEvent.Fridays: TScheduledEvent;
begin
  Result := Days([5]);
end;

function TScheduledEvent.Saturdays: TScheduledEvent;
begin
  Result := Days([6]);
end;

function TScheduledEvent.Days(const List: array of Integer): TScheduledEvent;
begin
  Result := Put('', '', '', '', JoinInts(List));
end;

function TScheduledEvent.AddFilter(const F: TTaskFilter): TScheduledEvent;
begin
  SetLength(FFilters, Length(FFilters) + 1);
  FFilters[High(FFilters)] := F;
  Result := Self;
end;

function TScheduledEvent.AddTime(const A, B: string; Negate: Boolean): TScheduledEvent;
var
  F: TTaskFilter;
  H, M: Integer;
begin
  F := Default(TTaskFilter);
  F.IsTime := True;
  F.Negate := Negate;
  ReadTime(A, H, M);
  F.From := H * 60 + M;
  ReadTime(B, H, M);
  F.Until_ := H * 60 + M;
  Result := AddFilter(F);
end;

function TScheduledEvent.Between(const A, B: string): TScheduledEvent;
begin
  Result := AddTime(A, B, False);
end;

function TScheduledEvent.UnlessBetween(const A, B: string): TScheduledEvent;
begin
  Result := AddTime(A, B, True);
end;

function TScheduledEvent.When(Test: TScheduleTest): TScheduledEvent;
var
  F: TTaskFilter;
begin
  F := Default(TTaskFilter);
  F.Test := Test;
  Result := AddFilter(F);
end;

function TScheduledEvent.Skip(Test: TScheduleTest): TScheduledEvent;
begin
  Result := When(Test);
  FFilters[High(FFilters)].Negate := True;
end;

function TScheduledEvent.Environments(const List: array of string): TScheduledEvent;
var
  I: Integer;
begin
  SetLength(FEnvironments, Length(List));
  for I := 0 to High(List) do FEnvironments[I] := List[I];
  Result := Self;
end;

function TScheduledEvent.Name(const S: string): TScheduledEvent;
begin
  FName := S;
  Result := Self;
end;

function TScheduledEvent.WithoutOverlapping(Minutes: Integer): TScheduledEvent;
begin
  if Minutes < 1 then raise ESchedule.Create('WithoutOverlapping: use at least 1 minute');
  FNoOverlap := True;
  FExpires := Minutes;
  Result := Self;
end;

function TScheduledEvent.OnOneServer: TScheduledEvent;
begin
  FOneServer := True;
  Result := Self;
end;

procedure TScheduledEvent.CheckKind(const What: string);
begin
  if FKind in [tkCall, tkJob] then
    raise ESchedule.Create(What + ' only works with Schedule.Command and Schedule.Exec');
end;

function TScheduledEvent.RunInBackground: TScheduledEvent;
begin
  CheckKind('RunInBackground');
  FBackground := True;
  Result := Self;
end;

function TScheduledEvent.EvenInMaintenanceMode: TScheduledEvent;
begin
  FInMaintenance := True;
  Result := Self;
end;

function TScheduledEvent.EvenWhenPaused: TScheduledEvent;
begin
  FWhenPaused := True;
  Result := Self;
end;

function TScheduledEvent.SendOutputTo(const FileName: string): TScheduledEvent;
begin
  CheckKind('SendOutputTo');
  FOutput := FileName;
  FAppend := False;
  Result := Self;
end;

function TScheduledEvent.AppendOutputTo(const FileName: string): TScheduledEvent;
begin
  CheckKind('AppendOutputTo');
  FOutput := FileName;
  FAppend := True;
  Result := Self;
end;

function TScheduledEvent.AddHook(const H: TTaskHook): TScheduledEvent;
begin
  SetLength(FHooks, Length(FHooks) + 1);
  FHooks[High(FHooks)] := H;
  Result := Self;
end;

function TScheduledEvent.Before(Proc: TScheduleProc): TScheduledEvent;
var
  H: TTaskHook;
begin
  H := Default(TTaskHook);
  H.When := hwBefore;
  H.Proc := Proc;
  Result := AddHook(H);
end;

function TScheduledEvent.After(Proc: TScheduleProc): TScheduledEvent;
begin
  Result := Before(Proc);
  FHooks[High(FHooks)].When := hwAfter;
end;

function TScheduledEvent.After(Proc: TScheduleOutputProc): TScheduledEvent;
var
  H: TTaskHook;
begin
  H := Default(TTaskHook);
  H.When := hwAfter;
  H.WithOutput := Proc;
  Result := AddHook(H);
end;

function TScheduledEvent.OnSuccess(Proc: TScheduleProc): TScheduledEvent;
begin
  Result := Before(Proc);
  FHooks[High(FHooks)].When := hwSuccess;
end;

function TScheduledEvent.OnSuccess(Proc: TScheduleOutputProc): TScheduledEvent;
begin
  Result := After(Proc);
  FHooks[High(FHooks)].When := hwSuccess;
end;

function TScheduledEvent.OnFailure(Proc: TScheduleProc): TScheduledEvent;
begin
  Result := Before(Proc);
  FHooks[High(FHooks)].When := hwFailure;
end;

function TScheduledEvent.OnFailure(Proc: TScheduleOutputProc): TScheduledEvent;
begin
  Result := After(Proc);
  FHooks[High(FHooks)].When := hwFailure;
end;

function TScheduledEvent.Ping(AWhen: Integer; Condition: Boolean; const Url: string): TScheduledEvent;
var
  H: TTaskHook;
begin
  Result := Self;
  if not Condition then Exit;
  H := Default(TTaskHook);
  case AWhen of
    hmBefore: H.When := hwBefore;
    hmAfter: H.When := hwAfter;
    hmSuccess: H.When := hwSuccess;
  else
    H.When := hwFailure;
  end;
  H.Ping := Url;
  AddHook(H);
end;

function TScheduledEvent.PingBefore(const Url: string): TScheduledEvent;
begin
  Result := Ping(hmBefore, True, Url);
end;

function TScheduledEvent.PingBeforeIf(Condition: Boolean; const Url: string): TScheduledEvent;
begin
  Result := Ping(hmBefore, Condition, Url);
end;

function TScheduledEvent.ThenPing(const Url: string): TScheduledEvent;
begin
  Result := Ping(hmAfter, True, Url);
end;

function TScheduledEvent.ThenPingIf(Condition: Boolean; const Url: string): TScheduledEvent;
begin
  Result := Ping(hmAfter, Condition, Url);
end;

function TScheduledEvent.PingOnSuccess(const Url: string): TScheduledEvent;
begin
  Result := Ping(hmSuccess, True, Url);
end;

function TScheduledEvent.PingOnSuccessIf(Condition: Boolean; const Url: string): TScheduledEvent;
begin
  Result := Ping(hmSuccess, Condition, Url);
end;

function TScheduledEvent.PingOnFailure(const Url: string): TScheduledEvent;
begin
  Result := Ping(hmFailure, True, Url);
end;

function TScheduledEvent.PingOnFailureIf(Condition: Boolean; const Url: string): TScheduledEvent;
begin
  Result := Ping(hmFailure, Condition, Url);
end;

procedure DoPing(const Url: string);
begin
  { a ping target that is down must not break the task }
  try
    if SchedulePingHook <> nil then SchedulePingHook(Url)
    else Http.ConnectTimeout(10).Timeout(10).Get(Url);
  except
    on E: Exception do Report(E);
  end;
end;

procedure TScheduledEvent.RunHooks(const Moments: array of Integer; const Output: string);
var
  I, K: Integer;
begin
  for I := 0 to High(FHooks) do
    for K := 0 to High(Moments) do
      if Ord(FHooks[I].When) = Moments[K] then
        if FHooks[I].Ping <> '' then DoPing(FHooks[I].Ping)
        else if FHooks[I].WithOutput <> nil then FHooks[I].WithOutput(Output)
        else FHooks[I].Proc();
end;

procedure TScheduledEvent.Group(Proc: TScheduleProc);
var
  Outer: TScheduledEvent;
begin
  if FKind <> tkShared then raise ESchedule.Create('Group only exists on Schedule.Shared');
  Outer := Main.FGroup;
  Main.FGroup := Self;
  Main.FShared := nil;
  try
    Proc();
  finally
    Main.FGroup := Outer;
    Free;
  end;
end;

function TScheduledEvent.Expression: string;
begin
  Result := FFields[0] + ' ' + FFields[1] + ' ' + FFields[2] + ' ' + FFields[3] + ' ' + FFields[4];
end;

function TScheduledEvent.Summary: string;
var
  I: Integer;
begin
  if FName <> '' then Exit(FName);
  case FKind of
    tkCommand:
      begin
        Result := FLine;
        for I := 0 to High(FArgs) do
          if (FArgs[I] = '') or (Pos(' ', FArgs[I]) > 0) then Result := Result + ' "' + FArgs[I] + '"'
          else Result := Result + ' ' + FArgs[I];
      end;
    tkExec: Result := FLine;
    tkJob: if FJobClass <> nil then Result := FJobClass.ClassName else Result := FEnvelope.DisplayName;
  else
    Result := '(unnamed function)';
  end;
end;

function TScheduledEvent.MutexName: string;
begin
  Result := MutexPrefix + Copy(Sha256Hex(Expression + '|' + IntToStr(Ord(FKind)) + '|' + Summary), 1, 40);
end;

function TScheduledEvent.LocalNow: Carbon;
var
  Z: string;
begin
  Z := FZone;
  if Z = '' then Z := Config('app.schedule_timezone');
  if Z = '' then Result := Carbon.Now else Result := Carbon.Now(Z);
end;

function TScheduledEvent.IsDue: Boolean;
begin
  Result := (FInMaintenance or not FileExists(MaintenanceFile)) and TCron.Parse(Expression).Matches(LocalNow) and
    ((FEnvironments = nil) or App.Environment(FEnvironments));
end;

function TScheduledEvent.FiltersPass: Boolean;
var
  I, M: Integer;
  F: ^TTaskFilter;
  Ok: Boolean;
  T: Carbon;
begin
  Result := True;
  for I := 0 to High(FFilters) do
  begin
    F := @FFilters[I];
    if F^.IsTime then
    begin
      T := LocalNow;
      M := T.Hour * 60 + T.Minute;
      if F^.From <= F^.Until_ then Ok := (M >= F^.From) and (M <= F^.Until_)
      else Ok := (M >= F^.From) or (M <= F^.Until_);
    end
    else Ok := F^.Test();
    if Ok = F^.Negate then Exit(False);
  end;
end;

function TScheduledEvent.NextRun(out AWhen: Carbon): Boolean;
begin
  Result := TCron.Parse(Expression).Next(LocalNow, AWhen);
end;

{ ---------- TSchedule: definition ---------- }

destructor TSchedule.Destroy;
begin
  Clear;
  inherited Destroy;
end;

procedure TSchedule.Clear;
var
  E: TScheduledEvent;
begin
  for E in FEvents do E.Free;
  FEvents := nil;
  FreeAndNil(FShared);
  FAllOnOne := False;
  FCache := '';
end;

function NewEvent(Kind: TTaskKind): TScheduledEvent;
var
  I: Integer;
begin
  Result := TScheduledEvent.Create;
  Result.FKind := Kind;
  for I := 0 to 4 do Result.FFields[I] := '*';
end;

function TSchedule.Add(Kind: TTaskKind): TScheduledEvent;
begin
  Result := NewEvent(Kind);
  if FGroup <> nil then
  begin
    Result.CopyShared(FGroup);
    if (Kind in [tkCall, tkJob]) then
    begin
      Result.FBackground := False;
      Result.FOutput := '';
    end;
  end;
  SetLength(FEvents, Length(FEvents) + 1);
  FEvents[High(FEvents)] := Result;
end;

function TSchedule.Command(const AName: string; const Args: array of string): TScheduledEvent;
var
  I: Integer;
begin
  Result := Add(tkCommand);
  Result.FLine := AName;
  SetLength(Result.FArgs, Length(Args));
  for I := 0 to High(Args) do Result.FArgs[I] := Args[I];
end;

function TSchedule.Command(const Line: string): TScheduledEvent;
var
  A: TStringArray;
begin
  A := SplitCommandLine(Line);
  if A = nil then raise ESchedule.Create('Provide the command');
  Result := Command(A[0], Copy(A, 1, MaxInt));
end;

function TSchedule.Exec(const Line: string): TScheduledEvent;
begin
  Result := Add(tkExec);
  Result.FLine := Line;
end;

function TSchedule.Call(Proc: TScheduleProc): TScheduledEvent;
begin
  Result := Add(tkCall);
  Result.FProc := Proc;
end;

function TSchedule.Job(C: TJobClass; const QueueName, ConnectionName: string): TScheduledEvent;
begin
  Result := Add(tkJob);
  Result.FJobClass := C;
  Result.FJobQueue := QueueName;
  Result.FJobConnection := ConnectionName;
end;

function TSchedule.Job(J: TJob; const QueueName, ConnectionName: string): TScheduledEvent;
begin
  Result := Add(tkJob);
  if QueueName <> '' then J.QueueName := QueueName;
  if ConnectionName <> '' then J.ConnectionName := ConnectionName;
  Result.FEnvelope := MakeEnvelope(J);
end;

function TSchedule.Shared: TScheduledEvent;
begin
  { from a Shared without Group that was left behind }
  FreeAndNil(FShared);
  FShared := NewEvent(tkShared);
  if FGroup <> nil then FShared.CopyShared(FGroup);
  Result := FShared;
end;

procedure TSchedule.UseCache(const Store: string);
begin
  FCache := Store;
end;

procedure TSchedule.AlwaysOnOneServer;
begin
  FAllOnOne := True;
end;

function TSchedule.Count: Integer;
begin
  Result := Length(FEvents);
end;

function TSchedule.Item(I: Integer): TScheduledEvent;
begin
  Result := FEvents[I];
end;

{ ---------- TSchedule: execution ---------- }

function TSchedule.StoreName: string;
begin
  Result := FCache;
  if Result = '' then Result := Cache.Name;
end;

procedure TSchedule.Say(const S: string);
begin
  if FPrint <> nil then FPrint(S);
end;

{ warnings that depend on the complete definition }
procedure TSchedule.Check;
var
  E: TScheduledEvent;
  Local: Boolean;
begin
  Local := (Cache.Store(StoreName).Driver is TArrayStore) or (Cache.Store(StoreName).Driver is TNullStore);
  for E in FEvents do
  begin
    if (E.FKind = tkCall) and (E.FName = '') and (E.FNoOverlap or E.FOneServer) then
      raise ESchedule.Create('Schedule.Call with WithoutOverlapping or OnOneServer needs a Name');
    if Local and (E.FNoOverlap or E.FOneServer) then
      Say('WARNING: ' + E.Summary + ' uses a lock, but the cache "' + StoreName +
        '" is not visible to other processes. Use file, database or redis');
  end;
end;

procedure Fire(C: TEventClass; Task: TScheduledEvent; Code: Integer; Millis: Int64);
var
  E: TScheduledTaskEvent;
begin
  if not Event.HasListeners(C) then Exit;
  try
    E := TScheduledTaskEvent(C.Create);
    E.Task := Task;
    E.ExitCode := Code;
    E.Millis := Millis;
    E.Dispatch;
  except
    on X: Exception do Report(X);
  end;
end;

{ system command line, in the project folder, with stdout and stderr combined }
function RunShell(const Line: string; out Output: string): Integer;
var
  P: TProcess;
  B: array[0..8191] of Char;
  N: Integer;
begin
  Output := '';
  P := TProcess.Create(nil);
  try
    P.Executable := '/bin/sh';
    P.Parameters.Add('-c');
    P.Parameters.Add(Line);
    P.CurrentDirectory := BasePath;
    P.Options := [poUsePipes, poStderrToOutPut];
    P.Execute;
    P.CloseInput;
    repeat
      N := P.Output.Read(B, SizeOf(B));
      if N > 0 then Output := Output + Copy(string(B), 1, N);
    until N <= 0;
    P.WaitOnExit;
    Result := P.ExitCode;
    if (Result = 0) and (P.ExitStatus and $7F <> 0) then Result := 128 + (P.ExitStatus and $7F);
  finally
    P.Free;
  end;
end;

function TSchedule.Execute(E: TScheduledEvent; out Output: string): Integer;
var
  J: TJob;
begin
  Output := '';
  Result := 0;
  case E.FKind of
    tkCommand: Result := Cli.Call(E.FLine, E.FArgs, Output);
    tkExec: Result := RunShell(E.FLine, Output);
    tkCall: E.FProc();
    tkJob:
      if E.FJobClass <> nil then
      begin
        J := TJob(E.FJobClass.Create);
        if E.FJobQueue <> '' then J.QueueName := E.FJobQueue;
        if E.FJobConnection <> '' then J.ConnectionName := E.FJobConnection;
        J.Dispatch;
      end
      else PushEnvelope(E.FEnvelope);
  end;
end;

{ the shell waits for the command and calls schedule:finish, which runs the After hooks and releases the lock }
procedure TSchedule.Launch(E: TScheduledEvent; const Owner: string);
var
  Line, Target, Arg: string;
  P: TProcess;
begin
  if E.FKind = tkExec then Line := '(' + E.FLine + ')'
  else
  begin
    Line := ShellQuote(SelfPath) + ' ' + ShellQuote(E.FLine);
    for Arg in E.FArgs do Line := Line + ' ' + ShellQuote(Arg);
  end;
  Target := '/dev/null';
  if E.FOutput <> '' then
  begin
    Target := ShellQuote(E.FOutput);
    if ExtractFileDir(E.FOutput) <> '' then ForceDirectories(ExtractFileDir(E.FOutput));
  end;
  if E.FAppend then Target := '>> ' + Target else Target := '> ' + Target;
  Line := '(' + Line + ' ' + Target + ' 2>&1; ' + ShellQuote(SelfPath) + ' schedule:finish ' + ShellQuote(E.MutexName) +
    ' "$?" --owner=' + ShellQuote(Owner) + ') > /dev/null 2>&1 &';
  P := TProcess.Create(nil);
  try
    P.Executable := '/bin/sh';
    P.Parameters.Add('-c');
    P.Parameters.Add(Line);
    P.CurrentDirectory := BasePath;
    P.Options := [poWaitOnExit, poNewProcessGroup];
    P.Execute;
    if P.ExitStatus <> 0 then raise ESchedule.Create('Could not start in the background: ' + E.Summary);
  finally
    P.Free;
  end;
end;

procedure TSchedule.Start(E: TScheduledEvent);
var
  L: TCacheLock;
  Outer: TScope;
  Code: Integer;
  Output, Owner, Status: string;
  T: QWord;
  Failed, Detached: Boolean;
begin
  Outer := CurrentScope;
  BeginScope;
  try
    L := nil;
    Owner := '';
    if E.FNoOverlap then
    begin
      L := Cache.Store(StoreName).Lock(E.MutexName, E.FExpires * 60);
      if not L.Get then
      begin
        Say(E.Summary + ' skipped: the previous run is still in progress');
        Fire(TScheduledTaskSkipped, E, 0, 0);
        Exit;
      end;
      Owner := L.Owner;
    end;
    Fire(TScheduledTaskStarting, E, 0, 0);
    T := GetTickCount64;
    Code := 0;
    Output := '';
    Detached := False;
    Failed := False;
    try
      E.RunHooks([hmBefore], '');
      if E.FBackground then
      begin
        Launch(E, Owner);
        Detached := True;
        { the lock now belongs to the started process }
        if L <> nil then L.Detach;
        Say(E.Summary + ' in the background');
        Exit;
      end;
      try
        Code := Execute(E, Output);
        Failed := Code <> 0;
      except
        on X: Exception do
        begin
          Failed := True;
          Code := 1;
          Report(X);
        end;
      end;
      WriteOutput(E, Output);
      E.RunHooks([hmAfter], Output);
      if Failed then E.RunHooks([hmFailure], Output) else E.RunHooks([hmSuccess], Output);
    except
      on X: Exception do
      begin
        Failed := True;
        Report(X);
      end;
    end;
    if Detached then Exit;
    T := GetTickCount64 - T;
    if Failed then Status := 'FAILURE' else Status := 'OK';
    Say(E.Summary + ' ' + IntToStr(T) + 'ms ' + Status);
    if Failed then Fire(TScheduledTaskFailed, E, Code, T) else Fire(TScheduledTaskFinished, E, Code, T);
  finally
    { releases the lock, if it still belongs to this run }
    try
      UnwindScope(Outer);
    except
      on X: Exception do Report(X);
    end;
    CatchSignals;
  end;
end;

procedure TSchedule.Finish(const Mutex, Owner: string; Code: Integer);
var
  E: TScheduledEvent;
  Output: string;
begin
  for E in FEvents do
    if E.MutexName = Mutex then
    begin
      try
        if E.FOutput <> '' then Output := ReadAll(E.FOutput) else Output := '';
        E.RunHooks([hmAfter], Output);
        if Code = 0 then E.RunHooks([hmSuccess], Output) else E.RunHooks([hmFailure], Output);
        if Code = 0 then Fire(TScheduledTaskFinished, E, Code, 0) else Fire(TScheduledTaskFailed, E, Code, 0);
      finally
        if Owner <> '' then Cache.Store(StoreName).RestoreLock(Mutex, Owner).Release;
      end;
      Exit;
    end;
end;

{ the first server to claim the minute gets the task }
function TSchedule.Elected(E: TScheduledEvent; const Began: Carbon): Boolean;
begin
  if E.FElected = 0 then
    if Cache.Store(StoreName).Add(E.MutexName + ':' + Began.Utc.Format('YmdHi'), True, 3600) then E.FElected := 1
    else E.FElected := 2;
  Result := E.FElected = 1;
end;

procedure TSchedule.Consider(E: TScheduledEvent; const Began: Carbon; IsPaused: Boolean);
var
  Ok: Boolean;
begin
  if IsPaused and not E.FWhenPaused then
  begin
    Fire(TScheduledTaskSkipped, E, 0, 0);
    Exit;
  end;
  try
    Ok := E.FiltersPass;
  except
    on X: Exception do
    begin
      Report(X);
      Ok := False;
    end;
  end;
  { lock unreachable (cache down): this task does not run, but the others do }
  try
    if Ok and (E.FOneServer or (FAllOnOne and ((E.FKind <> tkCall) or (E.FName <> '')))) and not Elected(E, Began) then
    begin
      Say(E.Summary + ' skipped: already ran on another server');
      Ok := False;
    end;
    if Ok then Start(E) else Fire(TScheduledTaskSkipped, E, 0, 0);
  except
    on X: Exception do
    begin
      Report(X);
      Say(E.Summary + ' FAILED: ' + X.Message);
      Fire(TScheduledTaskFailed, E, 1, 0);
    end;
  end;
end;

procedure TSchedule.Run(Print: TScheduleOutputProc);
var
  Began: Carbon;
  EndMs, StartMs, NowMs: Int64;
  Due, Repeating: array of TScheduledEvent;
  E: TScheduledEvent;
  I, Slot: Integer;
  IsPaused: Boolean;
  Outer: TScope;

  { each pass frees what it allocated: the loop can last a minute }
  function Halted: Boolean;
  var
    S: string;
  begin
    if GotStop <> 0 then Exit(True);
    Outer := CurrentScope;
    BeginScope;
    S := '';
    try
      IsPaused := Paused;
      try
        S := Cache.Get(InterruptKey, '').AsString;
      except
        on E: Exception do Report(E);
      end;
    finally
      UnwindScope(Outer);
    end;
    Result := (S <> '') and (StrToInt64Def(S, 0) >= Began.TimestampMs);
  end;

begin
  FPrint := Print;
  GotStop := 0;
  CatchSignals;
  Began := Carbon.Now;
  Check;
  Due := nil;
  for E in FEvents do
    if E.IsDue then
    begin
      SetLength(Due, Length(Due) + 1);
      Due[High(Due)] := E;
    end;
  if Due = nil then
  begin
    Say('No tasks due right now');
    Exit;
  end;
  IsPaused := Paused;
  StartMs := Began.TimestampMs - Began.TimestampMs mod 60000;
  EndMs := StartMs + 60000;
  Repeating := nil;
  for E in Due do
  begin
    if GotStop <> 0 then Exit;
    E.FElected := 0;
    if E.FRepeat > 0 then
    begin
      E.FSlot := (ClockMs - StartMs) div (E.FRepeat * 1000);
      SetLength(Repeating, Length(Repeating) + 1);
      Repeating[High(Repeating)] := E;
    end;
    Consider(E, Began, IsPaused);
  end;
  if Repeating = nil then Exit;
  I := 0;
  repeat
    if ScheduleSleepHook <> nil then ScheduleSleepHook(50) else Sleep(50);
    if GotStop <> 0 then Exit;
    { the signal comes through the cache: checking twice a second is enough }
    if I mod 10 = 0 then
      if Halted then Exit;
    Inc(I);
    for E in Repeating do
    begin
      NowMs := ClockMs;
      if NowMs >= EndMs then Exit;
      { by position in the minute, not by elapsed time: delays do not add up }
      Slot := (NowMs - StartMs) div (E.FRepeat * 1000);
      if Slot <= E.FSlot then Continue;
      E.FSlot := Slot;
      if not E.FInMaintenance and FileExists(MaintenanceFile) then Continue;
      Consider(E, Began, IsPaused);
    end;
  until ClockMs >= EndMs;
end;

procedure TSchedule.RunNow(E: TScheduledEvent; Print: TScheduleOutputProc);
begin
  FPrint := Print;
  Start(E);
end;

procedure TSchedule.Pause;
begin
  NeedSharedCache;
  Cache.Forever(PausedKey, True);
end;

procedure TSchedule.Resume;
begin
  NeedSharedCache;
  Cache.Forget(PausedKey);
end;

{ a cache that is down must not stop the scheduler }
function TSchedule.Paused: Boolean;
begin
  Result := False;
  try
    Result := Cache.Has(PausedKey);
  except
    on E: Exception do Report(E);
  end;
end;

procedure TSchedule.Interrupt;
begin
  NeedSharedCache;
  Cache.Put(InterruptKey, IntToStr(ClockMs), 120);
end;

function TSchedule.ClearCache: Integer;
var
  E: TScheduledEvent;
  L: TCacheLock;
begin
  Result := 0;
  for E in FEvents do
  begin
    if not E.FNoOverlap then Continue;
    L := Cache.Store(StoreName).Lock(E.MutexName, 1);
    if L.Get then L.Release
    else
    begin
      L.ForceRelease;
      Inc(Result);
      Say('Lock released: ' + E.Summary);
    end;
  end;
end;

{ ---------- commands ---------- }

var
  { running command, for whoever receives the lines }
  Printer: TCommand;

procedure PrintLine(const S: string);
begin
  Printer.Line('  ' + Carbon.Now.ToDateTimeString + ' ' + S);
end;

function TScheduleRunCommand.Signature: string;
begin
  Result := 'schedule:run';
end;

function TScheduleRunCommand.Description: string;
begin
  Result := 'Run the tasks scheduled for this minute';
end;

function TScheduleRunCommand.Handle: Integer;
begin
  Printer := Self;
  Schedule.Run(@PrintLine);
  Result := 0;
end;

function TScheduleWorkCommand.Signature: string;
begin
  Result := 'schedule:work';
end;

function TScheduleWorkCommand.Description: string;
begin
  Result := 'Call schedule:run every minute until interrupted';
end;

function NewMinute(var Last: Int64; Minute: Int64): Boolean;
begin
  Result := Minute > Last;
  if Result or (Minute < Last - 1) then Last := Minute;
end;

{ one process per minute: a slow task does not delay the next minute }
function TScheduleWorkCommand.Handle: Integer;
var
  List: array of TProcess;
  I, N: Integer;
  Minute, Last: Int64;
  P: TProcess;
begin
  Info('Scheduler running. Press Ctrl+C to stop');
  GotStop := 0;
  CatchSignals;
  List := nil;
  { like cron, starts at the turn of the minute }
  Last := ClockMs div 60000;
  repeat
    Sleep(50);
    N := 0;
    for I := 0 to High(List) do
      if List[I].Running then
      begin
        List[N] := List[I];
        Inc(N);
      end
      else List[I].Free;
    SetLength(List, N);
    Minute := ClockMs div 60000;
    if (GotStop = 0) and NewMinute(Last, Minute) then
    begin
      P := TProcess.Create(nil);
      SetLength(List, Length(List) + 1);
      List[High(List)] := P;
      P.Executable := SelfPath;
      P.Parameters.Add('schedule:run');
      if Output.Quiet then P.Parameters.Add('--quiet');
      P.Options := [];
      P.Execute;
    end;
  until GotStop <> 0;
  { lets each one finish its current task, then exits }
  for I := 0 to High(List) do
    if List[I].Running then fpKill(List[I].ProcessID, SIGTERM);
  for I := 0 to High(List) do
  begin
    while List[I].Running do Sleep(50);
    List[I].Free;
  end;
  Result := 0;
end;

function TScheduleListCommand.Signature: string;
begin
  Result := 'schedule:list {--timezone= : Time zone used to show the times} {--next : Sort by next run}';
end;

function TScheduleListCommand.Description: string;
begin
  Result := 'List the scheduled tasks';
end;

function TScheduleListCommand.Handle: Integer;
var
  Cells: TStringArray;
  Keys: array of Int64;
  Order: array of Integer;
  I, K, X: Integer;
  T: Carbon;
  E: TScheduledEvent;
  S: string;
begin
  Result := 0;
  if Schedule.Count = 0 then
  begin
    Info('No scheduled tasks');
    Exit;
  end;
  Keys := nil;
  Order := nil;
  Cells := nil;
  SetLength(Keys, Schedule.Count);
  SetLength(Order, Schedule.Count);
  SetLength(Cells, Schedule.Count * 3);
  for I := 0 to High(Order) do
  begin
    Order[I] := I;
    if Schedule.Item(I).NextRun(T) then Keys[I] := T.Timestamp else Keys[I] := High(Int64);
  end;
  if HasOption('next') then
    for I := 1 to High(Order) do
    begin
      X := Order[I];
      K := I - 1;
      while (K >= 0) and (Keys[Order[K]] > Keys[X]) do
      begin
        Order[K + 1] := Order[K];
        Dec(K);
      end;
      Order[K + 1] := X;
    end;
  for I := 0 to High(Order) do
  begin
    E := Schedule.Item(Order[I]);
    S := E.Expression;
    if E.RepeatSeconds > 0 then S := S + ' ' + IntToStr(E.RepeatSeconds) + 's';
    Cells[I * 3] := S;
    Cells[I * 3 + 1] := E.Summary;
    if not E.NextRun(T) then Cells[I * 3 + 2] := 'never'
    else
    begin
      if Option('timezone') <> '' then T := T.Timezone(Option('timezone')) else T := T.Timezone(Carbon.Now.TimezoneName);
      Cells[I * 3 + 2] := T.ToDateTimeString + ' ' + T.TimezoneName;
    end;
  end;
  Table(['When', 'Task', 'Next'], Cells);
end;

function TScheduleTestCommand.Signature: string;
begin
  Result := 'schedule:test {--name= : Name or command of the task}';
end;

function TScheduleTestCommand.Description: string;
begin
  Result := 'Run a task now';
end;

function TScheduleTestCommand.Handle: Integer;
var
  Found: TScheduledEvent;
  Hits: Integer;
  Names: TStringArray;
  I: Integer;
  S: string;
begin
  if Schedule.Count = 0 then Fail('No scheduled tasks');
  S := Option('name');
  if S = '' then
  begin
    Names := nil;
    SetLength(Names, Schedule.Count);
    for I := 0 to High(Names) do Names[I] := Schedule.Item(I).Summary;
    S := Choice('Which task?', Names);
  end;
  { the full text, or a part that only one task has: --name=emails:send }
  Found := nil;
  Hits := 0;
  for I := 0 to Schedule.Count - 1 do
  begin
    if Schedule.Item(I).Summary = S then
    begin
      Found := Schedule.Item(I);
      Hits := 1;
      Break;
    end;
    if Pos(S, Schedule.Item(I).Summary) = 0 then Continue;
    Found := Schedule.Item(I);
    Inc(Hits);
  end;
  if Hits > 1 then Fail('More than one task has "' + S + '" in its name; check schedule:list and type the full name');
  if Hits = 1 then
  begin
    Printer := Self;
    Schedule.RunNow(Found, @PrintLine);
    Exit(0);
  end;
  Fail('Task not found: ' + S + '. See schedule:list');
  Result := 1;
end;

function TScheduleInterruptCommand.Signature: string;
begin
  Result := 'schedule:interrupt';
end;

function TScheduleInterruptCommand.Description: string;
begin
  Result := 'Stop the schedule:run processes in progress (use on deploy)';
end;

function TScheduleInterruptCommand.Handle: Integer;
begin
  Schedule.Interrupt;
  Info('Signal sent');
  Result := 0;
end;

function TScheduleClearCacheCommand.Signature: string;
begin
  Result := 'schedule:clear-cache';
end;

function TScheduleClearCacheCommand.Description: string;
begin
  Result := 'Release WithoutOverlapping locks that got stuck';
end;

function TScheduleClearCacheCommand.Handle: Integer;
begin
  NeedSharedCache;
  Info(IntToStr(Schedule.ClearCache) + ' lock(s) released');
  Result := 0;
end;

function TSchedulePauseCommand.Signature: string;
begin
  Result := 'schedule:pause';
end;

function TSchedulePauseCommand.Description: string;
begin
  Result := 'Pause the scheduled tasks';
end;

function TSchedulePauseCommand.Handle: Integer;
begin
  Schedule.Pause;
  Info('Scheduler paused');
  Result := 0;
end;

function TScheduleContinueCommand.Signature: string;
begin
  Result := 'schedule:continue';
end;

function TScheduleContinueCommand.Description: string;
begin
  Result := 'Undo schedule:pause';
end;

function TScheduleContinueCommand.Handle: Integer;
begin
  Schedule.Resume;
  Info('Scheduler resumed');
  Result := 0;
end;

function TScheduleFinishCommand.Signature: string;
begin
  Result := 'schedule:finish {id} {code=0} {--owner=}';
end;

function TScheduleFinishCommand.Hidden: Boolean;
begin
  Result := True;
end;

function TScheduleFinishCommand.Handle: Integer;
begin
  Schedule.Finish(Argument('id'), Option('owner'), StrToIntDef(Argument('code'), 1));
  Result := 0;
end;

initialization
  Main := TSchedule.Create;
  Cli.Add([TScheduleRunCommand, TScheduleWorkCommand, TScheduleListCommand, TScheduleTestCommand, TScheduleInterruptCommand,
    TScheduleClearCacheCommand, TSchedulePauseCommand, TScheduleContinueCommand, TScheduleFinishCommand]);

finalization
  FreeAndNil(Main);

end.
