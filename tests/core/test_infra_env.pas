{ ConfigureFromEnv of each module, with a reader in place of the environment (the same hook Clermont.Config will use) }
program test_infra_env;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif} SysUtils, Classes, Process, Clermont.Scope, Clermont.Support, Clermont.Encryption, Clermont.Hash, Clermont.Redis, Clermont.Cache, Clermont.Cache.Database,
  Clermont.RateLimiter, Clermont.Log, Clermont.Storage, Clermont.Storage.S3, Clermont.Mail, Clermont.Db, Clermont.Db.MySql, InfraKit;

var
  Vars: TStringList;
  Dir, Name: string;
  Server: TProcess;

function Read(const Name, Default: string): string;
begin
  Result := Vars.Values[Name];
  if Result = '' then Result := Default;
end;

procedure WrongStore;
begin
  Vars.Values['CACHE_STORE'] := 'nothing';
  Cache.ConfigureFromEnv;
end;

procedure WrongPort;
begin
  Vars.Values['REDIS_PORT'] := 'abc';
  Redis.ConfigureFromEnv;
end;

begin
  Dir := TempDir('env');
  Vars := TStringList.Create;
  Server := Spawn('/usr/bin/redis-server', ['--port', '18261', '--bind', '127.0.0.1', '--appendonly', 'no', '--dir', Dir, '--logfile', Dir + '/r.log']);
  try
    WaitPort(18261);
    BeginScope;
    EnvReader := @Read;
    Vars.Values['APP_NAME'] := 'My Store';
    Vars.Values['APP_KEY'] := TEncrypter.GenerateKey;
    Vars.Values['APP_URL'] := 'https://api.store.test:8443/';
    Vars.Values['BCRYPT_ROUNDS'] := '5';
    Vars.Values['REDIS_HOST'] := '127.0.0.1';
    Vars.Values['REDIS_PORT'] := '18261';
    Vars.Values['CACHE_STORE'] := 'redis';
    Vars.Values['CACHE_PATH'] := Dir + '/cache';
    Vars.Values['CACHE_LIMITER'] := 'array';
    Vars.Values['LOG_PATH'] := Dir + '/logs/clermont.log';
    Vars.Values['LOG_STACK'] := 'single,daily';
    Vars.Values['LOG_LEVEL'] := 'warning';
    Vars.Values['APP_ENV'] := 'local';
    Vars.Values['STORAGE_PATH'] := Dir + '/storage';
    Vars.Values['AWS_BUCKET'] := 'bucket';
    Vars.Values['AWS_ACCESS_KEY_ID'] := 'k';
    Vars.Values['AWS_SECRET_ACCESS_KEY'] := 's';
    Vars.Values['MAIL_MAILER'] := 'array';
    Vars.Values['MAIL_PORT'] := '465';
    Vars.Values['MAIL_FROM_ADDRESS'] := 'store@store.test';

    Crypt.ConfigureFromEnv;
    Same(Crypt.Decrypt(Crypt.Encrypt('x')), 'x', 'APP_KEY');
    Hash.ConfigureFromEnv;
    SameInt(Hash.Info(Hash.Make('a')).Rounds, 5, 'BCRYPT_ROUNDS');
    Redis.ConfigureFromEnv;
    Cache.ConfigureFromEnv;
    Cache.Put('a', 1);
    Ok((Cache.Get('a').AsInt = 1) and (Redis.Connection('cache').Command(['EXISTS', 'my-store-database-my-store-cache-a']).Int = 1), 'CACHE_STORE=redis, prefix and cache database');
    Cache.Store('file').Put('b', 2);
    Ok((Cache.Store('file').Get('b').AsInt = 2) and DirectoryExists(Dir + '/cache'), 'CACHE_PATH');
    RateLimiter.ConfigureFromEnv;
    RateLimiter.Hit('z');
    Ok((Cache.Store('array').Get('limiter:z').AsInt = 1) and Cache.Missing('limiter:z'), 'CACHE_LIMITER');
    { the real database }
    for Name in TStringArray.Create('DB_HOST', 'DB_PORT', 'DB_DATABASE', 'DB_USERNAME', 'DB_PASSWORD') do
      Vars.Values[Name] := GetEnvironmentVariable(Name);
    Db.ConfigureFromEnv;
    Db.Execute('DROP TABLE IF EXISTS cache');
    Db.Execute(CacheTableSql);
    Vars.Values['CACHE_STORE'] := 'database';
    Cache.ConfigureFromEnv;
    Cache.Forget('e');
    Ok(Cache.Add('e', 3, 60) and (Cache.Get('e').AsInt = 3), 'CACHE_STORE=database');
    Db.Execute('DROP TABLE cache');
    Log.ConfigureFromEnv;
    Log.Info('no');
    Log.Error('yes');
    Log.FlushAll;
    Ok(Str.Contains(Capture('/bin/cat', [Dir + '/logs/clermont.log']), 'local.ERROR: yes') and
      not Str.Contains(Capture('/bin/cat', [Dir + '/logs/clermont.log']), 'no') and
      FileExists(Dir + '/logs/clermont-' + Carbon.Now.ToDateString + '.log'), 'LOG_STACK, LOG_LEVEL and APP_ENV');
    Storage.ConfigureFromEnv;
    Storage.Put('x.txt', '1');
    Ok(FileExists(Dir + '/storage/app/private/x.txt') and (Storage.Disk('public').Url('a.png') = 'https://api.store.test:8443/storage/a.png') and
      (Storage.Disk('s3').Path('k') = 'k'), 'STORAGE_PATH, APP_URL and AWS_*');
    Mail.ConfigureFromEnv;
    Mail.ToAddress('a@b.test').Send(TMailable.Create.Subject('s').Text('t'));
    Ok((Mail.SentItem(0).Message.From = 'store@store.test') and (Mail.Mailer('smtp').Config.Encryption = 'smtps') and
      (Mail.Config.EhloDomain = 'api.store.test'), 'MAIL_*');
    Raises(@WrongStore, ECache, 'unknown CACHE_STORE');
    Raises(@WrongPort, EConvertError, 'invalid number in .env', 'REDIS_PORT');
    EndScope;
  finally
    EnvReader := nil;
    Stop(Server);
    Vars.Free;
  end;
  Finish;
end.
