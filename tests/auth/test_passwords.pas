{ Password reset and e-mail verification: flow, expiry, reuse, races and tampered URLs }
program test_passwords;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Db, Clermont.Db.Driver, Clermont.Orm, Clermont.Hash, Clermont.Mail, Clermont.Encryption, Clermont.Support,
  Clermont.Console, Clermont.Http, Clermont.Routing, Clermont.App, Clermont.Auth, Clermont.Auth.Core, Clermont.Passwords, authkit;

type
  TC = class(TController)
  public
    function Check(ARequest: TRequest): TObject;
    function Open(ARequest: TRequest): TObject;
  end;
  TReset = class(TThread)
  public
    Code, Fresh: string;
    Right: Boolean;
    procedure Execute; override;
  end;

function TC.Check(ARequest: TRequest): TObject;
begin
  Result := Obj(['email', TUser(EmailVerification.Fulfill(ARequest)).Email]);
end;

function TC.Open(ARequest: TRequest): TObject;
begin
  Result := nil;
end;

procedure TReset.Execute;
begin
  BeginScope;
  try
    Right := Password.Reset(['email', 'race@x.com', 'token', Code, 'password', Fresh]) = psPasswordReset;
  except
    Right := False;
  end;
  EndScope;
  ReleaseThreadScope;
end;

procedure Routes;
var
  Value: TC;
begin
  Value := Route.Controller<TC>;
  { no signed middleware on purpose: Fulfill checks on its own }
  Route.Get('/email/verify/{id}/{hash}', Value.Check).Name('verification.verify');
  Route.Get('/com-signed/{id}/{hash}', Value.Check).Middleware('signed');
  Route.Get('/only-verified', Value.Open).Middleware(['auth', 'verified']);
end;

