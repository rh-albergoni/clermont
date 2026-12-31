{ Support for the infrastructure tests: Ok, Same, Raises, threads and helper processes }
unit InfraKit;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Process, Clermont.Scope;

type
  TProc = procedure;
  TWorkProc = procedure(Index: Integer);

procedure Ok(Condition: Boolean; const Name: string);
procedure Same(const Got, Expected, Name: string);
procedure SameInt(Got, Expected: Int64; const Name: string);
{ the exception must be of the given class; Part = piece of the message }
procedure Raises(Proc: TProc; Value: ExceptClass; const Name: string; const Part: string = '');
{ runs WorkProc(0..N-1) in threads, each with its own scope; False if any failed }
function InThreads(Count: Integer; WorkProc: TWorkProc): Boolean;
{ output of the command; '' if it fails }
function Capture(const Exe: string; const Args: array of string): string;
function Spawn(const Exe: string; const Args: array of string): TProcess;
procedure Stop(var Process: TProcess);
{ waits for the port to accept connections }
function WaitPort(Port: Word; TimeoutMs: Integer = 5000): Boolean;
{ descriptors this process has open }
function OpenFiles: Integer;
function FixturesDir: string;
function TempDir(const Name: string): string;
{ prints the total and sets the exit code }
procedure Finish;
function NanosPer(Began: Int64; Count: Int64): Double;
function NowNanos: Int64;

var
  Failures: Integer = 0;

implementation

uses
  BaseUnix, Unix, Linux, Sockets;

var
  Lock: TRTLCriticalSection;
  Total: Integer = 0;

type
  TWork = class(TThread)
  public
    Proc: TWorkProc;
    Index: Integer;
    Error: string;
    procedure Execute; override;
  end;

procedure Ok(Condition: Boolean; const Name: string);
begin
  EnterCriticalSection(Lock);
  Inc(Total);
  if Condition then WriteLn('ok    ', Name)
  else
  begin
    WriteLn('FAILURE ', Name);
    Inc(Failures);
  end;
  LeaveCriticalSection(Lock);
end;

procedure Same(const Got, Expected, Name: string);
begin
  if Got = Expected then Ok(True, Name)
  else Ok(False, Name + ' | got [' + Copy(Got, 1, 300) + '] expected [' + Copy(Expected, 1, 300) + ']');
end;

procedure SameInt(Got, Expected: Int64; const Name: string);
begin
  Same(IntToStr(Got), IntToStr(Expected), Name);
end;

procedure Raises(Proc: TProc; Value: ExceptClass; const Name, Part: string);
begin
  try
    Proc();
    Ok(False, Name + ' | did not raise an exception');
  except
    on E: Exception do
      Ok((E is Value) and ((Part = '') or (Pos(Part, E.Message) > 0)), Name + ' (' + E.ClassName + ': ' + E.Message + ')');
  end;
end;

procedure TWork.Execute;
begin
  try
    BeginScope;
    try
      Proc(Index);
    finally
      EndScope;
    end;
  except
    on E: Exception do Error := E.ClassName + ': ' + E.Message;
  end;
  ReleaseThreadScope;
end;

function InThreads(Count: Integer; WorkProc: TWorkProc): Boolean;
var
  Threads: array of TWork;
  I: Integer;
begin
  Result := True;
  Threads := nil;
  SetLength(Threads, Count);
  for I := 0 to Count - 1 do
  begin
    Threads[I] := TWork.Create(True);
    Threads[I].Proc := WorkProc;
    Threads[I].Index := I;
  end;
  for I := 0 to Count - 1 do Threads[I].Start;
  for I := 0 to Count - 1 do
  begin
    Threads[I].WaitFor;
    if Threads[I].Error <> '' then
    begin
      WriteLn('  thread ', I, ': ', Threads[I].Error);
      Result := False;
    end;
    Threads[I].Free;
  end;
end;

function Capture(const Exe: string; const Args: array of string): string;
begin
  if not RunCommand(Exe, Args, Result, [poUsePipes]) then Result := '';
end;

function Spawn(const Exe: string; const Args: array of string): TProcess;
var
  I: Integer;
begin
  Result := TProcess.Create(nil);
  Result.Executable := Exe;
  for I := 0 to High(Args) do Result.Parameters.Add(Args[I]);
  Result.Options := [];
  Result.Execute;
end;

procedure Stop(var Process: TProcess);
begin
  if Process = nil then Exit;
  if Process.Running then
  begin
    fpKill(Process.ProcessID, SIGTERM);
    Process.WaitOnExit(3000);
    if Process.Running then Process.Terminate(1);
  end;
  FreeAndNil(Process);
end;

function WaitPort(Port: Word; TimeoutMs: Integer): Boolean;
var
  Value: cint;
  SockAddr: TInetSockAddr;
  Limit: QWord;
begin
  Limit := GetTickCount64 + QWord(TimeoutMs);
  repeat
    Value := fpSocket(AF_INET, SOCK_STREAM, 0);
    SockAddr.sin_family := AF_INET;
    SockAddr.sin_port := htons(Port);
    SockAddr.sin_addr := StrToNetAddr('127.0.0.1');
    Result := fpConnect(Value, @SockAddr, SizeOf(SockAddr)) = 0;
    fpClose(Value);
    if Result then Exit;
    Sleep(30);
  until GetTickCount64 > Limit;
end;

function OpenFiles: Integer;
var
  Entry: TSearchRec;
begin
  Result := 0;
  if FindFirst('/proc/self/fd/*', faAnyFile or faSymLink, Entry) = 0 then
    repeat
      if (Entry.Name <> '.') and (Entry.Name <> '..') then Inc(Result);
    until FindNext(Entry) <> 0;
  FindClose(Entry);
end;

function FixturesDir: string;
begin
  Result := GetEnvironmentVariable('FIXTURES');
  if Result = '' then Result := ExtractFilePath(ExpandFileName({$I %FILE%})) + '../fixtures/';
  { FILE is relative to the folder fpc ran in }
  if not DirectoryExists(Result) then Result := ExpandFileName('tests/fixtures/');
end;

function TempDir(const Name: string): string;
begin
  Result := GetTempDir + 'fwinfra-' + Name + '-' + IntToStr(fpGetPid);
  ForceDirectories(Result);
end;

procedure Finish;
begin
  WriteLn(Total, ' checks, ', Failures, ' failure(s)');
  if Failures > 0 then ExitCode := 1;
end;

function NowNanos: Int64;
var
  Time: TTimeSpec;
begin
  clock_gettime(CLOCK_MONOTONIC, @Time);
  Result := Int64(Time.tv_sec) * 1000000000 + Time.tv_nsec;
end;

function NanosPer(Began, Count: Int64): Double;
begin
  Result := (NowNanos - Began) / Count;
end;

initialization
  InitCriticalSection(Lock);

finalization
  DoneCriticalSection(Lock);

end.
