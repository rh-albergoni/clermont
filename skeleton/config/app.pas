unit App;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  Config.Put('app.name', Env('APP_NAME', 'API'));
  { local, testing, production }
  Config.Put('app.env', Env('APP_ENV', 'production'));
  { shows error details in the response. Never turn it on in production }
  Config.Put('app.debug', EnvBool('APP_DEBUG', False));
  Config.Put('app.url', Env('APP_URL', 'http://localhost:8000'));
  Config.Put('app.timezone', Env('APP_TIMEZONE', 'UTC'));
  Config.Put('app.locale', Env('APP_LOCALE', 'en'));
  Config.Put('app.fallback_locale', Env('APP_FALLBACK_LOCALE', 'en'));
  { clermont key:generate }
  Config.Put('app.key', Env('APP_KEY'));
  { old keys, separated by commas: still accepted when checking what was already signed }
  Config.Put('app.previous_keys', Env('APP_PREVIOUS_KEYS'));
  { proxies allowed to report the real IP: '10.0.0.0/8,192.168.1.5' or '*' }
  Config.Put('app.trusted_proxies', Env('TRUSTED_PROXIES'));
end;

initialization
  ConfigFile('app', Load);

end.
