unit Mail;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  { log (does not send, only logs), smtp or array }
  Config.Put('mail.default', Env('MAIL_MAILER', 'log'));
  Config.Put('mail.host', Env('MAIL_HOST', '127.0.0.1'));
  Config.Put('mail.port', EnvInt('MAIL_PORT', 587));
  Config.Put('mail.username', Env('MAIL_USERNAME'));
  Config.Put('mail.password', Env('MAIL_PASSWORD'));
  { '' = STARTTLS if available; tls = required; smtps = port 465 }
  Config.Put('mail.scheme', Env('MAIL_SCHEME'));
  Config.Put('mail.from.address', Env('MAIL_FROM_ADDRESS', 'no-reply@example.com'));
  Config.Put('mail.from.name', Env('MAIL_FROM_NAME', Env('APP_NAME', 'API')));
  { if set, every email goes only to this address (staging) }
  Config.Put('mail.always_to', Env('MAIL_ALWAYS_TO'));
end;

initialization
  ConfigFile('mail', Load);

end.
