unit AuthTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, TestCase;

type
  TAuthTest = class(TTestCase)
  published
    procedure TestRegisterReturnsWorkingToken;
    procedure TestRegisterRejectsTakenEmail;
    procedure TestLogin;
    procedure TestWrongPassword;
    procedure TestLogoutDeletesTheToken;
    procedure TestWithoutToken;
  end;

implementation

uses
  UserFactory;

procedure TAuthTest.TestRegisterReturnsWorkingToken;
var
  Token: string;
begin
  Token := PostJson('/api/register', ['name', 'Anna', 'email', 'anna@example.com', 'password', 'secret-123',
    'password_confirmation', 'secret-123']).AssertCreated.JsonStr('token');
  WithToken(Token).GetJson('/api/user')
    .AssertOk
    .AssertJsonPath('email', 'anna@example.com')
    .AssertJsonMissingPath('password');
end;

procedure TAuthTest.TestRegisterRejectsTakenEmail;
begin
  TUserFactory.New.Create(['email', 'anna@example.com']);
  PostJson('/api/register', ['name', 'Anna', 'email', 'anna@example.com', 'password', 'secret-123',
    'password_confirmation', 'secret-123']).AssertUnprocessable.AssertJsonValidationErrors(['email']);
end;

procedure TAuthTest.TestLogin;
begin
  TUserFactory.New.Create(['email', 'anna@example.com']);
  PostJson('/api/login', ['email', 'anna@example.com', 'password', 'secret-123'])
    .AssertOk
    .AssertJsonStructure(['token', 'user.{id,name,email}']);
end;

procedure TAuthTest.TestWrongPassword;
begin
  TUserFactory.New.Create(['email', 'anna@example.com']);
  PostJson('/api/login', ['email', 'anna@example.com', 'password', 'other'])
    .AssertUnprocessable
    .AssertJsonValidationErrors(['email']);
end;

procedure TAuthTest.TestLogoutDeletesTheToken;
var
  Token: string;
begin
  TUserFactory.New.Create(['email', 'anna@example.com']);
  Token := PostJson('/api/login', ['email', 'anna@example.com', 'password', 'secret-123']).JsonStr('token');
  WithToken(Token).PostJson('/api/logout').AssertNoContent;
  AssertDatabaseCount('personal_access_tokens', 0);
end;

procedure TAuthTest.TestWithoutToken;
begin
  GetJson('/api/user').AssertUnauthorized;
end;

initialization
  RegisterTest(TAuthTest);

end.
