{ Built-in middleware. Those with nothing configured are removed from the pipeline at boot (Enabled). }
unit Clermont.Middleware;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, mormot.core.base, mormot.crypt.core,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Lang, Clermont.Http, Clermont.Routing;

type
  { X-Forwarded-* only counts when the connection comes from a trusted proxy (config app.trusted_proxies) }
  TTrustProxies = class(TBeforeMiddleware)
  public
    class function Enabled(const Params: TStringArray): Boolean; override;
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  { config cors.* }
  THandleCors = class(TBeforeMiddleware)
  public
    class function Enabled(const Params: TStringArray): Boolean; override;
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  { 503 while storage/framework/down exists (down and up commands) }
  TPreventRequestsDuringMaintenance = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  { 413. Without an argument it uses server.max_body; on the route: 'max.body:1048576' }
  TValidatePostSize = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  TTrimStrings = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  TConvertEmptyStringsToNull = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  { finds the models in the URL; the next middleware already finds them in Request.BoundModel }
  TSubstituteBindings = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  { 'force.json': WantsJson and ExpectsJson always true }
  TForceJson = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  { 'request.id': reuses or creates X-Request-Id, in Request.Attribute('request_id') and in the response }
  TRequestId = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  { 'security.headers' }
  TSecurityHeaders = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  { 'signed': 403 if the URL was not signed by Url.SignedRoute. Arguments: parameters to ignore }
  TValidateSignature = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  { 'locale': locale from Accept-Language, if it is available; otherwise, the app one. Sets Content-Language }
  TSetLocale = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  { 'cache.headers:public;max_age=60;etag' }
  TSetCacheHeaders = class(TMiddleware)
  public
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
  end;

{ reads the config and registers aliases, global middleware and the api group. Called at boot, before WithMiddleware }
procedure RegisterDefaultMiddleware;
procedure ConfigureMiddleware;
{ file that turns maintenance mode on }
function MaintenanceFile: string;
{ reads the file again now, without waiting for the interval (tests) }
procedure RefreshMaintenance;

implementation

type
  { config cors.*, read once }
  TCors = record
    Paths, Methods, Origins, Patterns, Headers: TStringArray;
    AllOrigins, AllMethods, AllHeaders, Credentials: Boolean;
    MethodList, HeaderList, Exposed, MaxAge, Fixed: string;
  end;

  TDown = record
    Active: Boolean;
    Status: Integer;
    Retry, Refresh, Secret, Message: string;
    Except_: TStringArray;
  end;

var
  Cors: TCors;
  MaxBody: Int64 = 2 * 1024 * 1024;
  Down: TDown;
  DownLock: TRTLCriticalSection;
  DownActive: LongInt = 0;
  DownChecked: Int64 = 0;
  DownPath: string;

{ ---------- TTrustProxies ---------- }

class function TTrustProxies.Enabled(const Params: TStringArray): Boolean;
begin
  Result := HasTrustedProxies;
end;

class function TTrustProxies.Before(Request: TRequest; const Params: TStringArray): TResponse;
begin
  Request.FromTrustedProxy := IsTrustedProxy(Request.RemoteIp);
  Result := nil;
end;

{ ---------- CORS ---------- }

