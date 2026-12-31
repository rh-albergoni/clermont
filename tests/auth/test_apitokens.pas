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
    function Me(R: TRequest): TObject;
    function Can(R: TRequest): TObject;
    function LogOut(R: TRequest): TObject;
    function Nothing(R: TRequest): TObject;
  end;

  TLoad = class(TThread)
  public
    Tokens, Emails: array of string;
    Seed, Wrong: Integer;
    procedure Execute; override;
  end;

function TC.Me(R: TRequest): TObject;
begin
  Result := R.User;
end;

function TC.Can(R: TRequest): TObject;
var
  U: TUser;
begin
  U := R.User<TUser>;
  Result := Obj(['read', U.TokenCan('orders:read'), 'delete', U.TokenCan('orders:delete'), 'cant', U.TokenCant('orders:delete'),
    'name', U.CurrentAccessToken.Name]);
end;

function TC.LogOut(R: TRequest): TObject;
begin
  R.User.CurrentAccessToken.Delete;
  Result := nil;
end;

function TC.Nothing(R: TRequest): TObject;
begin
  Result := nil;
end;

procedure TLoad.Execute;
var
  I, K: Integer;
  R: TClientResponse;
begin
  for I := 1 to 60 do
  begin
    BeginScope;
    try
      K := (I * 7 + Seed) mod Length(Tokens);
      R := Http.WithToken(Tokens[K]).Timeout(20).Get('http://127.0.0.1:18402/api/me');
      if (R.Status <> 200) or (R.Value('email') <> Emails[K]) then Inc(Wrong);
      { secret of one with the id of another }
      R := Http.WithToken(Copy(Tokens[K], 1, Pos('|', Tokens[K])) + Copy(Tokens[(K + 1) mod Length(Tokens)], Pos('|', Tokens[(K + 1) mod Length(Tokens)]) + 1, 999))
        .Timeout(20).Get('http://127.0.0.1:18402/api/me');
      if R.Status <> 401 then Inc(Wrong);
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
  C: TC;
begin
  C := Route.Controller<TC>;
  Route.Get('/me', C.Me).Middleware('auth:tokens');
  Route.Get('/api', C.Me).Middleware('auth:api');
  Route.Get('/can', C.Can).Middleware('auth:tokens');
  Route.Post('/logOut', C.LogOut).Middleware('auth:tokens');
  Route.Get('/all', C.Nothing).Middleware(['auth:tokens', 'abilities:orders:read,orders:create']);
  Route.Get('/some', C.Nothing).Middleware(['auth:tokens', 'ability:orders:read,orders:create']);
  Route.Get('/noauth', C.Nothing).Middleware('abilities:orders:read');
  Route.Get('/open', C.Nothing);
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
  N: TNewAccessToken;
  Secret, Output, Json: string;
  P: Integer;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  N := Anna.CreateToken('mobile', ['orders:read']);
  P := Pos('|', N.PlainTextToken);
  Secret := Copy(N.PlainTextToken, P + 1, 999);
  T('id|48 characters', (Copy(N.PlainTextToken, 1, P - 1) = IntToStr(N.AccessToken.Id)) and (Length(Secret) = 48), N.PlainTextToken);
  { checked against the MySQL functions }
  Output := Db.Scalar('SELECT CONCAT(SHA2(?, 256), IF(LPAD(LOWER(HEX(CRC32(?))), 8, ''0'') = ?, '' crc'', '' no''))',
    DbParams([Secret, Copy(Secret, 1, 40), Copy(Secret, 41, 8)])).AsText;
  T('sha256 and crc32b match MySQL', Output = Db.Scalar('SELECT token FROM personal_access_tokens WHERE id = ?', DbParams([N.AccessToken.Id])).AsText + ' crc', Output);
  T('abilities in JSON', Db.Scalar('SELECT abilities FROM personal_access_tokens WHERE id = ?', DbParams([N.AccessToken.Id])).AsText = '["orders:read"]');
  Json := ObjectToJson(N);
  T('JSON without the token hash', (Pos('"token"', Json) = 0) and (Pos('plain_text_token', Json) > 0), Json);

  { row created by another system }
  Db.Execute('INSERT INTO personal_access_tokens (tokenable_type, tokenable_id, name, token, abilities, created_at, updated_at) ' +
    'VALUES (?, ?, ?, SHA2(?, 256), ?, NOW(), NOW())', ['TUser', Anna.Id, 'external', 'external-secret', '["*"]']);
  T('token saved by another system', Status('me', Db.Scalar('SELECT MAX(id) FROM personal_access_tokens', nil).AsText + '|external-secret') = 200);
  T('old format, without an id', Status('me', 'external-secret') = 200);

  ApiTokens.TokenPrefix := 'myapp_';
  Secret := Anna.CreateToken('p').PlainTextToken;
  T('prefix', (Pos('|myapp_', Secret) > 0) and (Status('me', Secret) = 200), Secret);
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
  T('TokenCan', Ask('GET', '/api/can', Read).Content = '{"read":true,"delete":false,"cant":true,"name":"read"}', Ask('GET', '/api/can', Read).Content);
  T('* can do everything', Field(Ask('GET', '/api/can', All), 'delete') = 'true');
  T('abilities requires all of them', (Status('all', Read) = 403) and (Status('all', Two) = 204) and (Status('all', All) = 204));
  T('ability accepts any one', (Status('some', Read) = 204) and (Status('some', Nothing_) = 403));
  T('abilities without a token = 401', (Status('noauth', '') = 401) and (Status('noauth', Read) = 204));
