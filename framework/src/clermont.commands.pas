{ App commands: serve, route:list, about, config:show (and those in Clermont.Commands.Local).
  Just add this unit to the program. }
unit Clermont.Commands;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Http, Clermont.Routing, Clermont.Middleware, Clermont.Console,
  Clermont.Commands.Local, Clermont.App;

type
  TServeCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TRouteListCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TAboutCommand = class(TCommand)
  private
    procedure Item(const Name, Value: string);
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TConfigShowCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

implementation

{ ---- serve ---- }

function TServeCommand.Signature: string;
begin
  Result := 'serve {--host= : Address (default: SERVER_HOST or 127.0.0.1)} {--port= : Port (default: SERVER_PORT or 8000)}' +
    ' {--threads= : Requests at the same time}';
end;

function TServeCommand.Description: string;
begin
  Result := 'Start the HTTP server';
end;

function TServeCommand.Handle: Integer;
var
  Host: string;
  Port: Int64;
begin
  Host := Option('host');
  if Host = '' then Host := Config('server.host', '127.0.0.1');
  Port := OptionInt('port', ConfigInt('server.port', 8000));
  if (Port < 1) or (Port > 65535) then Fail('Invalid port: ' + IntToStr(Port));
  Result := App.Serve(Host, Port, OptionInt('threads'));
end;

{ ---- route:list ---- }

function TRouteListCommand.Signature: string;
begin
  Result := 'route:list {--json : Output as JSON} {--path= : Only URLs that contain the text} {--except-path= : Leave out URLs that contain the text}' +
    ' {--method= : Only one verb} {--name= : Only names that contain the text} {--v|verbose : Show the middleware}';
end;

function TRouteListCommand.Description: string;
begin
  Result := 'List the routes';
end;

function Join(const A: TStringArray; const Sep: string): string;
var
  S: string;
begin
  Result := '';
  for S in A do
  begin
    if Result <> '' then Result := Result + Sep;
    Result := Result + S;
  end;
end;

function TRouteListCommand.Handle: Integer;
var
  I, W, Shown: Integer;
  R: TRoute;
  V: TVerb;
  Path, Verbs, Text, S: string;
  L, M: TJson;
  Kept: array of TRoute;
begin
  Kept := nil;
  W := 0;
  for I := 0 to Route.Count - 1 do
  begin
    R := Route.RouteAt(I);
    if R.Removed then Continue;
    Path := '/' + R.RoutePath;
    if (Option('path') <> '') and (Pos(Option('path'), Path) = 0) then Continue;
    if (Option('except-path') <> '') and (Pos(Option('except-path'), Path) > 0) then Continue;
    if (Option('name') <> '') and (Pos(Option('name'), R.RouteName) = 0) then Continue;
    if Option('method') <> '' then
    begin
      if not ParseVerb(UpperCase(Option('method')), V) then Fail('Unknown verb: ' + Option('method'));
      if not (V in R.Verbs) then Continue;
    end;
    SetLength(Kept, Length(Kept) + 1);
    Kept[High(Kept)] := R;
    if Length(Path) > W then W := Length(Path);
  end;

  if HasOption('json') then
  begin
    L := TJson.New(jkArray);
    for R in Kept do
    begin
      M := TJson.New(jkArray);
      for S in R.StepNames do M.Add('', TJson.New(jkString, S));
      L.Add('', Obj(['domain', R.DomainPattern, 'method', StringReplace(VerbList(R.Verbs), ', ', '|', [rfReplaceAll]),
        'uri', R.RoutePath, 'name', R.RouteName, 'action', R.ActionName, 'middleware', M]));
    end;
    Line(ObjectToJson(L));
    Exit(0);
  end;

  Shown := Length(Kept);
  if Shown = 0 then
  begin
    Warn('No routes found.');
    Exit(0);
  end;
  for R in Kept do
  begin
    Verbs := StringReplace(VerbList(R.Verbs), ', ', '|', [rfReplaceAll]);
    if Pos('QUERY', Verbs) > 0 then Verbs := 'ANY';
    Path := '/' + R.RoutePath;
    if R.DomainPattern <> '' then Path := R.DomainPattern + Path;
    Text := Verbs + StringOfChar(' ', 11 - Length(Verbs)) + Path + ' ' + StringOfChar('.', W - Length(Path) + 3) + ' ';
    if R.RouteName <> '' then Text := Text + R.RouteName + ' > ';
    Line('  ' + Text + R.ActionName);
    if HasOption('verbose') then
      for S in R.StepNames do Comment('             ' + S);
  end;
  NewLine;
  Info('  ' + IntToStr(Shown) + ' route(s)');
  Result := 0;
