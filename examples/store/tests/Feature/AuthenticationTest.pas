unit AuthenticationTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, TestCase;

type
  TAuthenticationTest = class(TTestCase)
  published
    procedure TestLoginReturnsWorkingToken;
    procedure TestWrongPassword;
    procedure TestSignupDoesNotCreateAdmin;
    procedure TestLogoutDeletesToken;
    procedure TestWithoutToken;
  end;

implementation

uses
  UserFactory;

procedure TAuthenticationTest.TestLoginReturnsWorkingToken;
var
  Token: string;
begin
  TUserFactory.New.Create(['email', 'anna@store.test']);
  Token := PostJson('/api/login', ['email', 'anna@store.test', 'password', 'store-password']).AssertOk.JsonStr('token');
  WithToken(Token).GetJson('/api/user').AssertOk.AssertJsonPath('email', 'anna@store.test').AssertJsonMissingPath('password');
end;

procedure TAuthenticationTest.TestWrongPassword;
begin
  TUserFactory.New.Create(['email', 'anna@store.test']);
  PostJson('/api/login', ['email', 'anna@store.test', 'password', 'other'])
    .AssertUnprocessable
    .AssertJsonValidationErrors(['email']);
end;

procedure TAuthenticationTest.TestSignupDoesNotCreateAdmin;
begin
  PostJson('/api/register', ['name', 'Beth', 'email', 'beth@store.test', 'password', 'secret-123',
    'password_confirmation', 'secret-123', 'admin', True]).AssertCreated;
  AssertDatabaseHas('users', ['email', 'beth@store.test', 'admin', False]);
end;

procedure TAuthenticationTest.TestLogoutDeletesToken;
var
  Token: string;
begin
  TUserFactory.New.Create(['email', 'anna@store.test']);
  Token := PostJson('/api/login', ['email', 'anna@store.test', 'password', 'store-password']).JsonStr('token');
  WithToken(Token).PostJson('/api/logout').AssertNoContent;
  AssertDatabaseCount('personal_access_tokens', 0);
end;

procedure TAuthenticationTest.TestWithoutToken;
begin
  GetJson('/api/customers').AssertUnauthorized.AssertJsonPath('message', 'You need to sign in.');
end;

initialization
  RegisterTest(TAuthenticationTest);

end.
