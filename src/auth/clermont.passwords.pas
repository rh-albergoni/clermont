{ Forgot password (password_reset_tokens table) and email verification with a signed URL. Add Clermont.Passwords to your uses.
  The database stores only the hash of the token. To an attacker, an email that does not exist costs the same CPU time
  as one that does; to keep the response from giving it away too, return the same message (the install:api controllers do)
  and send the emails through the queue. }
unit Clermont.Passwords;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Http, Clermont.Console, Clermont.Mail, Clermont.Db.Driver, Clermont.Auth.Core;

type
  TPasswordStatus = (psResetLinkSent, psPasswordReset, psInvalidUser, psInvalidToken, psResetThrottled);

  { saves the new password your way; runs inside the transaction that consumes the token }
  TPasswordSaver = procedure(User: TAuthenticatable; const NewPassword: string);
  { address of the reset page in your front end }
  TResetUrlFunc = function(User: TAuthenticatable; const Token: string): string;
  TVerifyUrlFunc = function(User: TAuthenticatable): string;
  { custom message }
  TAuthMailFunc = function(User: TAuthenticatable; const Url: string): TMailable;

  TPasswordBroker = class
  private
    FName, FTable, FProvider: string;
    FExpire, FThrottle: Int64;
    function Users: TUserProvider;
    function EmailOf(User: TAuthenticatable): string;
    { stored hash, if it exists and has not expired }
    function StoredToken(const Email: string; out Stored: string; out CreatedAt: TDateTime): Boolean;
    function FindUser(const Credentials: array of TDbValue; out Token, NewPassword: string): TAuthenticatable;
  public
    constructor Create(const AName: string);
    { SendResetLink(['email', Email]) }
    function SendResetLink(const Credentials: array of TDbValue): TPasswordStatus;
    { Reset(['email', Email, 'token', Token, 'password', NewPassword]). Check password_confirmation in validation }
    function Reset(const Credentials: array of TDbValue): TPasswordStatus; overload;
    function Reset(const Credentials: array of TDbValue; Save: TPasswordSaver): TPasswordStatus; overload;
    { new token; the previous one stops working }
    function CreateToken(User: TAuthenticatable): string;
    function TokenExists(User: TAuthenticatable; const Token: string): Boolean;
    procedure DeleteToken(User: TAuthenticatable);
    function DeleteExpired: Int64;
    { auth.passwords.<name>; '' = the default }
    function Broker(const AName: string): TPasswordBroker;
    { translated text: passwords.sent, passwords.token... }
    function StatusText(Status: TPasswordStatus): string;
    property Name: string read FName;
  end;

  TEmailVerification = class
  public
    { the route must be named verification.verify and have {id} and {hash} }
    function VerificationUrl(User: TAuthenticatable): string;
    procedure SendNotification(User: TAuthenticatable);
    function HasVerifiedEmail(User: TAuthenticatable): Boolean;
    { False if already verified }
    function MarkEmailAsVerified(User: TAuthenticatable): Boolean;
    function MarkEmailAsUnverified(User: TAuthenticatable): Boolean;
    { Action of the verification.verify route: checks the signature, the expiry and that the email is still the same; 403 if not.
      Does not require login: someone opening the email link in a browser does not have the API token }
    function Fulfill(Request: TRequest): TAuthenticatable;
  end;

  { base of both messages; inherit and override Build to customize }
  TAuthMail = class(TMailable)
  protected
    { Lines: text before the button }
    procedure Compose(const Title, Intro, ActionText, Url: string; const Footer: array of string);
  end;
  TResetPasswordMail = class(TAuthMail)
  public
    Url: string;
    ExpireMinutes: Int64;
    procedure Build; override;
  end;
  TVerifyEmailMail = class(TAuthMail)
  public
    Url: string;
    procedure Build; override;
  end;

  { 'verified': 403 if the email has not been verified }
  TEnsureEmailIsVerified = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  TClearResetsCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

