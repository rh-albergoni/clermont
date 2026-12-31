{ Scheduler and cron, with a frozen clock (Carbon.SetTestNow). No database; the cache uses files. With arguments, the
  program itself serves schedule:run and so on. }
program test_schedule;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring, BaseUnix,{$endif}
  SysUtils, Clermont.Redis, Classes, Process, Clermont.Scope, Clermont.Contracts, Clermont.Config, Clermont.Console, Clermont.App, Clermont.Support, Clermont.Cron, Clermont.Cache, Clermont.HttpClient,
  Clermont.Middleware, Clermont.Queue, Clermont.Queue.Worker, Clermont.Events, Clermont.Schedule, Clermont.Exceptions, InfraKit;

type
  TClean = class(TJob)
  private
    FN: Integer;
  public
    procedure Handle; override;
  published
    property Number: Integer read FN write FN;
  end;

var
  Journal, Screen, Dir: string;
  Respond: Boolean = True;

procedure Note(const Text: string);
begin
  Journal := Journal + Text + ' ';
end;

function Le: string;
begin
  Result := Trim(Journal);
  Journal := '';
end;

procedure TClean.Handle;
begin
  Note('job' + IntToStr(Number));
end;

procedure Show(const Text: string);
begin
  Screen := Screen + Text + #10;
end;

procedure NoteA;
begin
  Note('a');
end;

procedure NoteB;
begin
  Note('b');
end;

procedure Breaks;
begin
  raise Exception.Create('x');
end;

procedure RunBefore;
begin
  Note('runBefore');
end;

procedure RunAfter;
begin
  Note('runAfter');
end;

procedure Right;
begin
  Note('right');
end;

procedure Wrong;
begin
  Note('wrong');
end;

procedure WithOutput(const Text: string);
begin
  Note('[' + Trim(Text) + ']');
end;

function Can: Boolean;
begin
  Result := Respond;
end;

procedure Hello(Command: TCommand);
begin
  Command.Line('hello ' + Command.Argument('name'));
  if Command.Argument('name') = 'error' then Command.Fail('bad');
end;

procedure OnEvent(Event: TEvent);
begin
  Note(Event.ClassName);
end;

procedure Save(const Name, Text: string);
var
  Func: TextFile;
begin
  AssignFile(Func, Dir + '/' + Name);
  if FileExists(Dir + '/' + Name) then Append(Func) else Rewrite(Func);
  WriteLn(Func, Text);
  CloseFile(Func);
end;

function Content(const Name: string): string;
var
  Lines: TStringList;
