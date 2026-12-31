unit WelcomeTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, TestCase;

type
  TWelcomeTest = class(TTestCase)
  published
    procedure TestNewUserIsNotified;
    procedure TestReadsAndMarksAsRead;
    procedure TestNotificationsBelongToOneUser;
  end;

implementation

uses
  SysUtils, Clermont.Notifications, User, UserFactory, Welcome;

procedure TWelcomeTest.TestNewUserIsNotified;
begin
  Notification.Fake;
  PostJson('/api/users', ['name', 'Anna', 'email', 'anna@example.com']).AssertCreated;
  Notification.AssertSentTo(TUser.First, TWelcome, 1);
end;

{ nothing fake here: the email goes to the array mailer and the rest to the database }
procedure TWelcomeTest.TestReadsAndMarksAsRead;
var
  Path: string;
begin
  Path := '/api/users/' + IntToStr(PostJson('/api/users', ['name', 'Anna', 'email', 'anna@example.com']).JsonInt('id')) + '/notifications';
  GetJson(Path).AssertOk.AssertJsonCount(1).AssertJsonPath('0.data.title', 'Welcome!');
  PostJson(Path + '/read').AssertOk.AssertJsonPath('marked', 1);
  GetJson(Path).AssertJsonCount(0);
end;

procedure TWelcomeTest.TestNotificationsBelongToOneUser;
var
  Other: TUser;
begin
  Other := TUserFactory.New.Create;
  PostJson('/api/users', ['name', 'Anna', 'email', 'anna@example.com']).AssertCreated;
  GetJson('/api/users/' + IntToStr(Other.Id) + '/notifications').AssertOk.AssertJsonCount(0);
end;

initialization
  RegisterTest(TWelcomeTest);

end.
