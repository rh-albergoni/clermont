unit Cache;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  { array (memory of this process), file, database, redis, null }
  Config.Put('cache.default', Env('CACHE_STORE', 'file'));
  { separates this app from others on the same Redis; empty = app name }
  Config.Put('cache.prefix', Env('CACHE_PREFIX'));
  { limit of the array cache, in MB }
  Config.Put('cache.array_mb', EnvInt('CACHE_ARRAY_MB', 64));
  { cache used by throttle; empty = the default. With more than one server, use redis }
  Config.Put('cache.limiter', Env('CACHE_LIMITER'));
end;

initialization
  ConfigFile('cache', Load);

end.
