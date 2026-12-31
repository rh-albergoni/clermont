unit Database;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  { mysql is the only driver. No database: leave DB_DATABASE empty }
  Config.Put('database.default', Env('DB_CONNECTION', 'mysql'));
  Config.Put('database.host', Env('DB_HOST', '127.0.0.1'));
  Config.Put('database.port', EnvInt('DB_PORT', 3306));
  Config.Put('database.database', Env('DB_DATABASE'));
  Config.Put('database.username', Env('DB_USERNAME'));
  Config.Put('database.password', Env('DB_PASSWORD'));
  { '' = no TLS; 'require' checks the certificate; 'insecure' does not }
  Config.Put('database.tls', Env('DB_TLS'));
  { connections open at the same time; ideally close to server.threads }
  Config.Put('database.pool', EnvInt('DB_POOL', 16));

  { empty host = Redis off }
  Config.Put('database.redis.host', Env('REDIS_HOST'));
  Config.Put('database.redis.port', EnvInt('REDIS_PORT', 6379));
  Config.Put('database.redis.username', Env('REDIS_USERNAME'));
  Config.Put('database.redis.password', Env('REDIS_PASSWORD'));
  Config.Put('database.redis.database', EnvInt('REDIS_DB', 0));
  Config.Put('database.redis.cache_database', EnvInt('REDIS_CACHE_DB', 1));
end;

initialization
  ConfigFile('database', Load);

end.
