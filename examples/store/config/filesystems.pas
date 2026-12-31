unit Filesystems;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  { local (storage/app/private), public (storage/app/public) or s3 }
  Config.Put('filesystems.default', Env('FILESYSTEM_DISK', 'local'));
  { empty bucket = s3 off }
  Config.Put('filesystems.s3.key', Env('AWS_ACCESS_KEY_ID'));
  Config.Put('filesystems.s3.secret', Env('AWS_SECRET_ACCESS_KEY'));
  Config.Put('filesystems.s3.region', Env('AWS_DEFAULT_REGION', 'us-east-1'));
  Config.Put('filesystems.s3.bucket', Env('AWS_BUCKET'));
  Config.Put('filesystems.s3.url', Env('AWS_URL'));
  { another compatible service (MinIO, R2...) }
  Config.Put('filesystems.s3.endpoint', Env('AWS_ENDPOINT'));
  Config.Put('filesystems.s3.use_path_style_endpoint', EnvBool('AWS_USE_PATH_STYLE_ENDPOINT'));
end;

initialization
  ConfigFile('filesystems', Load);

end.
