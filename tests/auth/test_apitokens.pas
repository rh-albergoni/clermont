{ Personal tokens: format, abilities, expiry, revocation, last_used_at, ActingAs, pruning and attacks.
  Uses port 18402. "test_apitokens bench" measures the cost of the middleware. }
program test_apitokens;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Db, Clermont.Db.Driver, Clermont.Orm, Clermont.Console, Clermont.Http, Clermont.Routing,
  Clermont.HttpClient, Clermont.App, Clermont.Auth, Clermont.Auth.Core, Clermont.ApiTokens, authkit;

type
  TC = class(TController)
  public
    function Me(ARequest: TRequest): TObject;
    function Can(ARequest: TRequest): TObject;
    function LogOut(ARequest: TRequest): TObject;
    function Nothing(ARequest: TRequest): TObject;
  end;

  TLoad = class(TThread)
  public
    Tokens, Emails: array of string;
    Seed, Wrong: Integer;
    procedure Execute; override;
  end;

function TC.Me(ARequest: TRequest): TObject;
begin
  Result := ARequest.User;
end;

function TC.Can(ARequest: TRequest): TObject;
var
  User: TUser;
begin
  User := ARequest.User<TUser>;
  Result := Obj(['read', User.TokenCan('orders:read'), 'delete', User.TokenCan('orders:delete'), 'cant', User.TokenCant('orders:delete'),
    'name', User.CurrentAccessToken.Name]);
end;

function TC.LogOut(ARequest: TRequest): TObject;
begin
  ARequest.User.CurrentAccessToken.Delete;
  Result := nil;
end;

function TC.Nothing(ARequest: TRequest): TObject;
begin
  Result := nil;
end;

procedure TLoad.Execute;
var
  I, Size: Integer;
  Response: TClientResponse;
begin
  for I := 1 to 60 do
  begin
    BeginScope;
    try
      Size := (I * 7 + Seed) mod Length(Tokens);
      Response := Http.WithToken(Tokens[Size]).Timeout(20).Get('http://127.0.0.1:18402/api/me');
      if (Response.Status <> 200) or (Response.Value('email') <> Emails[Size]) then Inc(Wrong);
      { secret of one with the id of another }
      Response := Http.WithToken(Copy(Tokens[Size], 1, Pos('|', Tokens[Size])) + Copy(Tokens[(Size + 1) mod Length(Tokens)], Pos('|', Tokens[(Size + 1) mod Length(Tokens)]) + 1, 999))
        .Timeout(20).Get('http://127.0.0.1:18402/api/me');
      if Response.Status <> 401 then Inc(Wrong);
    except
      on E: Exception do Inc(Wrong);
    end;
    EndScope;
  end;
  ReleaseThreadScope;
end;

function Refuse(Token: TPersonalAccessToken; Valid: Boolean): Boolean;
begin
  Result := Valid and (Token.Name <> 'paused');
end;

function FromElsewhere(Request: TRequest): string;
begin
  Result := Request.Header('X-Token');
end;

procedure Routes;
var
  Value: TC;
begin
  Value := Route.Controller<TC>;
  Route.Get('/me', Value.Me).Middleware('auth:tokens');
  Route.Get('/api', Value.Me).Middleware('auth:api');
  Route.Get('/can', Value.Can).Middleware('auth:tokens');
  Route.Post('/logOut', Value.LogOut).Middleware('auth:tokens');
  Route.Get('/all', Value.Nothing).Middleware(['auth:tokens', 'abilities:orders:read,orders:create']);
  Route.Get('/some', Value.Nothing).Middleware(['auth:tokens', 'ability:orders:read,orders:create']);
  Route.Get('/noauth', Value.Nothing).Middleware('abilities:orders:read');
  Route.Get('/open', Value.Nothing);
end;

function Status(const Url, Token: string): Integer;
begin
  Result := Ask('GET', '/api/' + Url, Token).Status;
end;