end;

procedure Expiry;
var
  Anna: TUser;
  N, Short: TNewAccessToken;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Short := Anna.CreateToken('short', ['*'], AppNow() + 1 / 24);
  T('expires_at in the future', Status('me', Short.PlainTextToken) = 200);
  Db.Execute('UPDATE personal_access_tokens SET expires_at = ? WHERE id = ?', [AppNow() - 1 / 86400, Short.AccessToken.Id]);
  T('expired expires_at', Status('me', Short.PlainTextToken) = 401);
  N := Anna.CreateToken('stale');
  Db.Execute('UPDATE personal_access_tokens SET created_at = ? WHERE id = ?', [AppNow() - 2 / 24, N.AccessToken.Id]);
  T('no global expiry', Status('me', N.PlainTextToken) = 200);
  ApiTokens.Expiration := 60;
  T('tokens.expiration applies to all', (Status('me', N.PlainTextToken) = 401) and (Status('me', Anna.CreateToken('fresh').PlainTextToken) = 200));
  T('pruning respects the hours', ApiTokens.PruneExpired(24) = 0);
  ApiTokens.Expiration := 0;
  T('tokens:prune-expired command', (Cli.Call('tokens:prune-expired', ['--hours=0']) = 0) and
    (TPersonalAccessToken.Find(Short.AccessToken.Id) = nil) and (TPersonalAccessToken.Find(N.AccessToken.Id) <> nil));
end;

procedure Revoke;
var
  Anna, Beth: TUser;
  A, B, C: string;
begin
  Anna := NewUser('rev1@x.com');
  Beth := NewUser('rev2@x.com');
  A := Anna.CreateToken('a').PlainTextToken;
  B := Anna.CreateToken('b').PlainTextToken;
  C := Beth.CreateToken('c').PlainTextToken;
  T('CurrentAccessToken.Delete', (Ask('POST', '/api/logOut', A).Status = 204) and (Status('me', A) = 401) and (Status('me', B) = 200));
  T('Tokens lists the ones of the user', (Anna.Tokens.Count = 1) and (Anna.Tokens.First.Name = 'b'));
  T('id of another user does not delete', Anna.Tokens.Where('id', Beth.Tokens.First.Id).Delete = 0);
  T('Tokens.Delete revokes all, of that user only', (Anna.Tokens.Delete = 1) and (Status('me', B) = 401) and (Status('me', C) = 200));
  Beth.Delete;
  T('deleted user', Status('me', C) = 401);
end;

