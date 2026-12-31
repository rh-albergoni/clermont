unit Logging;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  { stack, single, daily, stderr, stdout, slack, null }
  Config.Put('logging.default', Env('LOG_CHANNEL', 'stack'));
  { stack channels, separated by commas }
  Config.Put('logging.stack', Env('LOG_STACK', 'single'));
  Config.Put('logging.level', Env('LOG_LEVEL', 'debug'));
  Config.Put('logging.path', StoragePath('logs/clermont.log'));
  { daily: days kept }
  Config.Put('logging.days', EnvInt('LOG_DAILY_DAYS', 14));
  Config.Put('logging.slack.url', Env('LOG_SLACK_WEBHOOK_URL'));
end;

initialization
  ConfigFile('logging', Load);

end.
