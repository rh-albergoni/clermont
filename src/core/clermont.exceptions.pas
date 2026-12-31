{ Error handling: what goes to the log (Report) and what goes to the client (Render). }
unit Clermont.Exceptions;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Http;

type
  { False = already handled, do not write to the log }
  TReportFunc = function(E: Exception): Boolean;
  { nil = use the default response }
  TRenderFunc = function(E: Exception; Request: TRequest): TResponse;
  { turns an error from another library into a status and message. False = not mine }
  TConvertFunc = function(E: Exception; out Status: Integer; out Msg: string): Boolean;
  { extra data for the log line: 'order=5' }
  TContextFunc = function: string;
  TLogProc = procedure(const Level, Msg: string);

  { Configured at boot (App.WithExceptions); read-only after that }
  TExceptionHandler = class
  private
    FReports: array of record Cls: ExceptClass; Func: TReportFunc; end;
    FRenders: array of record Cls: ExceptClass; Func: TRenderFunc; end;
    FSilent: array of ExceptClass;
    FConverts: array of TConvertFunc;
    FContexts: array of TContextFunc;
    FDebug: Boolean;
    function ShouldReport(E: Exception): Boolean;
    function Convert(E: Exception; out Status: Integer; out Msg: string): Boolean;
    procedure AddTrace(Json: TJson; E: Exception);
  public
    constructor Create;
    { functions per error class; also apply to descendants. The last one registered wins }
    procedure Report(Cls: ExceptClass; Func: TReportFunc); overload;
    procedure Render(Cls: ExceptClass; Func: TRenderFunc);
    procedure DontReport(const List: array of ExceptClass);
    { goes back to logging something the framework ignores (e.g. EHttp) }
    procedure StopIgnoring(const List: array of ExceptClass);
    procedure Context(Func: TContextFunc);
    { used by modules (e.g. database: duplicate key = 409) }
    procedure ConvertUsing(Func: TConvertFunc);

    { writes to the log, when applicable }
    procedure Report(E: Exception); overload;
    { the same, for callers that cannot stop halfway: an error while logging goes to stderr }
    procedure SafeReport(E: Exception);
    { builds the response. Call it inside the except block }
    function RenderException(E: Exception; Request: TRequest): TResponse;
    { both }
    function Handle(E: Exception; Request: TRequest): TResponse;
    { APP_DEBUG: responses show the error class, file and line }
    property Debug: Boolean read FDebug write FDebug;
  end;

{ Code address -> file and line. Only works if the program has debug info (-gl) }
type
  TFrame = record
    Func, FileName: string;
    Line: Integer;
  end;
function Locate(Addr: CodePointer; out Frame: TFrame): Boolean;

function Exceptions: TExceptionHandler;
{ logs an error and moves on }
procedure Report(E: Exception);

var
  { log destination. Clermont.Log replaces it; the default is stderr }
  LogHook: TLogProc = nil;

implementation

var
  Handler: TExceptionHandler;
  TraceLock, StdErrLock: TRTLCriticalSection;

function Exceptions: TExceptionHandler;
begin
  Result := Handler;
end;

procedure Report(E: Exception);
begin
  Handler.Report(E);
end;