{ plain text of the last e-mail: the first part, in base64 }
function LastEmail: string;
begin
  Result := Mail.SentItem(Mail.Sent - 1).Message.Data;
  Result := Copy(Result, Pos('Content-Transfer-Encoding: base64', Result) + 37, MaxInt);
  Result := StringReplace(Copy(Result, 1, Pos(#13#10'--=', Result) - 1), #13#10, '', [rfReplaceAll]);
  Result := Str.FromBase64(Result);
end;

function After(const Date, Mark: string; Count: Integer): string;
begin
  Result := Copy(Date, Pos(Mark, Date) + Length(Mark), Count);
end;

procedure Passwords;
var
  Anna: TUser;
  Code, Saved, Other: string;
  Passed, I: Integer;
begin
  Anna := NewUser('anna@x.com');
  NewUser('beth@x.com');
  Check('send', Password.SendResetLink(['email', 'anna@x.com']) = psResetLinkSent);
  Code := After(LastEmail, '/password-reset/', 64);
  Check('code in the e-mail, sent to the registered address', (Length(Code) = 64) and (Mail.SentItem(0).Message.Recipients[0] = 'anna@x.com'), Code);
  Saved := Db.Scalar('SELECT token FROM password_reset_tokens WHERE email = ?', DbParams(['anna@x.com'])).AsText;
  Check('database stores only the hash', (Pos('$2y$', Saved) = 1) and Hash.Check(Code, Saved));
  Check('throttle', Password.SendResetLink(['email', 'anna@x.com']) = psResetThrottled);
  Check('e-mail that does not exist', (Password.SendResetLink(['email', 'no@x.com']) = psInvalidUser) and (Mail.Sent = 1));

  Check('wrong code', Password.Reset(['email', 'anna@x.com', 'token', StringOfChar('a', 64), 'password', 'fresh']) = psInvalidToken);
  Check('empty code', Password.Reset(['email', 'anna@x.com', 'token', '', 'password', 'fresh']) = psInvalidToken);
  Check('the hash does not work as a code', Password.Reset(['email', 'anna@x.com', 'token', Saved, 'password', 'fresh']) = psInvalidToken);
  Check('code from one user, e-mail from another', Password.Reset(['email', 'beth@x.com', 'token', Code, 'password', 'fresh']) = psInvalidToken);
  { bcrypt reads up to 72 bytes: extra characters at the end must not be ignored }
  Check('code with extra characters', Password.Reset(['email', 'anna@x.com', 'token', Code + 'x', 'password', 'fresh']) = psInvalidToken);
  Passed := 0;
  for I := 1 to 64 do
  begin
    Other := Code;
    if Other[I] = 'a' then Other[I] := 'b' else Other[I] := 'a';
    if Password.TokenExists(Anna, Other) then Inc(Passed);
  end;
  Check('each letter matters', Passed = 0);
  Check('reset', Password.Reset(['email', 'anna@x.com', 'token', Code, 'password', 'fresh']) = psPasswordReset);
  Check('password changed', Auth.Validate(['email', 'anna@x.com', 'password', 'fresh']) and not Auth.Validate(['email', 'anna@x.com', 'password', 'secret']));
  Check('only once', Password.Reset(['email', 'anna@x.com', 'token', Code, 'password', 'other']) = psInvalidToken);

  Code := Password.CreateToken(Anna);
  Db.Execute('UPDATE password_reset_tokens SET created_at = ? WHERE email = ?', [AppNow() - 61 / 1440, 'anna@x.com']);
  Check('expired', Password.Reset(['email', 'anna@x.com', 'token', Code, 'password', 'x']) = psInvalidToken);
  Check('auth:clear-resets', (Cli.Call('auth:clear-resets', []) = 0) and (Db.Scalar('SELECT COUNT(*) FROM password_reset_tokens', nil).AsInt = 0));
  Check('StatusText', Password.StatusText(psInvalidToken) = 'This link is no longer valid.');
end;

procedure Race;
var
  Workers: array[0..5] of TReset;
  I, RightList: Integer;
  Code: string;
begin
  Code := Password.CreateToken(NewUser('race@x.com'));
  for I := 0 to 5 do
  begin
    Workers[I] := TReset.Create(True);
    Workers[I].Code := Code;
    Workers[I].Fresh := 'password' + IntToStr(I);
  end;
  for I := 0 to 5 do Workers[I].Start;
  RightList := 0;
  for I := 0 to 5 do
  begin
    Workers[I].WaitFor;
    Inc(RightList, Ord(Workers[I].Right));
    Workers[I].Free;
  end;
  Check('6 concurrent resets with the same code: one succeeds', RightList = 1, IntToStr(RightList));
end;

procedure Emails;
var
  Anna, Beth: TUser;
  Link, Token: string;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Beth := TUser.Where('email', 'beth@x.com').First;
  Token := Anna.CreateToken('x').PlainTextToken;
  Check('verified blocks', (Ask('GET', '/api/only-verified', Token).Status = 403) and not EmailVerification.HasVerifiedEmail(Anna));
  EmailVerification.SendNotification(Anna);
  Check('e-mail with the link', Pos('/api/email/verify/' + IntToStr(Anna.Id) + '/', LastEmail) > 0);
  Link := Copy(EmailVerification.VerificationUrl(Anna), Length('http://localhost') + 1, 999);
  Check('no signature', Ask('GET', Copy(Link, 1, Pos('?', Link) - 1)).Status = 403);
  Check('tampered signature', Ask('GET', Copy(Link, 1, Length(Link) - 1) + 'g').Status = 403);
  Check('extended expiry', Ask('GET', StringReplace(Link, 'expires=1', 'expires=9', [])).Status = 403);
  Check('id of another user', Ask('GET', StringReplace(Link, '/verify/' + IntToStr(Anna.Id) + '/', '/verify/' + IntToStr(Beth.Id) + '/', [])).Status = 403);
  Check('extra parameter', Ask('GET', Link + '&x=1').Status = 403);
  Check('signature from another route', Ask('GET', StringReplace(Link, '/email/verify/', '/com-signed/', [])).Status = 403);
  Config.Put('auth.verification.expire', -1);
  Check('expired link', Ask('GET', Copy(EmailVerification.VerificationUrl(Anna), 17, 999)).Status = 403);
  Config.Put('auth.verification.expire', 60);
  Check('none of that confirmed', Anna.Fresh.EmailVerifiedAt.IsNull and Beth.Fresh.EmailVerifiedAt.IsNull);

  Anna.Email := 'anna2@x.com';
  Anna.Save;
  Check('e-mail changed after sending', Ask('GET', Link).Status = 403);
  Anna.Email := 'anna@x.com';
  Anna.Save;
  Check('right link', (Ask('GET', Link).Status = 200) and Anna.Fresh.EmailVerifiedAt.HasValue);
  Check('verified lets through', Ask('GET', '/api/only-verified', Token).Status = 204);
  Check('repeating does no harm', Ask('GET', Link).Status = 200);
  Check('model without the column raises instead of letting it through', Ask('GET', '/api/only-verified', TCustomer.New(['email', 'c@x.com', 'password', 'x']).CreateToken('x').PlainTextToken).Status = 500);
end;

begin
  Prepare;
  Config.Put('auth.passwords.users.provider', 'users');
  App.WithRouting(Routes);
  App.Boot;
  Mail.Fake;
  BeginScope;
  Passwords;
  Race;
  Emails;
  EndScope;
  Mail.Unfake;
  Finish;
end.