var
  { customization, at boot }
  ResetUrlUsing: TResetUrlFunc = nil;
  ResetMailUsing: TAuthMailFunc = nil;
  VerifyUrlUsing: TVerifyUrlFunc = nil;
  VerifyMailUsing: TAuthMailFunc = nil;

function Password: TPasswordBroker;
function EmailVerification: TEmailVerification;

implementation

uses
  Clermont.Lang, sha1, Clermont.Json, Clermont.Config, Clermont.Db, Clermont.Query, Clermont.Hash, Clermont.Encryption, Clermont.Support, Clermont.Routing, Clermont.App;

var
  Brokers: array of TPasswordBroker;
  Verification: TEmailVerification;
  Lock: TRTLCriticalSection;

function FindBroker(const AName: string): TPasswordBroker;
var
  I: Integer;
  Name: string;
begin
  Name := AName;
  if Name = '' then Name := Config('auth.defaults.passwords', 'users');
  EnterCriticalSection(Lock);
  try
    for I := 0 to High(Brokers) do
      if Brokers[I].FName = Name then Exit(Brokers[I]);
    if (Name <> 'users') and (Config('auth.passwords.' + Name + '.provider') = '') then
      raise EAuth.Create('auth.passwords.' + Name + ' is not defined in config/auth.pas');
    Result := TPasswordBroker.Create(Name);
    SetLength(Brokers, Length(Brokers) + 1);
    Brokers[High(Brokers)] := Result;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function Password: TPasswordBroker;
begin
  Result := FindBroker('');
end;

function EmailVerification: TEmailVerification;
begin
  Result := Verification;
end;

{ ---------- TPasswordBroker ---------- }

constructor TPasswordBroker.Create(const AName: string);
var
  Base: string;
begin
  FName := AName;
  Base := 'auth.passwords.' + AName + '.';
  FProvider := Config(Base + 'provider', 'users');
  FTable := Config(Base + 'table', 'password_reset_tokens');
  FExpire := ConfigInt(Base + 'expire', 60) * 60;
  FThrottle := ConfigInt(Base + 'throttle', 60);
end;

function TPasswordBroker.Broker(const AName: string): TPasswordBroker;
begin
  Result := FindBroker(AName);
end;

function TPasswordBroker.Users: TUserProvider;
begin
  Result := Auth.Provider(FProvider);
end;

function TPasswordBroker.EmailOf(User: TAuthenticatable): string;
begin
  Result := Users.GetAttribute(User, 'email').AsText;
  if Result = '' then raise EAuth.Create('User has no email');
end;

function TPasswordBroker.StatusText(Status: TPasswordStatus): string;
begin
  case Status of
    psResetLinkSent: Result := Trans('passwords.sent');
    psPasswordReset: Result := Trans('passwords.reset');
    psInvalidUser: Result := Trans('passwords.user');
    psInvalidToken: Result := Trans('passwords.token');
  else
    Result := Trans('passwords.throttled');
  end;
end;

function TPasswordBroker.StoredToken(const Email: string; out Stored: string; out CreatedAt: TDateTime): Boolean;
var
  Row: TJson;
begin
  Stored := '';
  CreatedAt := 0;
  Row := Db.Table(FTable).Where('email', Email).First;
  Result := Row <> nil;
  if not Result then Exit;
  Stored := Row.Find('token').AsString;
  { without a date there is no way to know if it expired }
  if not ParseIsoDate(Row.Find('created_at').AsString, CreatedAt) then CreatedAt := 0;
end;

function TPasswordBroker.FindUser(const Credentials: array of TDbValue; out Token, NewPassword: string): TAuthenticatable;
var
  All, Lookup: TCredentials;
  I: Integer;
begin
  All := ParseCredentials(Credentials, NewPassword);
  Lookup := nil;
  Token := '';
  for I := 0 to High(All) do
    if All[I].Name = 'token' then Token := All[I].Value.AsText
    else
    begin
      SetLength(Lookup, Length(Lookup) + 1);
      Lookup[High(Lookup)] := All[I];
    end;
  Result := Users.RetrieveByCredentials(Lookup);