procedure Attacks;
var
  Anna, Beth: TUser;
  Cli: TCustomer;
  A, B, Ia, Sa, Ib, Sb, X: string;
  I, Passed: Integer;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Beth := TUser.Where('email', 'beth@x.com').First;
  A := Anna.CreateToken('a').PlainTextToken;
  B := Beth.CreateToken('b').PlainTextToken;
  Ia := Copy(A, 1, Pos('|', A) - 1); Sa := Copy(A, Pos('|', A) + 1, 99);
  Ib := Copy(B, 1, Pos('|', B) - 1); Sb := Copy(B, Pos('|', B) + 1, 99);
  T('swapped id', (Status('me', Ib + '|' + Sa) = 401) and (Status('me', Ia + '|' + Sb) = 401));
  Passed := 0;
  for I := 1 to Length(Sa) do
  begin
    X := Sa;
    if X[I] = 'a' then X[I] := 'b' else X[I] := 'a';
    if Status('me', Ia + '|' + X) <> 401 then Inc(Passed);
  end;
  T('every letter of the secret matters', Passed = 0);
  T('swapped case', Status('me', Ia + '|' + UpperCase(Sa)) = 401);
  T('the stored hash does not work as a token', Status('me', Ia + '|' + Db.Scalar('SELECT token FROM personal_access_tokens WHERE id = ?', DbParams([Ia])).AsText) = 401);
  T('odd ids', (Status('me', '|' + Sa) = 401) and (Status('me', Ia + ' |' + Sa) = 401) and (Status('me', '-1|' + Sa) = 401) and
    (Status('me', '1 OR 1=1|' + Sa) = 401) and (Status('me', '99999999999999999999999|' + Sa) = 401) and (Status('me', Ia + '|') = 401) and
    (Status('me', '0x1|' + Sa) = 401) and (Status('me', '18446744073709551615|' + Sa) = 401));
  T('huge token', Status('me', StringOfChar('9', 5000) + '|x') = 401);
  T('another scheme in the header', App.Handle('GET', '/api/me', '', ['Authorization', 'Token ' + A]).Status = 401);
  T('token in the URL is not accepted', Ask('GET', '/api/me?token=' + A + '&api_token=' + A).Status = 401);

  { user from another table with the same id }
  Cli := TCustomer.ForceCreate(['id', Anna.Id, 'email', 'cli@x.com', 'password', 'x']);
  X := Cli.CreateToken('cli').PlainTextToken;
  T('a customer token belongs to a customer', Field(Ask('GET', '/api/me', X), 'email') = 'cli@x.com');
  T('guard with the users provider rejects the customer token', (Status('api', X) = 401) and (Status('api', A) = 200));

  ApiTokens.AuthenticateAccessTokensUsing(Refuse);
  T('custom rule', (Status('me', Anna.CreateToken('paused').PlainTextToken) = 401) and (Status('me', A) = 200));
  ApiTokens.AuthenticateAccessTokensUsing(nil);
  ApiTokens.GetAccessTokenFromRequestUsing(FromElsewhere);
  T('token from another header', (App.Handle('GET', '/api/me', '', ['X-Token', A]).Status = 200) and (Status('me', A) = 401));
  ApiTokens.GetAccessTokenFromRequestUsing(nil);
  try
    TUser.Create.CreateToken('x');
    T('unsaved user', False);
  except
    on E: EAuth do T('unsaved user', True);
  end;
end;

procedure Usage;
var
  N: TNewAccessToken;
  Before, Mark: string;
