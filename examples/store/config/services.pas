{ Addresses and keys of third-party services. }
unit Services;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config;

procedure Load;
begin
  { empty = TLocalCarrier, which makes up the tracking code }
  Config.Put('services.carrier.url', Env('CARRIER_URL'));
end;

initialization
  ConfigFile('services', Load);

end.