end;

{ same cost as a hash, for users that do not exist }
procedure WasteTime;
begin
  Hash.Make('x');
end;

function TPasswordBroker.CreateToken(User: TAuthenticatable): string;
var
  Email, Hashed: string;
begin
  Email := EmailOf(User);
  Result := RandomHex(32);
  Hashed := Hash.Make(Result);
  Db.Table(FTable).Upsert([DbParams(['email', Email, 'token', Hashed, 'created_at', AppNow()])], ['email'], ['token', 'created_at']);
end;

function TPasswordBroker.SendResetLink(const Credentials: array of TDbValue): TPasswordStatus;
var
  User: TAuthenticatable;
  Token, Ignored, Stored, Link: string;
  CreatedAt: TDateTime;
  Mailable: TMailable;
  PasswordMail: TResetPasswordMail;
begin
  User := FindUser(Credentials, Token, Ignored);
  if User = nil then
  begin
    WasteTime;
    Exit(psInvalidUser);
  end;
  if (FThrottle > 0) and StoredToken(EmailOf(User), Stored, CreatedAt) and (CreatedAt + FThrottle / 86400 > AppNow()) then
  begin
    WasteTime;
    Exit(psResetThrottled);
  end;
  Token := CreateToken(User);
  if ResetUrlUsing <> nil then Link := ResetUrlUsing(User, Token)
  else Link := Config('app.frontend_url', Config('app.url')) + '/password-reset/' + Token + '?email=' + UrlEncode(EmailOf(User));
  if ResetMailUsing <> nil then Mailable := ResetMailUsing(User, Link)
  else
  begin
    PasswordMail := TResetPasswordMail.Create;
    PasswordMail.Url := Link;
    PasswordMail.ExpireMinutes := FExpire div 60;
    Mailable := PasswordMail;
  end;
  { to the address on record, never to the one typed in }
  Mail.ToAddress(EmailOf(User)).Queue(Mailable);
  Auth.Fire(aeResetLinkSent, User);
  Result := psResetLinkSent;
end;

function TPasswordBroker.TokenExists(User: TAuthenticatable; const Token: string): Boolean;
var
  Stored: string;
  CreatedAt: TDateTime;
begin
  Result := StoredToken(EmailOf(User), Stored, CreatedAt) and (CreatedAt + FExpire / 86400 > AppNow()) and
    (Length(Token) = 64) and Hash.Check(Token, Stored);
end;

procedure TPasswordBroker.DeleteToken(User: TAuthenticatable);
begin
  Db.Table(FTable).Where('email', EmailOf(User)).Delete;
end;

function TPasswordBroker.Reset(const Credentials: array of TDbValue): TPasswordStatus;
begin
  Result := Reset(Credentials, nil);
end;

function TPasswordBroker.Reset(const Credentials: array of TDbValue; Save: TPasswordSaver): TPasswordStatus;
var
  User: TAuthenticatable;
  Token, NewPassword, Stored, Hashed: string;
  CreatedAt: TDateTime;
  Tx: TTransaction;
begin
  User := FindUser(Credentials, Token, NewPassword);
  if NewPassword = '' then raise EAuth.Create('Password.Reset without the new password: validate first');
  if User = nil then
  begin
    WasteTime;
    Exit(psInvalidUser);
  end;
  if not StoredToken(EmailOf(User), Stored, CreatedAt) or (CreatedAt + FExpire / 86400 <= AppNow()) then
  begin
    WasteTime;
    Exit(psInvalidToken);
  end;
  if (Length(Token) <> 64) or not Hash.Check(Token, Stored) then Exit(psInvalidToken);

  Hashed := '';
  if Save = nil then Hashed := Hash.Make(NewPassword);
  Tx := Db.BeginTransaction;
  try
    { whoever deletes the row is the one using the token: two simultaneous requests cannot both succeed }
    if Db.Table(FTable).Where('email', EmailOf(User)).Where('token', Stored).Delete <> 1 then
    begin
      Tx.Rollback;
      Exit(psInvalidToken);
    end;
    if Save <> nil then Save(User, NewPassword)
    else if not Users.UpdateAttributes(User, [Users.PasswordColumn, Hashed]) then raise EAuth.Create('The new password was not saved');
    Tx.Commit;
  except
    Tx.Rollback;
    raise;
  end;
  Auth.Fire(aePasswordReset, User);
  Result := psPasswordReset;
