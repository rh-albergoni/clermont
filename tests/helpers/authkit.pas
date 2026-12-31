{ Base for the authentication tests: models, a_* tables, config and shortcuts for in-memory requests }
unit authkit;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Clermont.Scope, Clermont.Json, Clermont.Nullable, Clermont.Contracts, Clermont.Config, Clermont.Db, Clermont.Db.Driver, Clermont.Database, Clermont.Orm,
  Clermont.Hash, Clermont.Http, Clermont.Routing, Clermont.App, Clermont.Auth, Clermont.Auth.Core;

type
  TUser = class;
  TUser = class(TModel<TUser>)
  private
    FId: Int64;
    FName, FEmail, FPassword: string;
    FAdmin, FActive: Boolean;
    FEmailVerifiedAt: TNullable<TDateTime>;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(M: TModelInfo); override;
  public
    property EmailVerifiedAt: TNullable<TDateTime> read FEmailVerifiedAt write FEmailVerifiedAt;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Password: string read FPassword write FPassword;
    property Admin: Boolean read FAdmin write FAdmin;
    property Active: Boolean read FActive write FActive;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

  { another authenticatable model, in another table: it must not pass as TUser }
  TCustomer = class;
  TCustomer = class(TModel<TCustomer>)
  private
    FId: Int64;
    FEmail, FPassword: string;
  protected
    class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Email: string read FEmail write FEmail;
    property Password: string read FPassword write FPassword;
  end;

  TOrder = class;
  TOrder = class(TModel<TOrder>)
  private
    FId, FUserId: Int64;
    FTitle: string;
  protected
    class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property UserId: Int64 read FUserId write FUserId;
    property Title: string read FTitle write FTitle;
  end;

  { App.Serve in another thread }
  TServer = class(TThread)
  public
    Port: Word;
    procedure Execute; override;
  end;

var
  Failures: Integer = 0;

procedure T(const Name: string; Right: Boolean; const Extra: string = '');
procedure Finish;
{ clean config, database and tables; call before App.Boot }
procedure Prepare;
function NewUser(const Email: string; const Password: string = 'secret'): TUser;
{ request with Authorization: Bearer; empty Token = no header }
function Ask(const Method, Url: string; const Token: string = ''; const Body: string = ''): TResponse;
function Field(R: TResponse; const Path: string): string;
function Micros: Int64;
{ starts the server and waits for it to answer }
function StartServer(Port: Word): TServer;
procedure ToServer(S: TServer);

implementation

uses
  mormot.core.os, Clermont.HttpClient;

procedure T(const Name: string; Right: Boolean; const Extra: string);
begin
  if Right then WriteLn('ok    ', Name)
  else
  begin
    WriteLn('FAILURE ', Name, '  ', Extra);
    Inc(Failures);
  end;
end;

procedure Finish;
begin
  WriteLn(Failures, ' failure(s)');
  App.Shutdown;
  Db.Disconnect;
  if Failures > 0 then ExitCode := 1;
end;

class procedure TUser.Configure(M: TModelInfo);
begin
  M.Table('a_users');
  M.Fillable(['name', 'email', 'password']);
  M.Hidden(['password']);
  M.Cast('password', 'hashed');
  M.Default('active', True);
  M.Nullable<TDateTime>('EmailVerifiedAt', TUser(nil).FEmailVerifiedAt);
end;

class procedure TCustomer.Configure(M: TModelInfo);
begin
  M.Table('a_customers');
  M.Unguarded;
  M.Hidden(['password']);
  M.WithoutTimestamps;
end;

class procedure TOrder.Configure(M: TModelInfo);
begin
  M.Table('a_orders');
  M.Unguarded;
  M.WithoutTimestamps;
end;

procedure TServer.Execute;
begin
  App.Serve('127.0.0.1', Port, 8);
end;

