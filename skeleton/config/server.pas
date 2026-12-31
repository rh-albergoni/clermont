{ Built-in HTTP server. }
unit Server;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  { 0.0.0.0 serves the network; prefer 127.0.0.1 with nginx in front }
  Config.Put('server.host', Env('SERVER_HOST', '127.0.0.1'));
  Config.Put('server.port', EnvInt('SERVER_PORT', 8000));
  { requests running at the same time; increase it if they spend a lot of time waiting for the database }
  Config.Put('server.threads', EnvInt('SERVER_THREADS', 16));
  { bytes }
  Config.Put('server.max_body', EnvInt('SERVER_MAX_BODY', 2 * 1024 * 1024));
  Config.Put('server.max_files', 20);
  Config.Put('server.max_input_vars', 1000);
  { seconds }
  Config.Put('server.keep_alive', 30);
  Config.Put('server.shutdown_timeout', 10);
end;

initialization
  ConfigFile('server', Load);

end.