function LastUse(Id: Int64): string;
begin
  Result := Db.Scalar('SELECT IFNULL(last_used_at, '''') FROM personal_access_tokens WHERE id = ?', DbParams([Id])).AsText;
end;

procedure CheckFormat;
var
  Anna: TUser;
  AccessToken: TNewAccessToken;
  Secret, Output, Json: string;
  Position: Integer;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  AccessToken := Anna.CreateToken('mobile', ['orders:read']);
  Position := Pos('|', AccessToken.PlainTextToken);
  Secret := Copy(AccessToken.PlainTextToken, Position + 1, 999);
  Check('id|48 characters', (Copy(AccessToken.PlainTextToken, 1, Position - 1) = IntToStr(AccessToken.AccessToken.Id)) and (Length(Secret) = 48), AccessToken.PlainTextToken);
  { checked against the MySQL functions }
  Output := Db.Scalar('SELECT CONCAT(SHA2(?, 256), IF(LPAD(LOWER(HEX(CRC32(?))), 8, ''0'') = ?, '' crc'', '' no''))',
    DbParams([Secret, Copy(Secret, 1, 40), Copy(Secret, 41, 8)])).AsText;
  Check('sha256 and crc32b match MySQL', Output = Db.Scalar('SELECT token FROM personal_access_tokens WHERE id = ?', DbParams([AccessToken.AccessToken.Id])).AsText + ' crc', Output);
  Check('abilities in JSON', Db.Scalar('SELECT abilities FROM personal_access_tokens WHERE id = ?', DbParams([AccessToken.AccessToken.Id])).AsText = '["orders:read"]');
  Json := ObjectToJson(AccessToken);
  Check('JSON without the token hash', (Pos('"token"', Json) = 0) and (Pos('plain_text_token', Json) > 0), Json);

  { row created by another system }
  Db.Execute('INSERT INTO personal_access_tokens (tokenable_type, tokenable_id, name, token, abilities, created_at, updated_at) ' +
    'VALUES (?, ?, ?, SHA2(?, 256), ?, NOW(), NOW())', ['TUser', Anna.Id, 'external', 'external-secret', '["*"]']);
  Check('token saved by another system', Status('me', Db.Scalar('SELECT MAX(id) FROM personal_access_tokens', nil).AsText + '|external-secret') = 200);
  Check('old format, without an id', Status('me', 'external-secret') = 200);

  ApiTokens.TokenPrefix := 'myapp_';
  Secret := Anna.CreateToken('p').PlainTextToken;
  Check('prefix', (Pos('|myapp_', Secret) > 0) and (Status('me', Secret) = 200), Secret);
  ApiTokens.TokenPrefix := '';
end;

procedure Abilities;
var
  Anna: TUser;
  Read, Two, All, Nothing_: string;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Read := Anna.CreateToken('read', ['orders:read']).PlainTextToken;
  Two := Anna.CreateToken('two', ['orders:read', 'orders:create']).PlainTextToken;
  All := Anna.CreateToken('all').PlainTextToken;
  Nothing_ := Anna.CreateToken('nothing', []).PlainTextToken;
  Check('TokenCan', Ask('GET', '/api/can', Read).Content = '{"read":true,"delete":false,"cant":true,"name":"read"}', Ask('GET', '/api/can', Read).Content);
  Check('* can do everything', Field(Ask('GET', '/api/can', All), 'delete') = 'true');
  Check('abilities requires all of them', (Status('all', Read) = 403) and (Status('all', Two) = 204) and (Status('all', All) = 204));
  Check('ability accepts any one', (Status('some', Read) = 204) and (Status('some', Nothing_) = 403));
  Check('abilities without a token = 401', (Status('noauth', '') = 401) and (Status('noauth', Read) = 204));
end;

procedure Expiry;
var
  Anna: TUser;
  AccessToken, Short: TNewAccessToken;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Short := Anna.CreateToken('short', ['*'], AppNow() + 1 / 24);
  Check('expires_at in the future', Status('me', Short.PlainTextToken) = 200);
  Db.Execute('UPDATE personal_access_tokens SET expires_at = ? WHERE id = ?', [AppNow() - 1 / 86400, Short.AccessToken.Id]);
  Check('expired expires_at', Status('me', Short.PlainTextToken) = 401);
  AccessToken := Anna.CreateToken('stale');
  Db.Execute('UPDATE personal_access_tokens SET created_at = ? WHERE id = ?', [AppNow() - 2 / 24, AccessToken.AccessToken.Id]);
  Check('no global expiry', Status('me', AccessToken.PlainTextToken) = 200);
  ApiTokens.Expiration := 60;
  Check('tokens.expiration applies to all', (Status('me', AccessToken.PlainTextToken) = 401) and (Status('me', Anna.CreateToken('fresh').PlainTextToken) = 200));
  Check('pruning respects the hours', ApiTokens.PruneExpired(24) = 0);
  ApiTokens.Expiration := 0;
  Check('tokens:prune-expired command', (Cli.Call('tokens:prune-expired', ['--hours=0']) = 0) and
    (TPersonalAccessToken.Find(Short.AccessToken.Id) = nil) and (TPersonalAccessToken.Find(AccessToken.AccessToken.Id) <> nil));
end;

procedure Revoke;
var
  Anna, Beth: TUser;
  Left, Right, PlainTextToken: string;
begin
  Anna := NewUser('rev1@x.com');
  Beth := NewUser('rev2@x.com');
  Left := Anna.CreateToken('a').PlainTextToken;
  Right := Anna.CreateToken('b').PlainTextToken;
  PlainTextToken := Beth.CreateToken('c').PlainTextToken;
  Check('CurrentAccessToken.Delete', (Ask('POST', '/api/logOut', Left).Status = 204) and (Status('me', Left) = 401) and (Status('me', Right) = 200));
  Check('Tokens lists the ones of the user', (Anna.Tokens.Count = 1) and (Anna.Tokens.First.Name = 'b'));
  Check('id of another user does not delete', Anna.Tokens.Where('id', Beth.Tokens.First.Id).Delete = 0);
  Check('Tokens.Delete revokes all, of that user only', (Anna.Tokens.Delete = 1) and (Status('me', Right) = 401) and (Status('me', PlainTextToken) = 200));
  Beth.Delete;
  Check('deleted user', Status('me', PlainTextToken) = 401);
end;

procedure Attacks;
var
  Anna, Beth: TUser;
  Cli: TCustomer;
  Left, Right, Ia, Sa, Ib, Sb, PlainTextToken: string;
  I, Passed: Integer;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Beth := TUser.Where('email', 'beth@x.com').First;
  Left := Anna.CreateToken('a').PlainTextToken;
  Right := Beth.CreateToken('b').PlainTextToken;
  Ia := Copy(Left, 1, Pos('|', Left) - 1); Sa := Copy(Left, Pos('|', Left) + 1, 99);
  Ib := Copy(Right, 1, Pos('|', Right) - 1); Sb := Copy(Right, Pos('|', Right) + 1, 99);
  Check('swapped id', (Status('me', Ib + '|' + Sa) = 401) and (Status('me', Ia + '|' + Sb) = 401));
  Passed := 0;
  for I := 1 to Length(Sa) do
  begin
    PlainTextToken := Sa;
    if PlainTextToken[I] = 'a' then PlainTextToken[I] := 'b' else PlainTextToken[I] := 'a';
    if Status('me', Ia + '|' + PlainTextToken) <> 401 then Inc(Passed);
  end;
  Check('every letter of the secret matters', Passed = 0);
  Check('swapped case', Status('me', Ia + '|' + UpperCase(Sa)) = 401);
  Check('the stored hash does not work as a token', Status('me', Ia + '|' + Db.Scalar('SELECT token FROM personal_access_tokens WHERE id = ?', DbParams([Ia])).AsText) = 401);
  Check('odd ids', (Status('me', '|' + Sa) = 401) and (Status('me', Ia + ' |' + Sa) = 401) and (Status('me', '-1|' + Sa) = 401) and
    (Status('me', '1 OR 1=1|' + Sa) = 401) and (Status('me', '99999999999999999999999|' + Sa) = 401) and (Status('me', Ia + '|') = 401) and
    (Status('me', '0x1|' + Sa) = 401) and (Status('me', '18446744073709551615|' + Sa) = 401));
  Check('huge token', Status('me', StringOfChar('9', 5000) + '|x') = 401);
  Check('another scheme in the header', App.Handle('GET', '/api/me', '', ['Authorization', 'Token ' + Left]).Status = 401);
  Check('token in the URL is not accepted', Ask('GET', '/api/me?token=' + Left + '&api_token=' + Left).Status = 401);

  { user from another table with the same id }
  Cli := TCustomer.ForceCreate(['id', Anna.Id, 'email', 'cli@x.com', 'password', 'x']);
  PlainTextToken := Cli.CreateToken('cli').PlainTextToken;
  Check('a customer token belongs to a customer', Field(Ask('GET', '/api/me', PlainTextToken), 'email') = 'cli@x.com');
  Check('guard with the users provider rejects the customer token', (Status('api', PlainTextToken) = 401) and (Status('api', Left) = 200));

  ApiTokens.AuthenticateAccessTokensUsing(Refuse);
  Check('custom rule', (Status('me', Anna.CreateToken('paused').PlainTextToken) = 401) and (Status('me', Left) = 200));
  ApiTokens.AuthenticateAccessTokensUsing(nil);
  ApiTokens.GetAccessTokenFromRequestUsing(FromElsewhere);
  Check('token from another header', (App.Handle('GET', '/api/me', '', ['X-Token', Left]).Status = 200) and (Status('me', Left) = 401));
  ApiTokens.GetAccessTokenFromRequestUsing(nil);
  try
    TUser.Create.CreateToken('x');
    Check('unsaved user', False);
  except
    on E: EAuth do Check('unsaved user', True);
  end;
end;

procedure Usage;
var
  AccessToken: TNewAccessToken;
  Before, Mark: string;
begin
  AccessToken := TUser.Where('email', 'anna@x.com').First.CreateToken('usage');
  Mark := Ask('GET', '/api/open', AccessToken.PlainTextToken).Content;
  Check('route without auth does not look up the token', LastUse(AccessToken.AccessToken.Id) = '');
  Status('me', AccessToken.PlainTextToken);
  Check('first use is saved', LastUse(AccessToken.AccessToken.Id) <> '');
  Db.Execute('UPDATE personal_access_tokens SET last_used_at = ? WHERE id = ?', [AppNow() - 30 / 86400, AccessToken.AccessToken.Id]);
  Before := LastUse(AccessToken.AccessToken.Id);
  Status('me', AccessToken.PlainTextToken);
  Check('no write inside the window', LastUse(AccessToken.AccessToken.Id) = Before);
  Db.Execute('UPDATE personal_access_tokens SET last_used_at = ? WHERE id = ?', [AppNow() - 61 / 86400, AccessToken.AccessToken.Id]);
  Before := LastUse(AccessToken.AccessToken.Id);
  Status('me', AccessToken.PlainTextToken);
  Check('saved again once the window has passed', LastUse(AccessToken.AccessToken.Id) <> Before);
  ApiTokens.LastUsedInterval := 0;
  Db.Execute('UPDATE personal_access_tokens SET last_used_at = ? WHERE id = ?', [AppNow() - 2 / 86400, AccessToken.AccessToken.Id]);
  Before := LastUse(AccessToken.AccessToken.Id);
  Status('me', AccessToken.PlainTextToken);
  Check('window 0 always saves', LastUse(AccessToken.AccessToken.Id) <> Before);
  ApiTokens.LastUsedInterval := 60;
end;

procedure Test;
var
  Anna: TUser;
begin
  BeginScope;
  Anna := TUser.Where('email', 'anna@x.com').First;
  ApiTokens.ActingAs(Anna, ['orders:read']);
  Check('ActingAs', (Status('me', '') = 200) and (Field(Ask('GET', '/api/me'), 'email') = 'anna@x.com'));
  Check('ActingAs respects the abilities', (Status('some', '') = 204) and (Status('all', '') = 403));
  ApiTokens.ActingAs(Anna, ['*']);
  Check('ActingAs with *', Status('all', '') = 204);
  EndScope;
  Check('ActingAs ends with the scope', Status('me', '') = 401);
end;

procedure Parallel;
var
  Server: TServer;
  Workers: array[0..7] of TLoad;
  I, Wrong: Integer;
  User: TUser;
  Tokens, Emails: array of string;
begin
  Server := StartServer(18402);
  BeginScope;
  SetLength(Tokens, 20);
  SetLength(Emails, 20);
  for I := 0 to 19 do
  begin
    User := NewUser('s' + IntToStr(I) + '@x.com');
    Emails[I] := User.Email;
    Tokens[I] := User.CreateToken('t').PlainTextToken;
  end;
  EndScope;
  for I := 0 to 7 do
  begin
    Workers[I] := TLoad.Create(True);
    Workers[I].Tokens := Copy(Tokens);
    Workers[I].Emails := Copy(Emails);
    Workers[I].Seed := I;
  end;
  for I := 0 to 7 do Workers[I].Start;
  Wrong := 0;
  for I := 0 to 7 do
  begin
    Workers[I].WaitFor;
    Inc(Wrong, Workers[I].Wrong);
    Workers[I].Free;
  end;
  Check('8 clients switching users on every request (960)', Wrong = 0, IntToStr(Wrong));
  ToServer(Server);
end;

procedure Bench;

  function Measure(const Url, Token: string): Double;
  var
    I: Integer;
    Depth: Int64;
  begin
    for I := 1 to 200 do begin BeginScope; Ask('GET', Url, Token); EndScope; end;
    Depth := Micros;
    for I := 1 to 5000 do
    begin
      BeginScope;
      Ask('GET', Url, Token);
      EndScope;
    end;
    Result := (Micros - Depth) / 5000;
  end;

var
  PlainTextToken: string;
  Unguarded, Com: Double;
  I: Integer;
  Days: Int64;
begin
  PlainTextToken := TUser.Where('email', 'anna@x.com').First.CreateToken('b').PlainTextToken;
  Unguarded := Measure('/api/open', PlainTextToken);
  Com := Measure('/api/me', PlainTextToken);
  WriteLn(Format('      route without auth: %.1f us; with auth:tokens: %.1f us; difference: %.1f us', [Unguarded, Com, Com - Unguarded]));
  Days := Micros;
  for I := 1 to 5000 do begin BeginScope; TPersonalAccessToken.FindToken(PlainTextToken); EndScope; end;
  WriteLn(Format('      just finding and checking the token: %.1f us', [(Micros - Days) / 5000]));
  Days := Micros;
  for I := 1 to 5000 do begin BeginScope; TUser.Find(1); EndScope; end;
  WriteLn(Format('      just loading the user: %.1f us', [(Micros - Days) / 5000]));
  ApiTokens.LastUsedInterval := 0;
  WriteLn(Format('      writing last_used_at on every request: %.1f us', [Measure('/api/me', PlainTextToken)]));
  ApiTokens.LastUsedInterval := 60;
end;

begin
  Prepare;
  App.WithRouting(Routes);
  App.Boot;
  BeginScope;
  NewUser('anna@x.com');
  NewUser('beth@x.com');
  if ParamStr(1) = 'bench' then Bench
  else
  begin
    CheckFormat;
    Abilities;
    Expiry;
    Revoke;
    Attacks;
    Usage;
    Test;
    EndScope;
    Parallel;
    BeginScope;
  end;
  EndScope;
  Finish;
end.