procedure Prepare;
begin
  Db.ConfigureFromEnv;
  Hash.Configure(4);
  Config.Put('app.url', 'http://localhost');
  Config.Put('app.key', 'base64:MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE=');
  Config.Put('auth.defaults.guard', 'tokens');
  Config.Put('auth.guards.api.driver', 'tokens');
  Config.Put('auth.guards.api.provider', 'users');
  AuthModel('users', TUser);
  AuthModel('customers', TCustomer);
  BeginScope;
  Db.Execute('DROP TABLE IF EXISTS a_users, a_customers, a_orders, personal_access_tokens, password_reset_tokens');
  Db.Execute('CREATE TABLE a_users (id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL, ' +
    'email VARCHAR(255) NOT NULL UNIQUE, email_verified_at TIMESTAMP NULL, password VARCHAR(255) NOT NULL, ' +
    'admin TINYINT(1) NOT NULL DEFAULT 0, active TINYINT(1) NOT NULL DEFAULT 1, api_token VARCHAR(80) NULL, ' +
    'remember_token VARCHAR(100) NULL, created_at TIMESTAMP NULL, updated_at TIMESTAMP NULL)');
  Db.Execute('CREATE TABLE a_customers (id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY, email VARCHAR(255) NOT NULL, password VARCHAR(255) NOT NULL)');
  Db.Execute('CREATE TABLE a_orders (id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY, user_id BIGINT UNSIGNED NOT NULL, title VARCHAR(100) NOT NULL)');
  { as in the tokens migration }
  Db.Execute('CREATE TABLE personal_access_tokens (id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY, tokenable_type VARCHAR(255) NOT NULL, ' +
    'tokenable_id BIGINT UNSIGNED NOT NULL, name TEXT NOT NULL, token VARCHAR(64) NOT NULL UNIQUE, abilities TEXT NULL, ' +
    'last_used_at TIMESTAMP NULL, expires_at TIMESTAMP NULL, created_at TIMESTAMP NULL, updated_at TIMESTAMP NULL, ' +
    'KEY t (tokenable_type, tokenable_id), KEY e (expires_at))');
  Db.Execute('CREATE TABLE password_reset_tokens (email VARCHAR(255) PRIMARY KEY, token VARCHAR(255) NOT NULL, created_at TIMESTAMP NULL)');
  EndScope;
end;

function NewUser(const Email: string; const Password: string): TUser;
begin
  Result := TUser.New(['name', Copy(Email, 1, Pos('@', Email) - 1), 'email', Email, 'password', Password]);
end;

function Ask(const Method, Url: string; const Token: string; const Body: string): TResponse;
begin
  if Token = '' then Result := App.Handle(Method, Url, Body, ['Content-Type', 'application/json', 'Accept', 'application/json'])
  else Result := App.Handle(Method, Url, Body, ['Content-Type', 'application/json', 'Accept', 'application/json', 'Authorization', 'Bearer ' + Token]);
end;

function Field(R: TResponse; const Path: string): string;
var
  J: TJson;
begin
  if (R.Content = '') or not (R.Content[1] in ['{', '[']) then Exit('');
  J := ParseJson(R.Content).Get(Path);
  if J = nil then Result := '' else Result := J.AsString;
end;

function Micros: Int64;
begin
  QueryPerformanceMicroSeconds(Result);
end;

function StartServer(Port: Word): TServer;
var
  I: Integer;
  Ready: Boolean;
begin
  Result := TServer.Create(True);
  Result.Port := Port;
  Result.Start;
  Ready := False;
  I := 0;
  while not Ready and (I < 100) do
  begin
    BeginScope;
    try
      Ready := Http.Timeout(2).Get('http://127.0.0.1:' + IntToStr(Port) + '/up').Status = 200;
    except
      Ready := False;
    end;
    EndScope;
    if not Ready then Sleep(50);
    Inc(I);
  end;
  T('server up', Ready);
end;

procedure ToServer(S: TServer);
begin
  App.Stop;
  S.WaitFor;
  S.Free;
end;

end.
