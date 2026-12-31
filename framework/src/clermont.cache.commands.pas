{ cache:clear and cache:forget. Included with Clermont.Providers }
unit Clermont.Cache.Commands;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Config, Clermont.Console, Clermont.Cache;

type
  TCacheClearCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TCacheForgetCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

implementation

{ '' = the default. The array lives in each process's memory: the server's cannot be reached from here }
function PickStore(Command: TCommand; const Name: string): TCacheRepository;
var
  Real: string;
begin
  Real := Name;
  if Real = '' then Real := Config('cache.default', Env('CACHE_STORE', 'array'));
  if Real = 'array' then
    Command.Warn('The "array" cache lives in the memory of each process: the server''s is only cleared by a restart.');
  if Name = '' then Exit(Cache);
  try
    Result := Cache.Store(Name);
  except
    on E: ECache do raise EConsole.Create(E.Message);
  end;
end;

function TCacheClearCommand.Signature: string;
begin
  Result := 'cache:clear {store? : Cache name; the default is CACHE_STORE} {--tags= : Only these tags, separated by commas}';
end;

function TCacheClearCommand.Description: string;
begin
  Result := 'Clear the cache';
end;

function TCacheClearCommand.Handle: Integer;
var
  Store: TCacheRepository;
begin
  Store := PickStore(Self, Argument('store'));
  if Option('tags') <> '' then Store := Store.Tags(Option('tags').Split([',']));
  Store.Flush;
  Info('Cache cleared.');
  Result := 0;
end;

function TCacheForgetCommand.Signature: string;
begin
  Result := 'cache:forget {key : Key} {store? : Cache name; the default is CACHE_STORE}';
end;

function TCacheForgetCommand.Description: string;
begin
  Result := 'Delete a key from the cache';
end;

function TCacheForgetCommand.Handle: Integer;
begin
  PickStore(Self, Argument('store')).Forget(Argument('key'));
  Info('The key ' + Argument('key') + ' was deleted from the cache.');
  Result := 0;
end;

initialization
  Cli.Add([TCacheClearCommand, TCacheForgetCommand]);

end.