begin
  if not FileExists(Dir + '/' + Name) then Exit('');
  Lines := TStringList.Create;
  Lines.LoadFromFile(Dir + '/' + Name);
  Result := Trim(StringReplace(Lines.Text, #10, ' ', [rfReplaceAll]));
  Lines.Free;
end;

procedure SetNow(const Text: string; const TimeZone: string = '');
begin
  Carbon.SetTestNow(Carbon.Parse(Text, TimeZone));
end;

{ matches Date? }
function IsDue(const Expr, Data: string): Boolean;
begin
  Result := TCron.Parse(Expr).Matches(Carbon.Parse(Data));
end;

function Next(const Expr, Data: string; const TimeZone: string = ''): string;
var
  Moment: Carbon;
begin
  if TCron.Parse(Expr).Next(Carbon.Parse(Data, TimeZone), Moment) then Result := Moment.Format('Y-m-d H:i') else Result := 'never';
end;

procedure Bad(const Expr: string);
begin
  try
    TCron.Parse(Expr);
    Ok(False, 'invalid cron accepted: ' + Expr);
  except
    on E: ECron do Ok(True, 'cron refuses ' + Expr);
  end;
end;

procedure TestCron;
begin
  Ok(IsDue('* * * * *', '2026-12-31 10:07') and IsDue('7 10 * * *', '2026-12-31 10:07') and not IsDue('8 10 * * *', '2026-12-31 10:07'), 'cron: simple fields');
  Ok(IsDue('*/15 8-18/2 * * *', '2026-12-31 10:45') and not IsDue('*/15 8-18/2 * * *', '2026-12-31 11:45'), 'cron: ranges and steps');
  Ok(IsDue('0 0 * JAN,DEC THU', '2026-12-31 00:00') and IsDue('0 0 * * 4', '2026-12-31 00:00'), 'cron: names and lists');
  Ok(IsDue('0 0 * * 7', '2027-01-03 00:00') and IsDue('0 0 * * 0', '2027-01-03 00:00'), 'cron: 0 and 7 are Sunday');
  Ok(IsDue('0 0 13 * 5', '2026-02-13 00:00') and IsDue('0 0 13 * 5', '2026-12-13 00:00') and IsDue('0 0 13 * 5', '2026-12-18 00:00') and
    not IsDue('0 0 13 * 5', '2026-12-14 00:00'), 'cron: day OR day of the week');
  Ok(IsDue('0 0 L * *', '2028-02-29 00:00') and not IsDue('0 0 L * *', '2028-02-28 00:00'), 'cron: L');
  Ok(IsDue('0 0 LW * *', '2027-01-29 00:00') and IsDue('0 0 16W * *', '2027-01-15 00:00') and IsDue('0 0 1W * *', '2027-05-03 00:00'), 'cron: LW and nW');
  Ok(IsDue('0 0 * * 5L', '2027-01-29 00:00') and not IsDue('0 0 * * 5L', '2027-01-22 00:00') and IsDue('0 0 * * 1#2', '2027-01-11 00:00') and
    not IsDue('0 0 * * 1#2', '2027-01-04 00:00'), 'cron: nL and n#k');
  Same(Next('0 13 * * *', '2026-12-31 13:00:00'), '2027-01-01 13:00', 'next: after now');
  Same(Next('0 0 29 2 *', '2026-12-31 13:00'), '2028-02-29 00:00', 'next: February 29');
  Same(Next('0 0 30 2 *', '2026-12-31 13:00'), 'never', 'next: impossible');
  Same(Next('*/20 9 1 */3 *', '2026-12-31 13:00:30'), '2027-01-01 09:00', 'next: composite');
  { daylight saving time: 02:30 does not exist on 2027-03-14 in New York }
  Same(Next('30 2 * * *', '2027-03-13 03:00', 'America/New_York'), '2027-03-15 02:30', 'next: an hour that does not exist');
  { in the Azores, 2027-03-28 starts at 1:00 }
  Same(Next('5 0 * * 1', '2027-03-27 12:00', 'Atlantic/Azores'), '2027-03-29 00:05', 'next: goes through a day without midnight');
  Bad('* * * *');
  Bad('60 * * * *');
  Bad('5-1 * * * *');
  Bad('* * * * * *');
  Bad('a * * * *');
  Bad('*/0 * * * *');
  Bad('1,,2 * * * *');
end;

procedure Expr(Task: TScheduledEvent; const Expected: string);
begin
  Same(Task.Expression, Expected, 'frequency ' + Expected);
end;

procedure PHour;
begin
  Schedule.Call(NoteA).DailyAt('25:00');
end;

procedure PBackground;
begin
  Schedule.Call(NoteA).RunInBackground;
end;

procedure PWithoutName;
begin
  Schedule.Run;
end;

procedure TestFrequencies;
var
  CurrentSchedule: TSchedule;
begin
  CurrentSchedule := Schedule;
  Expr(CurrentSchedule.Call(NoteA).Cron('1 2 3 4 5'), '1 2 3 4 5');
  Expr(CurrentSchedule.Call(NoteA).Cron('@weekly'), '0 0 * * 0');
  Expr(CurrentSchedule.Call(NoteA).EveryFiveMinutes, '*/5 * * * *');
  Expr(CurrentSchedule.Call(NoteA).HourlyAt(17), '17 * * * *');
  Expr(CurrentSchedule.Call(NoteA).HourlyAt([5, 35]), '5,35 * * * *');
  Expr(CurrentSchedule.Call(NoteA).EveryOddHour, '0 1-23/2 * * *');
  Expr(CurrentSchedule.Call(NoteA).EveryThreeHours(10), '10 */3 * * *');
  Expr(CurrentSchedule.Call(NoteA).DailyAt('13:05'), '5 13 * * *');
  Expr(CurrentSchedule.Call(NoteA).TwiceDailyAt(1, 13, 15), '15 1,13 * * *');
  Expr(CurrentSchedule.Call(NoteA).DaysOfMonth([1, 10, 20]), '0 0 1,10,20 * *');
  Expr(CurrentSchedule.Call(NoteA).Weekly, '0 0 * * 0');
  Expr(CurrentSchedule.Call(NoteA).WeeklyOn(1, '8:00'), '0 8 * * 1');
  Expr(CurrentSchedule.Call(NoteA).Weekly.Mondays.At('13:00'), '0 13 * * 1');
  Expr(CurrentSchedule.Call(NoteA).MonthlyOn(4, '15:00'), '0 15 4 * *');
  Expr(CurrentSchedule.Call(NoteA).TwiceMonthly(1, 16, '13:00'), '0 13 1,16 * *');
  Expr(CurrentSchedule.Call(NoteA).LastDayOfMonth('15:00'), '0 15 L * *');
  Expr(CurrentSchedule.Call(NoteA).Quarterly, '0 0 1 1-12/3 *');
  Expr(CurrentSchedule.Call(NoteA).QuarterlyOn(4, '14:00'), '0 14 4 1-12/3 *');
  Expr(CurrentSchedule.Call(NoteA).Yearly, '0 0 1 1 *');
  Expr(CurrentSchedule.Call(NoteA).YearlyOn(6, 1, '17:00'), '0 17 1 6 *');
  Expr(CurrentSchedule.Call(NoteA).Weekdays.Hourly, '0 * * * 1-5');
  Expr(CurrentSchedule.Call(NoteA).Weekends.Daily, '0 0 * * 6,0');
  Raises(PHour, ESchedule, 'invalid time');
  Raises(PBackground, ESchedule, 'RunInBackground is for commands only');
  Schedule.Clear;
end;

procedure Go;
begin
  Screen := '';
  Schedule.Run(Show);
end;

procedure Group;
begin
  Schedule.Call(NoteA);
  Schedule.Call(NoteB).Hourly;
end;

procedure Advance(Ms: Integer);
begin
  Carbon.SetTestNow(Carbon.Now.AddMilliseconds(Ms));
end;

procedure TestExecution;
var
  Settings: TRedisConfig;
  Position: Integer;
  Holder: TClean;
begin
  SetNow('2026-12-31 13:00:05');
  Schedule.Call(NoteA).DailyAt('13:00');
  Schedule.Call(NoteB).DailyAt('14:00');
  Go;
  Same(Le, 'a', 'runs only what is due');
  SetNow('2026-12-31 14:00:59');
  Go;
  Same(Le, 'b', 'an hour later, the other one');
  SetNow('2026-12-31 15:00');
  Go;
  Ok(Pos('No ', Screen) > 0, 'nothing due now');

  Schedule.Clear;
  SetNow('2026-12-31 16:00', 'UTC');
  Schedule.Call(NoteA).DailyAt('13:00').Timezone('America/Sao_Paulo');
  Schedule.Call(NoteB).DailyAt('13:00');
  Go;
  Same(Le, 'a', 'Timezone: 13:00 in Sao Paulo is 16:00 UTC');

  Schedule.Clear;
  Schedule.Call(NoteA).Between('8:00', '16:00');
  Schedule.Call(NoteB).Between('17:00', '15:00');
  Schedule.Call(RunBefore).Between('23:00', '4:00');
  Schedule.Call(RunAfter).UnlessBetween('15:00', '17:00');
  Schedule.Call(Right).UnlessBetween('23:00', '4:00');
  Go;
  Same(Le, 'a right', 'Between and UnlessBetween, across midnight too');

  Schedule.Clear;
  Schedule.Call(NoteA).When(Can);
  Schedule.Call(NoteB).Skip(Can);
  Schedule.Call(Right);
  Schedule.Call(Wrong).Environments(['production']);
  Go;
  Same(Le, 'a right', 'When, Skip and Environments');
  Respond := False;
  Go;
  Same(Le, 'b right', 'the conditions are evaluated every time');
  Respond := True;

  Schedule.Clear;
  Schedule.Shared.DailyAt('16:00').When(Can).Group(Group);
  Same(Schedule.Item(0).Expression + '|' + Schedule.Item(1).Expression, '0 16 * * *|0 16 * * *', 'Group');
  Go;
  Same(Le, 'a b', 'group tasks');

  Schedule.Clear;
  Schedule.Call(NoteA).Before(RunBefore).After(RunAfter).OnSuccess(Right).OnFailure(Wrong);
  Schedule.Call(Breaks).Name('bad').After(RunAfter).OnSuccess(Right).OnFailure(Wrong);
  Schedule.Call(NoteB);
  Go;
  Same(Le, 'runBefore a runAfter right runAfter wrong b', 'hooks; a failure does not stop the next ones');
  Ok((Pos('bad ', Screen) > 0) and (Pos('ms FAILURE', Screen) > 0), 'output shows the failure');

  Schedule.Clear;
  Schedule.Command('hello anna').OnSuccess(WithOutput).SendOutputTo(Dir + '/output/hello.txt');
  Schedule.Command('hello', ['error']).OnFailure(WithOutput).AppendOutputTo(Dir + '/output/error.txt');
  Schedule.Exec('echo "one two"; exit 3').OnFailure(WithOutput);
  Go;
  Go;
  Same(Le, '[hello anna] [hello error'#10'bad] [one two] [hello anna] [hello error'#10'bad] [one two]', 'Command and Exec: exit code and text');
  Same(Content('output/hello.txt') + '|' + Content('output/error.txt'), 'hello anna|hello error bad hello error bad', 'SendOutputTo replaces, AppendOutputTo appends');

  Schedule.Clear;
  Holder := TClean.Create;
  Holder.Number := 7;
  Schedule.Job(Holder).EveryMinute;
  Holder.Number := 8;
  Schedule.Job(TClean, 'cleanup', 'sync');
  Go;
  Same(Le, 'job7 job0', 'Job with data and by class');

  Schedule.Clear;
  Http.Fake;
  Schedule.Call(NoteA).PingBefore('http://x.test/runBefore').ThenPing('http://x.test/runAfter').PingOnFailure('http://x.test/error').PingOnSuccessIf(True, 'http://x.test/right');
  Go;
  Http.AssertSentCount(3);
  Http.AssertSent('http://x.test/right');
  Ok(Http.Recorded(0).Url = 'http://x.test/runBefore', 'pings');
  Le;

  { locks }
  Schedule.Clear;
  Schedule.Call(NoteA).Name('unique').WithoutOverlapping(5);
  Cache.Driver.Acquire(Schedule.Item(0).MutexName, 'other', 300);
  Go;
  Ok((Le = '') and (Pos('still in progress', Screen) > 0), 'WithoutOverlapping skips');
  Cli.Call('schedule:clear-cache --quiet');
  Go;
  Go;
  Same(Le, 'a a', 'schedule:clear-cache releases it; and the lock is gone after each run');
  Schedule.Clear;
  Schedule.Call(NoteA).WithoutOverlapping;
  Raises(PWithoutName, ESchedule, 'a lock on a function requires Name');

  Schedule.Clear;
  Schedule.Call(NoteA).Name('elected').OnOneServer;
  Go;
  Go;
  Same(Le, 'a', 'OnOneServer: the second server does not repeat it');
  SetNow('2026-12-31 16:01', 'UTC');
  Go;
  Same(Le, 'a', 'and runs again the next minute');

  Schedule.Clear;
  Settings := DefaultRedisConfig;
  Settings.Port := 19099;
  Redis.AddConnection('down', Settings);
  Cache.AddStore('down', TRedisStore.Create(Redis.Connection('down'), ''));
  Schedule.UseCache('down');
  Schedule.Call(NoteA).Name('x').OnOneServer;
  Schedule.Call(NoteA).Name('y').WithoutOverlapping;
  Schedule.Call(NoteB);
  Go;
  Same(Le, 'b', 'lock cache down: tasks that depend on it do not run, the rest do');

  { seconds }
  Schedule.Clear;
  SetNow('2026-12-31 16:02:03', 'UTC');
  ScheduleSleepHook := Advance;
  Schedule.Call(NoteA).EveryTenSeconds;
  Schedule.Call(NoteB).EveryThirtySeconds.OnOneServer.Name('b');
  Schedule.Call(Right).EveryMinute;
  Go;
  Same(Le, 'a b right a a a b a a', 'sub-minute tasks until the end of the minute');
  Same(Carbon.Now.Format('H:i:s'), '16:03:00', 'and the command ends when the minute does');
  ScheduleSleepHook := nil;

  { maintenance and pause }
  Schedule.Clear;
  Schedule.Call(NoteA);
  Schedule.Call(NoteB).EvenInMaintenanceMode.EvenWhenPaused;
  ForceDirectories(ExtractFileDir(MaintenanceFile));
  FileClose(FileCreate(MaintenanceFile));
  Go;
  Same(Le, 'b', 'maintenance');
  DeleteFile(MaintenanceFile);
  Cli.Call('schedule:pause --quiet');
  Go;
  Same(Le, 'b', 'schedule:pause');
  Cli.Call('schedule:continue --quiet');
  Go;
  Same(Le, 'a b', 'schedule:continue');

  Schedule.Clear;
  Event.Listen(TScheduledTaskFinished, OnEvent);
  Event.Listen(TScheduledTaskFailed, OnEvent);
  Event.Listen(TScheduledTaskSkipped, OnEvent);
  Schedule.Call(NoteA);
  Schedule.Call(Breaks);
  Schedule.Call(NoteA).Skip(Can);
  Go;
  Same(Le, 'a TScheduledTaskFinished TScheduledTaskFailed TScheduledTaskSkipped', 'events');
  Event.Forget(TScheduledTaskFinished);

  Schedule.Clear;
  Schedule.Command('hello anna').DailyAt('9:00');
  Schedule.Call(NoteA).Name('by seconds').EveryTenSeconds;
  Cli.Call('schedule:list', ['--next'], Screen);
  Position := Pos('by seconds', Screen);
  Ok((Position > 0) and (Pos('hello anna', Screen) > Position) and (Pos('2027-01-01 09:00:00 UTC', Screen) > 0), 'schedule:list');
  Cli.Call('schedule:test', ['--name=by seconds'], Screen);
  Same(Le, 'a', 'schedule:test');
  Cli.Call('schedule:test', ['--name=seconds'], Screen);
  Same(Le, 'a', 'schedule:test with part of the name');
  Ok((Cli.Call('schedule:test', ['--name=o'], Screen) = 1) and (Cli.Call('schedule:test', ['--name=nothing'], Screen) = 1) and (Le = ''), 'schedule:test: ambiguous or unknown name');
  Schedule.Clear;
  Carbon.SetTestNow;
end;

{ ---------- processes ---------- }

procedure Fast;
begin
  Save('fast.txt', 'r');
end;

procedure Definition;
begin
  Cli.Command('hello {name}', Hello);
  Cli.Command('slow', Hello);
  if GetEnvironmentVariable('TASKS') = 'deep' then
  begin
    Schedule.Command('hello deep').RunInBackground.WithoutOverlapping.SendOutputTo(Dir + '/deep.txt').OnSuccess(WithOutput);
    Schedule.Exec('sleep 1; echo two; exit 4').RunInBackground.SendOutputTo(Dir + '/two.txt').OnFailure(WithOutput);
  end
  else if GetEnvironmentVariable('TASKS') = 'seconds' then Schedule.Call(Fast).EverySecond
  else if GetEnvironmentVariable('TASKS') = 'elected' then Schedule.Call(Fast).EverySecond.OnOneServer.Name('elected');
end;

{ the hooks of the background process write to a file }
procedure Close;
begin
  if (ParamStr(1) = 'schedule:finish') and (Journal <> '') then Save('hooks.txt', Journal);
end;

function Child(const Args, Tasks: string): TProcess;
var
  I: Integer;
  Item: string;
begin
  Result := TProcess.Create(nil);
  Result.Executable := SelfPath;
  for Item in SplitCommandLine(Args) do Result.Parameters.Add(Item);
  for I := 1 to GetEnvironmentVariableCount do
    if Copy(GetEnvironmentString(I), 1, 7) <> 'HEAPTRC' then Result.Environment.Add(GetEnvironmentString(I));
  Result.Environment.Add('HEAPTRC=disabled');
  Result.Environment.Add('TASKS=' + Tasks);
  Result.Environment.Add('FOLDER=' + Dir);
  Result.Execute;
end;

procedure TestProcesses;
var
  Process: TProcess;
  Several: array[0..3] of TProcess;
  Started: QWord;
  Total: Int64;
  I, Count: Integer;
begin
  Started := GetTickCount64;
  Process := Child('schedule:run --quiet', 'deep');
  Process.WaitOnExit;
  Process.Free;
  Ok(GetTickCount64 - Started < 950, 'RunInBackground does not wait (' + IntToStr(GetTickCount64 - Started) + ' ms)');
  for I := 1 to 60 do
    if Pos('two', Content('hooks.txt')) = 0 then Sleep(50);
  Same(Content('deep.txt') + '|' + Content('two.txt'), 'hello deep|two', 'background output');
  Ok((Pos('[hello deep]', Content('hooks.txt')) > 0) and (Pos('[two]', Content('hooks.txt')) > 0), 'background hooks, with the exit code');
  Schedule.Command('hello deep').WithoutOverlapping;
  Ok(Cache.Driver.LockOwner(Schedule.Item(0).MutexName) = '', 'and the lock is released');
  Schedule.Clear;

  { does not start at the end of a minute, to leave time to measure }
  while Carbon.Now.Second > 50 do Sleep(200);
  Process := Child('schedule:run --quiet', 'seconds');
  Sleep(3300);
  Cli.Call('schedule:interrupt --quiet');
  Started := GetTickCount64;
  Process.WaitOnExit(5000);
  Ok(not Process.Running and (GetTickCount64 - Started < 1500), 'schedule:interrupt');
  Process.Terminate(9);
  Process.Free;
  Count := (Length(Content('fast.txt')) + 1) div 2;
  Ok((Count >= 3) and (Count <= 5), 'real EverySecond: ' + IntToStr(Count) + ' in 3 s');

  { four servers in the same minute }
  DeleteFile(Dir + '/fast.txt');
  while Carbon.Now.Second > 50 do Sleep(200);
  for I := 0 to High(Several) do Several[I] := Child('schedule:run --quiet', 'elected');
  Sleep(3300);
  Cli.Call('schedule:interrupt --quiet');
  for I := 0 to High(Several) do
  begin
    Several[I].WaitOnExit(5000);
    Several[I].Terminate(9);
    Several[I].Free;
  end;
  Count := (Length(Content('fast.txt')) + 1) div 2;
  Ok((Count >= 3) and (Count <= 5), 'OnOneServer with 4 processes at once: ' + IntToStr(Count) + ' in 3 s');

  { minute change with the clock adjusted }
  Total := 100;
  Ok(not NewMinute(Total, 100) and NewMinute(Total, 101) and not NewMinute(Total, 101) and NewMinute(Total, 105), 'schedule:work: each minute once');
  Ok(not NewMinute(Total, 104) and not NewMinute(Total, 105) and NewMinute(Total, 106), 'a small clock adjustment does not repeat the minute');
  Ok(not NewMinute(Total, 46) and NewMinute(Total, 47), 'clock set back one hour: moves on at the next minute, without waiting out the hour');

  Process := Child('schedule:work --quiet', 'seconds');
  Sleep(400);
  fpKill(Process.ProcessID, SIGTERM);
  Process.WaitOnExit(3000);
  Ok(not Process.Running and (Process.ExitCode = 0), 'schedule:work stops on SIGTERM');
  Process.Free;
end;

procedure Prepare;
begin
  Dir := GetEnvironmentVariable('FOLDER');
  if Dir = '' then Dir := TempDir('planner');
  SetBasePath(Dir);
  Cache.AddStore('file', TFileStore.Create(Dir + '/cache'));
  Cache.SetDefault('file');
  Config.Put('queue.default', 'sync');
  Config.Put('app.env', 'testing');
  Definition;
end;

procedure Silence(const Level, Msg: string);
begin
end;

begin
  RegisterJob([TClean]);
  App.Booted(Prepare);
  App.Terminating(Close);
  if ParamCount > 0 then App.Run
  else
  begin
    App.Boot;
    LogHook := Silence;
    BeginScope;
    TestCron;
    TestFrequencies;
    TestExecution;
    TestProcesses;
    EndScope;
    App.Shutdown;
    Finish;
  end;
end.