end;

function TPasswordBroker.DeleteExpired: Int64;
begin
  Result := Db.Table(FTable).Where('created_at', '<', AppNow() - FExpire / 86400).Delete;
end;

{ ---------- TEmailVerification ---------- }

const
  VerifiedColumn = 'email_verified_at';

function VerifiableProvider(User: TAuthenticatable): TUserProvider;
begin
  Result := Auth.ProviderOf(User);
  { without the column, "unknown" must not become "verified" }
  if not Result.HasAttribute(User, VerifiedColumn) then
    raise EAuth.CreateFmt('%s does not have %s: declare the property in the model to use email verification', [User.ClassName, VerifiedColumn]);
end;

function EmailHash(Provider: TUserProvider; User: TAuthenticatable): string;
begin
  Result := SHA1Print(SHA1String(Provider.GetAttribute(User, 'email').AsText));
end;

function TEmailVerification.VerificationUrl(User: TAuthenticatable): string;
var
  Provider: TUserProvider;
begin
  if VerifyUrlUsing <> nil then Exit(VerifyUrlUsing(User));
  Provider := VerifiableProvider(User);
  Result := Clermont.Routing.Url.TemporarySignedRoute('verification.verify', Now + ConfigInt('auth.verification.expire', 60) / 1440,
    ['id', Provider.GetAuthIdentifier(User), 'hash', EmailHash(Provider, User)]);
end;

procedure TEmailVerification.SendNotification(User: TAuthenticatable);
var
  Link, Email: string;
  Mailable: TMailable;
  EmailMail: TVerifyEmailMail;
begin
  Link := VerificationUrl(User);
  Email := Auth.ProviderOf(User).GetAttribute(User, 'email').AsText;
  if VerifyMailUsing <> nil then Mailable := VerifyMailUsing(User, Link)
  else
  begin
    EmailMail := TVerifyEmailMail.Create;
    EmailMail.Url := Link;
    Mailable := EmailMail;
  end;
  Mail.ToAddress(Email).Queue(Mailable);
end;

function TEmailVerification.HasVerifiedEmail(User: TAuthenticatable): Boolean;
begin
  Result := not VerifiableProvider(User).GetAttribute(User, VerifiedColumn).IsNull;
end;

function TEmailVerification.MarkEmailAsVerified(User: TAuthenticatable): Boolean;
begin
  if HasVerifiedEmail(User) then Exit(False);
  Result := VerifiableProvider(User).UpdateAttributes(User, [VerifiedColumn, AppNow()]);
  if Result then Auth.Fire(aeVerified, User);
end;

function TEmailVerification.MarkEmailAsUnverified(User: TAuthenticatable): Boolean;
begin
  Result := VerifiableProvider(User).UpdateAttributes(User, [VerifiedColumn, DbNull]);
end;

function TEmailVerification.Fulfill(Request: TRequest): TAuthenticatable;
var
  Provider: TUserProvider;
begin
  { the route should also have the signed middleware, but forgetting it must not open the door }
  if not Clermont.Routing.Url.HasValidSignature(Request, []) then
    Abort(403, Trans('http.invalid_signature'));
  Provider := Auth.Provider(Config('auth.verification.provider', 'users'));
  Result := Provider.FindById(Request.Route('id'));
  { the email changed after sending: this link proves nothing about the new one }
  if (Result = nil) or not HashEquals(EmailHash(Provider, Result), Request.Route('hash')) then
    Abort(403, Trans('http.invalid_signature'));
  MarkEmailAsVerified(Result);
