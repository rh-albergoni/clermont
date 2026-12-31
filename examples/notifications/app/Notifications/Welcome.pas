unit Welcome;

{$mode delphi}{$H+}

interface

uses
  Clermont.Contracts, Clermont.Json, Clermont.Mail, Clermont.Queue, Clermont.Notifications;

type
  { ShouldQueue: each channel becomes a job, so the request does not wait for the email }
  TWelcome = class(TNotification, ShouldQueue)
  public
    function Via(Notifiable: TObject): TStringArray; override;
    function ToMail(Notifiable: TObject): TMailable; override;
    function ToArray(Notifiable: TObject): TJson; override;
  end;

implementation

uses
  Clermont.Config, User;

function TWelcome.Via(Notifiable: TObject): TStringArray;
begin
  Result := ['mail', 'database'];
end;

function TWelcome.ToMail(Notifiable: TObject): TMailable;
begin
  Result := TMailMessage.Create
    .Subject('Welcome!')
    .Greeting('Hello, ' + TUser(Notifiable).Name + '!')
    .Line('Your account is ready.')
    .Action('Open the app', Config('app.url'));
end;

{ what goes in the data column of the notifications table }
function TWelcome.ToArray(Notifiable: TObject): TJson;
begin
  Result := Obj(['title', 'Welcome!', 'text', 'Your account is ready.']);
end;

initialization
  RegisterNotification([TWelcome]);

end.