end;

{ ---- about ---- }

function TAboutCommand.Signature: string;
begin
  Result := 'about';
end;

function TAboutCommand.Description: string;
begin
  Result := 'Show versions, environment and drivers in use';
end;

procedure TAboutCommand.Item(const Name, Value: string);
var
  S: string;
begin
  S := Value;
  if S = '' then S := '-';
  Line('  ' + Name + ' ' + StringOfChar('.', 40 - Length(Name) - Length(S)) + ' ' + S);
end;

function TAboutCommand.Handle: Integer;
const
  YesNo: array[Boolean] of string = ('no', 'yes');
begin
  Info('Environment');
  Item('Name', Config('app.name'));
  Item('Clermont', FrameworkVersion);
  Item('Free Pascal', {$I %FPCVERSION%});
  Item('Compiled on', {$I %DATE%} + ' ' + {$I %TIME%});
  Item('Environment', App.Environment);
  Item('Debug', YesNo[ConfigBool('app.debug')]);
  Item('URL', Config('app.url'));
  Item('Maintenance', YesNo[FileExists(MaintenanceFile)]);
  Item('Folder', BasePath);
  NewLine;
  Info('Drivers');
  Item('Database', Config('database.default'));
  Item('Cache', Config('cache.default'));
  Item('Queue', Config('queue.default'));
  Item('Log', Config('logging.default'));
  Item('E-mail', Config('mail.default'));
  NewLine;
  Info('Server');
  Item('Address', Config('server.host', '127.0.0.1') + ':' + Config('server.port', '8000'));
  Item('Threads', Config('server.threads', '16'));
  Item('Routes', IntToStr(Route.Count));
  Result := 0;
end;

{ ---- config:show ---- }

function TConfigShowCommand.Signature: string;
begin
  Result := 'config:show {config? : File or key, e.g. app or database.connections}';
end;

function TConfigShowCommand.Description: string;
begin
  Result := 'Show the configuration in use (secrets are masked)';
end;

function IsSecret(const Key: string): Boolean;
var
  Last: string;
begin
  Last := LowerCase(Copy(Key, LastDelimiter('.', Key) + 1, MaxInt));
  Result := (Pos('password', Last) > 0) or (Pos('secret', Last) > 0) or (Pos('token', Last) > 0) or
    (Pos('key', Last) > 0) or (Last = 'dsn') or (Pos('url', Last) > 0) and (Pos('@', Config(Key)) > 0);
end;

function TConfigShowCommand.Handle: Integer;
var
  Key, Value, Wanted: string;
  Keys: TStringArray;
  W: Integer;
begin
  Wanted := Argument('config');
  Keys := Config.Keys(Wanted);
  W := 0;
  Result := 1;
  for Key in Keys do
    if Length(Key) > W then W := Length(Key);
  for Key in Keys do
  begin
    { 'app' must not bring in 'apple.x' }
    if (Wanted <> '') and (Key <> Wanted) and (Copy(Key, 1, Length(Wanted) + 1) <> Wanted + '.') then Continue;
    Value := Config(Key);
    if (Value <> '') and IsSecret(Key) then Value := '********';
    Line('  ' + Key + ' ' + StringOfChar('.', W - Length(Key) + 3) + ' ' + Value);
    Result := 0;
  end;
  if Result <> 0 then Error('No configuration named ' + Wanted);
end;

initialization
  RegisterLocalCommands;
  Cli.Add([TServeCommand, TRouteListCommand, TAboutCommand, TConfigShowCommand]);

end.
