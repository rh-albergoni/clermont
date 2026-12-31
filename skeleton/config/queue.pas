unit Queue;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  { database, redis, sync (right away, no worker), deferred (after the response, in this process) or null }
  Config.Put('queue.default', Env('QUEUE_CONNECTION', 'database'));

  Config.Put('queue.connections.database.driver', 'database');
  Config.Put('queue.connections.database.queue', Env('DB_QUEUE', 'default'));
  { seconds until a job with no response goes back to the queue. Must be greater than the worker's --timeout }
  Config.Put('queue.connections.database.retry_after', EnvInt('DB_QUEUE_RETRY_AFTER', 90));
  { True = every Dispatch inside a transaction waits for the commit }
  Config.Put('queue.connections.database.after_commit', False);

  Config.Put('queue.connections.redis.driver', 'redis');
  Config.Put('queue.connections.redis.connection', Env('REDIS_QUEUE_CONNECTION', 'default'));
  Config.Put('queue.connections.redis.queue', Env('REDIS_QUEUE', 'default'));
  Config.Put('queue.connections.redis.retry_after', EnvInt('REDIS_QUEUE_RETRY_AFTER', 90));
  { seconds to wait on redis for a new job, instead of sleeping for --sleep; 0 = off }
  Config.Put('queue.connections.redis.block_for', EnvInt('REDIS_QUEUE_BLOCK_FOR', 0));
  Config.Put('queue.connections.redis.after_commit', False);

  { database, or null to not keep failed jobs }
  Config.Put('queue.failed.driver', Env('QUEUE_FAILED_DRIVER', 'database'));
end;

initialization
  ConfigFile('queue', Load);

end.