{ a single write per line: WriteLn sends it in pieces, and those of one thread would land in the middle of another's }
procedure WriteStdErr(const Text: string);
var
  Line: string;
begin
  Line := Text + LineEnding;
  EnterCriticalSection(StdErrLock);
  try
    FileWrite(StdErrorHandle, Line[1], Length(Line));
  finally
    LeaveCriticalSection(StdErrLock);
  end;
end;

procedure WriteLog(const Level, Msg: string);
begin
  if LogHook <> nil then LogHook(Level, Msg)
  else WriteStdErr(FormatDateTime('[yyyy-mm-dd hh:nn:ss] ', Now) + Level + ': ' + Msg);
end;

constructor TExceptionHandler.Create;
begin
  SetLength(FSilent, 1);
  FSilent[0] := EHttp;
end;

procedure TExceptionHandler.Report(Cls: ExceptClass; Func: TReportFunc);
begin
  SetLength(FReports, Length(FReports) + 1);
  FReports[High(FReports)].Cls := Cls;
  FReports[High(FReports)].Func := Func;
end;

procedure TExceptionHandler.Render(Cls: ExceptClass; Func: TRenderFunc);
begin
  SetLength(FRenders, Length(FRenders) + 1);
  FRenders[High(FRenders)].Cls := Cls;
  FRenders[High(FRenders)].Func := Func;
end;

procedure TExceptionHandler.DontReport(const List: array of ExceptClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do
  begin
    SetLength(FSilent, Length(FSilent) + 1);
    FSilent[High(FSilent)] := List[I];
  end;
end;

procedure TExceptionHandler.StopIgnoring(const List: array of ExceptClass);
var
  I, K: Integer;
begin
  for I := 0 to High(List) do
    for K := High(FSilent) downto 0 do
      if FSilent[K] = List[I] then Delete(FSilent, K, 1);
end;

procedure TExceptionHandler.Context(Func: TContextFunc);
begin
  SetLength(FContexts, Length(FContexts) + 1);
  FContexts[High(FContexts)] := Func;
end;

procedure TExceptionHandler.ConvertUsing(Func: TConvertFunc);
begin
  SetLength(FConverts, Length(FConverts) + 1);
  FConverts[High(FConverts)] := Func;
end;

function TExceptionHandler.ShouldReport(E: Exception): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FSilent) do
    if E is FSilent[I] then Exit(False);
  Result := True;
end;

function Locate(Addr: CodePointer; out Frame: TFrame): Boolean;
var
  Text: string;
  Position: Integer;
begin
  { reading the debug info uses global state }
  EnterCriticalSection(TraceLock);
  try
    Text := Trim(BackTraceStrFunc(Addr));
  finally
    LeaveCriticalSection(TraceLock);
  end;
  { "$00401234  FUNCTION,  line 10 of x.pas" }
  Frame.Func := '';
  Frame.FileName := '';
  Frame.Line := 0;
  Position := Pos(' line ', Text);
  Result := Position > 0;
  if not Result then Exit;
  Frame.Func := Trim(Copy(Text, Pos(' ', Text), Position - Pos(' ', Text)));
  if (Frame.Func <> '') and (Frame.Func[Length(Frame.Func)] = ',') then SetLength(Frame.Func, Length(Frame.Func) - 1);
  Text := Copy(Text, Position + 6, MaxInt);
  Position := Pos(' of ', Text);
  Frame.Line := StrToIntDef(Trim(Copy(Text, 1, Position - 1)), 0);
  Frame.FileName := Trim(Copy(Text, Position + 4, MaxInt));
end;

procedure TExceptionHandler.AddTrace(Json: TJson; E: Exception);
var
  Frames: PCodePointer;
  I, Count: Integer;
  Frame: TFrame;
  List: TJson;
begin
  Json.Put('exception', E.ClassName);
  { the address is only valid if E is the error being handled right now }
  if TObject(ExceptObject) <> E then Exit;
  Count := ExceptFrameCount;
  Frames := ExceptFrames;
  if Locate(ExceptAddr, Frame) then
  begin
    Json.Put('file', Frame.FileName);
    Json.Put('line', Frame.Line);
  end;
  List := TJson.New(jkArray);
  for I := 0 to Count - 1 do
    if Locate(Frames[I], Frame) then
      List.Add('', Obj(['file', Frame.FileName, 'line', Frame.Line]));
  if List.Count > 0 then Json.Add('trace', List);
end;

procedure TExceptionHandler.Report(E: Exception);
var
  I: Integer;
  Text, Extra: string;
  Request: TRequest;
  Frame: TFrame;
begin
  if not ShouldReport(E) then Exit;
  for I := High(FReports) downto 0 do
    if E is FReports[I].Cls then
      if not FReports[I].Func(E) then Exit;
  Text := E.ClassName + ': ' + E.Message;
  if TObject(ExceptObject) = E then
    if Locate(ExceptAddr, Frame) then Text := Text + ' at ' + Frame.FileName + ':' + IntToStr(Frame.Line);
  Request := CurrentRequest;
  { without the query string: it may carry signatures and tokens }
  if Request <> nil then Text := Text + ' [' + Request.Method + ' ' + Request.Path + ']';
  for I := 0 to High(FContexts) do
  begin
    Extra := FContexts[I]();
    if Extra <> '' then Text := Text + ' ' + Extra;
  end;
  { one line per record: a message with a line break must not forge another }
  Text := StringReplace(Text, #13, ' ', [rfReplaceAll]);
  Text := StringReplace(Text, #10, ' ', [rfReplaceAll]);
  WriteLog('error', Text);
end;

procedure TExceptionHandler.SafeReport(E: Exception);
begin
  try
    Report(E);
  except
    on Failure: Exception do
      WriteStdErr('Error while logging ' + E.ClassName + ' (' + E.Message + '): ' + Failure.ClassName + ': ' + Failure.Message);
  end;
end;

function TExceptionHandler.Convert(E: Exception; out Status: Integer; out Msg: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FConverts) do
    if FConverts[I](E, Status, Msg) then Exit(True);
  Result := False;
end;

function TExceptionHandler.RenderException(E: Exception; Request: TRequest): TResponse;
var
  I, Status: Integer;
  Msg, Line, Rest: string;
  Instance: TJson;
begin
  for I := High(FRenders) downto 0 do
    if E is FRenders[I].Cls then
    begin
      Result := FRenders[I].Func(E, Request);
      if Result <> nil then Exit;
    end;

  if E is EValidation then
    Exit(Response.JsonText('{"message":' + JsonString(E.Message) + ',"errors":' + EValidation(E).ErrorsJson + '}',
      EValidation(E).Status));

  Rest := '';
  if E is EHttp then
  begin
    Status := EHttp(E).Status;
    Msg := E.Message;
    if Msg = '' then Msg := StatusMessage(Status);
    Rest := EHttp(E).Headers;
  end
  else if not Convert(E, Status, Msg) then
  begin
    Status := 500;
    if FDebug then Msg := E.Message else Msg := StatusMessage(500);
  end;

  if not FDebug or ((E is EHttp) and EHttp(E).HideTrace) then
    Result := Response.JsonText('{"message":' + JsonString(Msg) + '}', Status)
  else
  begin
    Instance := Obj(['message', Msg]);
    AddTrace(Instance, E);
    Result := Response.Json(Instance, Status);
  end;
  { EHttp.Headers: one "Name: value" per line }
  while Rest <> '' do
  begin
    I := Pos(#13#10, Rest);
    if I = 0 then I := Length(Rest) + 1;
    Line := Copy(Rest, 1, I - 1);
    Rest := Copy(Rest, I + 2, MaxInt);
    I := Pos(':', Line);
    if I > 1 then Result.Header(Copy(Line, 1, I - 1), Trim(Copy(Line, I + 1, MaxInt)));
  end;
end;

function TExceptionHandler.Handle(E: Exception; Request: TRequest): TResponse;
var
  Status: Integer;
  Msg: string;
begin
  { an error with its own status (e.g. duplicate key in the database) is the fault of the request, not the server }
  if (E is EHttp) or not Convert(E, Status, Msg) or (Status >= 500) then
    SafeReport(E); { a failure to write the log must not block the response }
  try
    Result := RenderException(E, Request);
  except
    on Failure: Exception do
    begin
      WriteLog('error', 'Error while building the error response: ' + Failure.ClassName + ': ' + Failure.Message);
      Result := Response.JsonText('{"message":' + JsonString(StatusMessage(500)) + '}', 500);
    end;
  end;
end;

initialization
  InitCriticalSection(TraceLock);
  InitCriticalSection(StdErrLock);
  Handler := TExceptionHandler.Create;

finalization
  Handler.Free;
  DoneCriticalSection(TraceLock);
  DoneCriticalSection(StdErrLock);

end.
