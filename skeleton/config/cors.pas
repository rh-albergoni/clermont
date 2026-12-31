unit Cors;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  { Comma-separated lists }
  Config.Put('cors.paths', 'api/*');
  Config.Put('cors.allowed_methods', '*');
  Config.Put('cors.allowed_origins', Env('CORS_ALLOWED_ORIGINS', '*'));
  { with a wildcard: https://*.example.com }
  Config.Put('cors.allowed_origins_patterns', '');
  Config.Put('cors.allowed_headers', '*');
  Config.Put('cors.exposed_headers', '');
  Config.Put('cors.max_age', 0);
  Config.Put('cors.supports_credentials', False);
end;

initialization
  ConfigFile('cors', Load);

end.