function Has(const List: TStringArray; const Text: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(List) do
    if CompareText(List[I], Text) = 0 then Exit(True);
  Result := False;
end;

function OriginAllowed(const Origin: string): Boolean;
var
  I: Integer;
begin
  if Origin = '' then Exit(False);
  if Cors.AllOrigins or Has(Cors.Origins, Origin) then Exit(True);
  for I := 0 to High(Cors.Patterns) do
    if Clermont.Http.MatchesPattern(LowerCase(Cors.Patterns[I]), LowerCase(Origin)) then Exit(True);
  Result := False;
end;

{ value sent by the client that goes back in the response: only what fits in a header name or origin }
function Echoable(const Text: string): Boolean;
var
  Character: Char;
begin
  for Character in Text do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_', '.', ',', ' ', ':', '/', '[', ']']) then Exit(False);
  Result := (Text <> '') and (Length(Text) <= 2000);
end;

class function THandleCors.Enabled(const Params: TStringArray): Boolean;
begin
  Result := Length(Cors.Paths) > 0;
end;

class function THandleCors.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  Origin, Path, Wanted: string;
  I: Integer;
  Hit, Allowed: Boolean;
begin
  Result := nil;
  Hit := False;
  Path := Request.Path;
  for I := 0 to High(Cors.Paths) do
    if Clermont.Http.MatchesPattern(Cors.Paths[I], Path) then
    begin
      Hit := True;
      Break;
    end;
  if not Hit then Exit;

  if Cors.Fixed <> '' then
  begin
    Request.AddRawResponseHeaders(Cors.Fixed);
    Allowed := True;
  end
  else
  begin
    { the response depends on the origin: caches need to know }
    Request.AddRawResponseHeaders('Vary: Origin');
    Origin := Request.Header('Origin');
    Allowed := OriginAllowed(Origin) and Echoable(Origin);
    if Allowed then
    begin
      Request.AddResponseHeader('Access-Control-Allow-Origin', Origin);
      if Cors.Credentials then Request.AddRawResponseHeaders('Access-Control-Allow-Credentials: true');
    end;
  end;

  Wanted := '';
  if Request.Verb = vOptions then Wanted := Request.Header('Access-Control-Request-Method');
  if Wanted = '' then
  begin
    if Allowed and (Cors.Exposed <> '') then Request.AddResponseHeader('Access-Control-Expose-Headers', Cors.Exposed);
    Exit;
  end;

  { preflight: answered here, without reaching the route }
  Result := Response.NoContent;
  if not Allowed then Exit;
  if not Cors.AllMethods then Result.Header('Access-Control-Allow-Methods', Cors.MethodList)
  else if Echoable(Wanted) then
  begin
    Result.Header('Access-Control-Allow-Methods', UpperCase(Wanted));
    Result.Header('Vary', 'Access-Control-Request-Method', False);
  end;
  Wanted := Request.Header('Access-Control-Request-Headers');
  if not Cors.AllHeaders then Result.Header('Access-Control-Allow-Headers', Cors.HeaderList)
  else if Echoable(Wanted) then
  begin
    Result.Header('Access-Control-Allow-Headers', Wanted);
    Result.Header('Vary', 'Access-Control-Request-Headers', False);
  end;
  if Cors.MaxAge <> '' then Result.Header('Access-Control-Max-Age', Cors.MaxAge);
end;

{ ---------- maintenance ---------- }

function MaintenanceFile: string;
begin
  Result := StoragePath('framework/down');
end;

procedure ReadDown;
var
  Func: TextFile;
  Text, Line: string;
  Json, Retry, Child: TJson;
  Status: TDown;
begin
  Status := Default(TDown);
  if FileExists(DownPath) then
  begin
    Status.Active := True;
    Status.Status := 503;
    Text := '';
    {$push}{$I-}
    AssignFile(Func, DownPath);
    Reset(Func);
    if IOResult = 0 then
    begin
      while not Eof(Func) do
      begin
        ReadLn(Func, Line);
        Text := Text + Line;
      end;
      CloseFile(Func);
    end;
    if IOResult <> 0 then Text := '';
    {$pop}
    BeginScope;
    try
      try
        Json := ParseJson(Text);
        Retry := Json.Get('retry');
        if (Retry <> nil) and (Retry.Kind = jkNumber) then Status.Retry := Retry.AsString;
        Retry := Json.Get('refresh');
        if (Retry <> nil) and (Retry.Kind = jkNumber) then Status.Refresh := Retry.AsString;
        Retry := Json.Get('secret');
        if (Retry <> nil) and (Retry.Kind = jkString) then Status.Secret := Retry.AsString;
        Retry := Json.Get('status');
        if Retry <> nil then Status.Status := StrToIntDef(Retry.AsString, 503);
        Retry := Json.Get('except');
        if Retry <> nil then
        begin
          Child := Retry.First;
          while Child <> nil do
          begin
            SetLength(Status.Except_, Length(Status.Except_) + 1);
            Status.Except_[High(Status.Except_)] := Child.AsString;
            Child := Child.Next;
          end;
        end;
      except
        { empty or broken file: stays in maintenance mode, with the defaults }
        on EJson do;
      end;
    finally
      EndScope;
    end;
    if (Status.Status < 400) or (Status.Status > 599) then Status.Status := 503;
  end;
  EnterCriticalSection(DownLock);
  Down := Status;
  LeaveCriticalSection(DownLock);
  InterlockedExchange(DownActive, Ord(Status.Active));
end;

procedure RefreshMaintenance;
begin
  DownPath := MaintenanceFile;
  ReadDown;
  DownChecked := GetTickCount64;
end;

class function TPreventRequestsDuringMaintenance.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  Tick, Last: Int64;
  Status: TDown;
  I: Integer;
begin
  Result := nil;
  { checks the disk at most once per second }
  Tick := GetTickCount64;
  Last := DownChecked;
  if (Tick - Last >= 1000) and (InterlockedCompareExchange64(DownChecked, Tick, Last) = Last) then ReadDown;
  if DownActive = 0 then Exit;

  EnterCriticalSection(DownLock);
  Status := Down;
  LeaveCriticalSection(DownLock);
  if not Status.Active then Exit;
  for I := 0 to High(Status.Except_) do
    if Request.IsPath(Status.Except_[I]) then Exit;
  if (Status.Secret <> '') and SafeEquals(Request.Header('X-Maintenance-Secret'), Status.Secret) then Exit;
  Result := Response.Json(['message', StatusMessage(503)], Status.Status);
  if Status.Retry <> '' then Result.Header('Retry-After', Status.Retry);
  if Status.Refresh <> '' then Result.Header('Refresh', Status.Refresh);
end;

{ ---------- input ---------- }

class function TValidatePostSize.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  Limit: Int64;
begin
  Limit := MaxBody;
  if Length(Params) > 0 then Limit := StrToInt64(Params[0]);
  if (Limit > 0) and (Length(Request.Content) > Limit) then Abort(413);
  Result := nil;
end;

class function TTrimStrings.Before(Request: TRequest; const Params: TStringArray): TResponse;
begin
  Request.CleanInput(True, False);
  Result := nil;
end;

class function TConvertEmptyStringsToNull.Before(Request: TRequest; const Params: TStringArray): TResponse;
begin
  Request.CleanInput(False, True);
  Result := nil;
end;

class function TSubstituteBindings.Before(Request: TRequest; const Params: TStringArray): TResponse;
begin
  Result := nil;
  if Request.CurrentRoute is TRoute then Result := TRoute(Request.CurrentRoute).SubstituteBindings(Request);
end;

class function TForceJson.Before(Request: TRequest; const Params: TStringArray): TResponse;
begin
  Request.ForceJson;
  Result := nil;
end;

{ ---------- response ---------- }

class function TRequestId.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  Id: string;
  Character: Char;
  Hash: THash128;
  Good: Boolean;
begin
  Id := Request.Header('X-Request-Id');
  Good := (Id <> '') and (Length(Id) <= 128);
  for Character in Id do
    if not (Character in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.']) then Good := False;
  if not Good then
  begin
    Random128(@Hash);
    Id := '';
    SetLength(Id, 32);
    BinToHex(PChar(@Hash), PChar(Id), 16);
    Id := LowerCase(Id);
  end;
  Request.SetAttribute('request_id', Id);
  Request.AddResponseHeader('X-Request-Id', Id);
  Result := nil;
end;

class function TSecurityHeaders.Before(Request: TRequest; const Params: TStringArray): TResponse;
begin
  Request.AddRawResponseHeaders('X-Content-Type-Options: nosniff'#13#10'X-Frame-Options: DENY'#13#10 +
    'Referrer-Policy: no-referrer'#13#10'Content-Security-Policy: default-src ''none''; frame-ancestors ''none''');
  if Request.IsSecure then
    Request.AddRawResponseHeaders('Strict-Transport-Security: max-age=31536000; includeSubDomains');
  Result := nil;
end;

class function TValidateSignature.Before(Request: TRequest; const Params: TStringArray): TResponse;
begin
  if not Url.HasValidSignature(Request, Params) then
    Abort(403, Trans('http.invalid_signature'));
  Result := nil;
end;

class function TSetLocale.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  Wanted: string;
begin
  Wanted := Lang.Preferred(Request.Header('Accept-Language'));
  { valid until the end of the request scope }
  if Wanted <> '' then Lang.SetLocale(Wanted);
  Request.AddRawResponseHeaders('Vary: Accept-Language');
  Request.AddResponseHeader('Content-Language', StringReplace(Lang.Locale, '_', '-', [rfReplaceAll]));
  Result := nil;
end;

function TSetCacheHeaders.Handle(Request: TRequest; Next: TNext): TResponse;
var
  Options, Item, Control, Tag, Given: string;
  I, Position: Integer;
  WantTag, Same: Boolean;
begin
  Result := Next(Request);
  if not (Request.Verb in [vGet, vHead]) or (Result.Status <> 200) or (Result.FilePath <> '') or Result.IsStream then Exit;
  Control := '';
  Tag := '';
  WantTag := False;
  for I := 0 to High(Args) do
  begin
    Options := Args[I];
    while Options <> '' do
    begin
      Position := Pos(';', Options);
      if Position = 0 then Position := Length(Options) + 1;
      Item := StringReplace(Trim(Copy(Options, 1, Position - 1)), '_', '-', [rfReplaceAll]);
      Options := Copy(Options, Position + 1, MaxInt);
      if Item = 'etag' then WantTag := True
      else if Copy(Item, 1, 5) = 'etag=' then Tag := '"' + Copy(Item, 6, MaxInt) + '"'
      else if Item <> '' then
      begin
        if Control <> '' then Control := Control + ', ';
        Control := Control + Item;
      end;
    end;
  end;
  if Control <> '' then Result.Header('Cache-Control', Control);
  if WantTag then Tag := '"' + string(Md5(RawByteString(Result.Content))) + '"';
  if Tag = '' then Exit;
  Result.Header('ETag', Tag);
  Given := Request.Header('If-None-Match');
  Same := Trim(Given) = '*';
  while (Given <> '') and not Same do
  begin
    Position := Pos(',', Given);
    if Position = 0 then Position := Length(Given) + 1;
    Item := Trim(Copy(Given, 1, Position - 1));
    if Copy(Item, 1, 2) = 'W/' then System.Delete(Item, 1, 2);
    Same := Item = Tag;
    Given := Copy(Given, Position + 1, MaxInt);
  end;
  if Same then Result.NoContent(304);
end;

{ ---------- registration ---------- }

procedure RegisterDefaultMiddleware;
var
  Config: TMiddlewareConfig;
begin
  Config := Middlewares;
  if Config.Find('signed') <> nil then Exit;
  Config.Alias('signed', TValidateSignature);
  Config.Alias('cache.headers', TSetCacheHeaders);
  Config.Alias('bindings', TSubstituteBindings);
  Config.Alias('force.json', TForceJson);
  Config.Alias('request.id', TRequestId);
  Config.Alias('security.headers', TSecurityHeaders);
  Config.Alias('locale', TSetLocale);
  Config.Alias('max.body', TValidatePostSize);
  Config.Append(TTrustProxies);
  Config.Append(THandleCors);
  Config.Append(TPreventRequestsDuringMaintenance);
  Config.Append(TValidatePostSize);
  Config.Append(TTrimStrings);
  Config.Append(TConvertEmptyStringsToNull);
  Config.PrependToGroup('api', [TMiddlewareConfig.Spec(TSubstituteBindings, [])]);
  Config.AppendToPriorityList(TSubstituteBindings);
end;

procedure ConfigureMiddleware;
var
  Items: TStringArray;
begin
  Items := ConfigList('app.trusted_proxies');
  if Length(Items) > 0 then SetTrustedProxies(Items);
  MaxBody := ConfigInt('server.max_body', 2 * 1024 * 1024);

  Cors := Default(TCors);
  Cors.Paths := ConfigList('cors.paths');
  Cors.Origins := ConfigList('cors.allowed_origins');
  Cors.Patterns := ConfigList('cors.allowed_origins_patterns');
  Cors.Methods := ConfigList('cors.allowed_methods');
  Cors.Headers := ConfigList('cors.allowed_headers');
  Cors.AllOrigins := Has(Cors.Origins, '*');
  Cors.AllMethods := Has(Cors.Methods, '*');
  Cors.AllHeaders := Has(Cors.Headers, '*');
  Cors.Credentials := ConfigBool('cors.supports_credentials');
  Cors.MethodList := UpperCase(StringReplace(Config('cors.allowed_methods'), ',', ', ', [rfReplaceAll]));
  Cors.HeaderList := StringReplace(Config('cors.allowed_headers'), ',', ', ', [rfReplaceAll]);
  Cors.Exposed := StringReplace(Config('cors.exposed_headers'), ',', ', ', [rfReplaceAll]);
  Cors.MaxAge := Config('cors.max_age');
  if Cors.MaxAge = '0' then Cors.MaxAge := '';
  { any origin and no credentials: the response is always the same }
  if Cors.AllOrigins and not Cors.Credentials then Cors.Fixed := 'Access-Control-Allow-Origin: *';
  RefreshMaintenance;
end;

initialization
  InitCriticalSection(DownLock);

finalization
  DoneCriticalSection(DownLock);
  Finalize(Cors);
  Finalize(Down);

end.
