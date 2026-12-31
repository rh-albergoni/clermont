{ Connects the framework modules to the app config: log, cache, redis, limits, files, email, hash, encryption, database and queues.
  Just add it to the bootstrap uses. A minimal app can leave this unit out. }
unit Clermont.Providers;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Support, Clermont.Config, Clermont.Log, Clermont.Redis, Clermont.Cache, Clermont.Cache.Database, Clermont.Cache.Commands, Clermont.RateLimiter,
  Clermont.Storage, Clermont.Storage.S3, Clermont.Mail, Clermont.Hash, Clermont.Encryption, Clermont.Exceptions, Clermont.Throttle, Clermont.App, Clermont.Database,
  { queues, events, scheduler and notifications register themselves }
  Clermont.Queue.Database, Clermont.Queue.Redis, Clermont.Queue.Mail, Clermont.Queue.Commands, Clermont.Events, Clermont.Schedule, Clermont.Notifications;

type
  TFrameworkServiceProvider = class(TServiceProvider)
  public
    procedure Register; override;
  end;

implementation

const
  { Modules ask for settings by environment variable name; here it becomes the key in the
    config/*.pas files. Missing key = the variable itself }
  Map: array[0..97] of string = (
    'APP_ENV', 'app.env', 'APP_NAME', 'app.name', 'APP_URL', 'app.url', 'APP_KEY', 'app.key',
    'APP_PREVIOUS_KEYS', 'app.previous_keys', 'APP_CIPHER', 'app.cipher', 'BCRYPT_ROUNDS', 'app.bcrypt_rounds',
    'LOG_CHANNEL', 'logging.default', 'LOG_STACK', 'logging.stack', 'LOG_LEVEL', 'logging.level', 'LOG_PATH', 'logging.path',
    'LOG_DAILY_DAYS', 'logging.days', 'LOG_SLACK_WEBHOOK_URL', 'logging.slack.url', 'LOG_SLACK_USERNAME', 'logging.slack.username',
    'CACHE_STORE', 'cache.default', 'CACHE_PREFIX', 'cache.prefix', 'CACHE_PATH', 'cache.path', 'CACHE_ARRAY_MB', 'cache.array_mb',
    'CACHE_LIMITER', 'cache.limiter',
    'REDIS_URL', 'database.redis.url', 'REDIS_HOST', 'database.redis.host', 'REDIS_PORT', 'database.redis.port',
    'REDIS_USERNAME', 'database.redis.username', 'REDIS_PASSWORD', 'database.redis.password', 'REDIS_DB', 'database.redis.database',
    'REDIS_CACHE_DB', 'database.redis.cache_database', 'REDIS_PREFIX', 'database.redis.prefix', 'REDIS_POOL', 'database.redis.pool',
    'FILESYSTEM_DISK', 'filesystems.default', 'STORAGE_PATH', 'filesystems.root', 'AWS_ACCESS_KEY_ID', 'filesystems.s3.key',
    'AWS_SECRET_ACCESS_KEY', 'filesystems.s3.secret', 'AWS_DEFAULT_REGION', 'filesystems.s3.region', 'AWS_BUCKET', 'filesystems.s3.bucket',
    'AWS_URL', 'filesystems.s3.url', 'AWS_ENDPOINT', 'filesystems.s3.endpoint',
    'AWS_USE_PATH_STYLE_ENDPOINT', 'filesystems.s3.use_path_style_endpoint',
    'MAIL_MAILER', 'mail.default', 'MAIL_HOST', 'mail.host', 'MAIL_PORT', 'mail.port', 'MAIL_USERNAME', 'mail.username',
    'MAIL_PASSWORD', 'mail.password', 'MAIL_SCHEME', 'mail.scheme', 'MAIL_EHLO_DOMAIN', 'mail.ehlo_domain',
    'MAIL_FROM_ADDRESS', 'mail.from.address', 'MAIL_FROM_NAME', 'mail.from.name', 'MAIL_ALWAYS_TO', 'mail.always_to',
    'REDIS_TLS', 'database.redis.tls', 'REDIS_CA_FILE', 'database.redis.ca_file');

function ReadSetting(const Name, Default: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Length(Map) div 2 - 1 do
    if Map[I * 2] = Name then Result := Config(Map[I * 2 + 1]);
  if Result = '' then Result := Env(Name);
  if Result <> '' then Exit;
  Result := Default;
  { default paths are relative to the project folder, not to the folder the program was called from }
  if (Copy(Result, 1, 7) = 'storage') and ((Name = 'LOG_PATH') or (Name = 'CACHE_PATH') or (Name = 'STORAGE_PATH')) then
    Result := BasePath(Result);
end;

procedure WriteLog(const Level, Msg: string);
begin
  Log.Write(LogLevelOf(Level), Msg);
end;

procedure FlushLog;
begin
  Log.FlushAll;
end;

procedure TFrameworkServiceProvider.Register;
begin
  EnvReader := @ReadSetting;
  if Config('app.timezone', Env('APP_TIMEZONE')) <> '' then Carbon.SetTimezone(Config('app.timezone', Env('APP_TIMEZONE')));
  { Number follows app.locale, like Carbon; UseLocale and UseCurrency change it }
  Carbon.SetLocale(Config('app.locale', 'en'));
  Number.UseLocale(Config('app.locale', 'en'));
  if Config('app.locale', 'en') = 'pt_BR' then Number.UseCurrency('BRL');
  Log.ConfigureFromEnv;
  LogHook := @WriteLog;
  App.Terminating(@FlushLog);
  if (ReadSetting('CACHE_STORE', '') = 'redis') or (ReadSetting('REDIS_HOST', '') + ReadSetting('REDIS_URL', '') <> '') then
    Redis.ConfigureFromEnv;
  Cache.ConfigureFromEnv;
  RateLimiter.ConfigureFromEnv;
  Storage.ConfigureFromEnv;
  Mail.ConfigureFromEnv;
  Hash.ConfigureFromEnv;
  if Config('app.key') <> '' then Crypt.ConfigureFromEnv;
end;

initialization
  App.Provider(TFrameworkServiceProvider);

end.
