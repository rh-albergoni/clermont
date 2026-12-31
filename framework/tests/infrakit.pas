{ Support for the infrastructure tests: Ok, Same, Raises, threads and helper processes }
unit InfraKit;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Process, Clermont.Scope;

type
  TProc = procedure;
  TWorkProc = procedure(Index: Integer);

procedure Ok(C: Boolean; const Name: string);
procedure Same(const Got, Expected, Name: string);
procedure SameInt(Got, Expected: Int64; const Name: string);
{ the exception must be of the given class; Part = piece of the message }
procedure Raises(P: TProc; C: ExceptClass; const Name: string; const Part: string = '');
{ runs P(0..N-1) in threads, each with its own scope; False if any failed }
function InThreads(N: Integer; P: TWorkProc): Boolean;
{ output of the command; '' if it fails }
function Capture(const Exe: string; const Args: array of string): string;
function Spawn(const Exe: string; const Args: array of string): TProcess;
procedure Stop(var P: TProcess);
{ waits for the port to accept connections }
function WaitPort(Port: Word; TimeoutMs: Integer = 5000): Boolean;
{ descriptors this process has open }
function OpenFiles: Integer;
function SupportDir: string;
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

procedure Ok(C: Boolean; const Name: string);
begin
  EnterCriticalSection(Lock);
  Inc(Total);
  if C then WriteLn('ok    ', Name)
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

procedure Raises(P: TProc; C: ExceptClass; const Name, Part: string);
begin
  try
    P();
    Ok(False, Name + ' | did not raise an exception');
  except
    on E: Exception do
      Ok((E is C) and ((Part = '') or (Pos(Part, E.Message) > 0)), Name + ' (' + E.ClassName + ': ' + E.Message + ')');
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

function InThreads(N: Integer; P: TWorkProc): Boolean;
var
  T: array of TWork;
  I: Integer;
begin
  Result := True;
  T := nil;
  SetLength(T, N);
  for I := 0 to N - 1 do
  begin
    T[I] := TWork.Create(True);
    T[I].Proc := P;
    T[I].Index := I;
  end;
  for I := 0 to N - 1 do T[I].Start;
  for I := 0 to N - 1 do
  begin
    T[I].WaitFor;
    if T[I].Error <> '' then
    begin
      WriteLn('  thread ', I, ': ', T[I].Error);
      Result := False;
    end;
    T[I].Free;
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

procedure Stop(var P: TProcess);
begin
  if P = nil then Exit;
  if P.Running then
  begin
    fpKill(P.ProcessID, SIGTERM);
    P.WaitOnExit(3000);
    if P.Running then P.Terminate(1);
  end;
  FreeAndNil(P);
end;

function WaitPort(Port: Word; TimeoutMs: Integer): Boolean;
var
  S: cint;
  A: TInetSockAddr;
  Limit: QWord;
begin
  Limit := GetTickCount64 + QWord(TimeoutMs);
  repeat
    S := fpSocket(AF_INET, SOCK_STREAM, 0);
    A.sin_family := AF_INET;
    A.sin_port := htons(Port);
    A.sin_addr := StrToNetAddr('127.0.0.1');
    Result := fpConnect(S, @A, SizeOf(A)) = 0;
    fpClose(S);
    if Result then Exit;
    Sleep(30);
  until GetTickCount64 > Limit;
end;

function OpenFiles: Integer;
var
  R: TSearchRec;
begin
  Result := 0;
  if FindFirst('/proc/self/fd/*', faAnyFile or faSymLink, R) = 0 then
    repeat
      if (R.Name <> '.') and (R.Name <> '..') then Inc(Result);
    until FindNext(R) <> 0;
  FindClose(R);
end;

function SupportDir: string;
begin
  Result := GetEnvironmentVariable('SUPPORT');
  if Result = '' then Result := ExtractFilePath(ExpandFileName({$I %FILE%})) + 'support/';
  { FILE is relative to the folder fpc ran in }
  if not DirectoryExists(Result) then Result := ExpandFileName('framework/tests/support/');
  if not DirectoryExists(Result) then Result := ExpandFileName('tests/support/');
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
  T: TTimeSpec;
begin
  clock_gettime(CLOCK_MONOTONIC, @T);
  Result := Int64(T.tv_sec) * 1000000000 + T.tv_nsec;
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
