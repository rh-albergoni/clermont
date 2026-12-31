{ Queued email: Mail.Queue and Mail.Later now create a job. Adding this unit to the app's uses is enough.
  The message is already built (MIME); the job only delivers it. }
unit Clermont.Queue.Mail;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Queue;

type
  { To change attempts, backoff or connection for all of them: Queue.Route(TSendQueuedMail, 'emails') and the worker options }
  TSendQueuedMail = class(TJob)
  private
    FPayload: string;
  public
    procedure Configure; override;
    procedure Handle; override;
  published
    property Payload: string read FPayload write FPayload;
  end;

implementation

uses
  Clermont.Mail;

procedure TSendQueuedMail.Configure;
begin
  { mail servers often reject temporarily (greylisting) }
  Tries := 5;
  Backoff := [10, 60, 300, 900];
end;

procedure TSendQueuedMail.Handle;
begin
  try
    Mail.SendPayload(FPayload);
  except
    { permanent rejection: retrying only hurts the sender's reputation }
    on E: EMailTransport do
    begin
      if E.Permanent then Fail(E);
      raise;
    end;
  end;
end;

procedure Enqueue(const Payload, QueueName: string; DelaySeconds: Int64);
var
  QueuedMail: TSendQueuedMail;
begin
  QueuedMail := TSendQueuedMail.Create;
  QueuedMail.FPayload := Payload;
  { 'default' is the default of Mail.Queue: let the connection and the routes choose }
  if QueueName <> 'default' then QueuedMail.QueueName := QueueName;
  QueuedMail.DelaySeconds := DelaySeconds;
  QueuedMail.Dispatch;
end;

initialization
  RegisterJob([TSendQueuedMail]);
  MailQueueHook := @Enqueue;

end.