end;

{ ---------- messages ---------- }

function EscapeHtml(const Text: string): string;
begin
  Result := StringReplace(Text, '&', '&amp;', [rfReplaceAll]);
  Result := StringReplace(Result, '<', '&lt;', [rfReplaceAll]);
  Result := StringReplace(Result, '>', '&gt;', [rfReplaceAll]);
  Result := StringReplace(Result, '"', '&quot;', [rfReplaceAll]);
  Result := StringReplace(Result, '''', '&#39;', [rfReplaceAll]);
end;

procedure TAuthMail.Compose(const Title, Intro, ActionText, Url: string; const Footer: array of string);
var
  Other, Part, Trouble: string;
  I: Integer;
begin
  Trouble := Trans('mail.trouble');
  Other := '<div style="font-family:Arial,sans-serif;max-width:560px;margin:auto;color:#222">' +
    '<h1 style="font-size:20px">' + EscapeHtml(Title) + '</h1><p>' + EscapeHtml(Intro) + '</p>' +
    '<p style="margin:28px 0"><a href="' + EscapeHtml(Url) + '" style="background:#1a1a1a;color:#fff;padding:12px 20px;' +
    'border-radius:6px;text-decoration:none">' + EscapeHtml(ActionText) + '</a></p>';
  Part := Title + #10#10 + Intro + #10#10 + Url + #10;
  for I := 0 to High(Footer) do
  begin
    Other := Other + '<p>' + EscapeHtml(Footer[I]) + '</p>';
    Part := Part + #10 + Footer[I] + #10;
  end;
  Other := Other + '<p style="font-size:12px;color:#666">' + EscapeHtml(Trouble) + '<br>' + EscapeHtml(Url) + '</p></div>';
  Subject(Title).Html(Other).Text(Part);
end;

procedure TResetPasswordMail.Build;
begin
  Compose(Trans('passwords.mail_subject'),
    Trans('passwords.mail_intro'),
    Trans('passwords.mail_action'), Url,
    [StringReplace(Trans('passwords.mail_expire'), ':count', IntToStr(ExpireMinutes), []),
     Trans('passwords.mail_ignore')]);
end;

procedure TVerifyEmailMail.Build;
begin
  Compose(Trans('verification.mail_subject'),
    Trans('verification.mail_intro'),
    Trans('verification.mail_action'), Url,
    [Trans('verification.mail_ignore')]);
end;

{ ---------- middleware and command ---------- }

class function TEnsureEmailIsVerified.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  User: TAuthenticatable;
begin
  Result := nil;
  User := Request.User();
  if (User = nil) or not Verification.HasVerifiedEmail(User) then
    Abort(403, Trans('auth.unverified'));
end;

function TClearResetsCommand.Signature: string;
begin
  Result := 'auth:clear-resets {name? : Entry in auth.passwords}';
end;

function TClearResetsCommand.Description: string;
begin
  Result := 'Delete expired password reset tokens';
end;

function TClearResetsCommand.Handle: Integer;
begin
  Info(IntToStr(Password.Broker(Argument('name')).DeleteExpired) + ' token(s) deleted.');
  Result := 0;
end;

type
  TPasswordServiceProvider = class(TServiceProvider)
  public
    procedure Register; override;
  end;

procedure TPasswordServiceProvider.Register;
begin
  Middlewares.Alias('verified', TEnsureEmailIsVerified);
  Cli.Add(TClearResetsCommand);
end;

procedure FreeBrokers;
var
  I: Integer;
begin
  for I := 0 to High(Brokers) do Brokers[I].Free;
  Brokers := nil;
end;

initialization
  InitCriticalSection(Lock);
  Verification := TEmailVerification.Create;
  App.Provider(TPasswordServiceProvider);

finalization
  FreeBrokers;
  FreeAndNil(Verification);
  DoneCriticalSection(Lock);

end.
