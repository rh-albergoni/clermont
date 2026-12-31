unit Tokens;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  { minutes until any token expires, counted from creation; 0 = only tokens with expires_at expire }
  Config.Put('tokens.expiration', EnvInt('TOKENS_EXPIRATION', 0));
  { e.g. myapp_ - helps secret scanners find a token published by mistake }
  Config.Put('tokens.token_prefix', Env('TOKENS_TOKEN_PREFIX'));
  { last_used_at: whether to save it, and at most once every how many seconds (0 = on every request) }
  Config.Put('tokens.track_last_used_at', True);
  Config.Put('tokens.last_used_at_interval', 60);
end;

initialization
  ConfigFile('tokens', Load);

end.