begin
  N := TUser.Where('email', 'anna@x.com').First.CreateToken('usage');
  Mark := Ask('GET', '/api/open', N.PlainTextToken).Content;
  T('route without auth does not look up the token', LastUse(N.AccessToken.Id) = '');
  Status('me', N.PlainTextToken);
  T('first use is saved', LastUse(N.AccessToken.Id) <> '');
  Db.Execute('UPDATE personal_access_tokens SET last_used_at = ? WHERE id = ?', [AppNow() - 30 / 86400, N.AccessToken.Id]);
  Before := LastUse(N.AccessToken.Id);
  Status('me', N.PlainTextToken);
  T('no write inside the window', LastUse(N.AccessToken.Id) = Before);
  Db.Execute('UPDATE personal_access_tokens SET last_used_at = ? WHERE id = ?', [AppNow() - 61 / 86400, N.AccessToken.Id]);
  Before := LastUse(N.AccessToken.Id);
  Status('me', N.PlainTextToken);
  T('saved again once the window has passed', LastUse(N.AccessToken.Id) <> Before);
  ApiTokens.LastUsedInterval := 0;
  Db.Execute('UPDATE personal_access_tokens SET last_used_at = ? WHERE id = ?', [AppNow() - 2 / 86400, N.AccessToken.Id]);
  Before := LastUse(N.AccessToken.Id);
  Status('me', N.PlainTextToken);
  T('window 0 always saves', LastUse(N.AccessToken.Id) <> Before);
  ApiTokens.LastUsedInterval := 60;
end;

procedure Test;
var
  Anna: TUser;
begin
  BeginScope;
  Anna := TUser.Where('email', 'anna@x.com').First;
  ApiTokens.ActingAs(Anna, ['orders:read']);
  T('ActingAs', (Status('me', '') = 200) and (Field(Ask('GET', '/api/me'), 'email') = 'anna@x.com'));
  T('ActingAs respects the abilities', (Status('some', '') = 204) and (Status('all', '') = 403));
  ApiTokens.ActingAs(Anna, ['*']);
  T('ActingAs with *', Status('all', '') = 204);
  EndScope;
  T('ActingAs ends with the scope', Status('me', '') = 401);
end;

procedure Parallel;
var
  S: TServer;
  L: array[0..7] of TLoad;
  I, Wrong: Integer;
  U: TUser;
  Tokens, Emails: array of string;
begin
  S := StartServer(18402);
  BeginScope;
  SetLength(Tokens, 20);
  SetLength(Emails, 20);
  for I := 0 to 19 do
  begin
    U := NewUser('s' + IntToStr(I) + '@x.com');
    Emails[I] := U.Email;
    Tokens[I] := U.CreateToken('t').PlainTextToken;
  end;
  EndScope;
  for I := 0 to 7 do
  begin
    L[I] := TLoad.Create(True);
    L[I].Tokens := Copy(Tokens);
    L[I].Emails := Copy(Emails);
    L[I].Seed := I;
  end;
  for I := 0 to 7 do L[I].Start;
  Wrong := 0;
  for I := 0 to 7 do
  begin
    L[I].WaitFor;
    Inc(Wrong, L[I].Wrong);
    L[I].Free;
  end;
  T('8 clients switching users on every request (960)', Wrong = 0, IntToStr(Wrong));
  ToServer(S);
end;

procedure Bench;

  function Measure(const Url, Token: string): Double;
  var
    I: Integer;
    D: Int64;
  begin
    for I := 1 to 200 do begin BeginScope; Ask('GET', Url, Token); EndScope; end;
    D := Micros;
    for I := 1 to 5000 do
    begin
      BeginScope;
      Ask('GET', Url, Token);
      EndScope;
    end;
    Result := (Micros - D) / 5000;
  end;

var
  A: string;
  Unguarded, Com: Double;
  I: Integer;
  D: Int64;
begin
  A := TUser.Where('email', 'anna@x.com').First.CreateToken('b').PlainTextToken;
  Unguarded := Measure('/api/open', A);
  Com := Measure('/api/me', A);
  WriteLn(Format('      route without auth: %.1f us; with auth:tokens: %.1f us; difference: %.1f us', [Unguarded, Com, Com - Unguarded]));
  D := Micros;
  for I := 1 to 5000 do begin BeginScope; TPersonalAccessToken.FindToken(A); EndScope; end;
  WriteLn(Format('      just finding and checking the token: %.1f us', [(Micros - D) / 5000]));
  D := Micros;
  for I := 1 to 5000 do begin BeginScope; TUser.Find(1); EndScope; end;
  WriteLn(Format('      just loading the user: %.1f us', [(Micros - D) / 5000]));
  ApiTokens.LastUsedInterval := 0;
  WriteLn(Format('      writing last_used_at on every request: %.1f us', [Measure('/api/me', A)]));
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
