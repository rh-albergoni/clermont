{ Commands that only touch project files. They work in the app binary and in the clermont tool,
  which runs them without compiling anything: key:generate, env, down, up. }
unit Clermont.Commands.Local;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Base64, mormot.core.os, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Lang, Clermont.Console;

type
  TKeyGenerateCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TEnvCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TDownCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TUpCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TLangPublishCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

procedure RegisterLocalCommands;
{ new key in the 'base64:...' format }
function NewAppKey: string;
{ writes NAME=value to .env, preserving the rest of the file }
procedure SetEnvValue(const FileName, Name, Value: string);
{ writes the whole file or nothing }
procedure WriteFile(const FileName, Text: string);
function ReadFile(const FileName: string): string;

implementation

procedure RegisterLocalCommands;
begin
  Cli.Add([TKeyGenerateCommand, TEnvCommand, TDownCommand, TUpCommand, TLangPublishCommand]);
end;

function ReadFile(const FileName: string): string;
var
  S: TStringStream;
begin
  S := TStringStream.Create('');
  try
    S.LoadFromFile(FileName);
    Result := S.DataString;
  finally
    S.Free;
  end;
end;

procedure WriteFile(const FileName, Text: string);
var
  F: TFileStream;
  Temp: string;
begin
  Temp := FileName + '.tmp' + IntToStr(GetProcessID);
  F := TFileStream.Create(Temp, fmCreate);
  try
    if Text <> '' then F.WriteBuffer(Text[1], Length(Text));
  finally
    F.Free;
  end;
  {$ifdef windows}DeleteFile(FileName);{$endif}
  if not RenameFile(Temp, FileName) then
  begin
    DeleteFile(Temp);
    raise EConsole.Create('Could not write ' + FileName);
  end;
end;

function NewAppKey: string;
var
  Bytes: string;
begin
  Bytes := '';
  SetLength(Bytes, 32);
  if not FillSystemRandom(Pointer(Bytes), 32, True) then
    raise EConsole.Create('The system did not provide secure random numbers');
  Result := 'base64:' + EncodeStringBase64(Bytes);
end;

procedure SetEnvValue(const FileName, Name, Value: string);
var
  L: TStringList;
  I: Integer;
  Found: Boolean;
begin
  L := TStringList.Create;
  try
    L.LineBreak := #10;
    L.LoadFromFile(FileName);
    Found := False;
    for I := 0 to L.Count - 1 do
      if Copy(L[I], 1, Length(Name) + 1) = Name + '=' then
      begin
        L[I] := Name + '=' + Value;
        Found := True;
      end;
    if not Found then L.Add(Name + '=' + Value);
    WriteFile(FileName, L.Text);
  finally
    L.Free;
  end;
end;

{ ---- key:generate ---- }

function TKeyGenerateCommand.Signature: string;
begin
  Result := 'key:generate {--show : Only show the key, without saving it} {--force : Do not ask, even in production}';
end;

function TKeyGenerateCommand.Description: string;
begin
  Result := 'Generate the APP_KEY in .env';
end;

function TKeyGenerateCommand.Handle: Integer;
var
  Key, FileName: string;
begin
  Key := NewAppKey;
  if HasOption('show') then
  begin
    Line(Key);
    Exit(0);
  end;
  FileName := BasePath('.env');
  if not FileExists(FileName) then Fail('Could not find ' + FileName + '. Copy .env.example to .env');
  if (Env('APP_KEY') <> '') and not HasOption('force') then
  begin
    Warn('An APP_KEY already exists. Changing it invalidates signed URLs and everything encrypted with it.');
    if not Confirm('Replace it anyway?') then Exit(1);
  end;
  SetEnvValue(FileName, 'APP_KEY', Key);
  Info('APP_KEY saved to .env.');
  Result := 0;
end;

{ ---- env ---- }

function TEnvCommand.Signature: string;
begin
  Result := 'env';
end;

function TEnvCommand.Description: string;
begin
  Result := 'Show the current environment (APP_ENV)';
end;

function TEnvCommand.Handle: Integer;
begin
  Info('Environment: ' + Env('APP_ENV', 'production'));
  Result := 0;
end;

{ ---- lang:publish ---- }

function TLangPublishCommand.Signature: string;
begin
  Result := 'lang:publish';
end;

function TLangPublishCommand.Description: string;
begin
  Result := 'Write the framework messages to lang/, so you can edit them';
end;

function TLangPublishCommand.Handle: Integer;
var
  N: Integer;
begin
  N := Lang.Publish(BasePath('lang'));
  Info(IntToStr(N) + ' file(s) written to lang/. Existing ones were left as they were.');
  Result := 0;
end;

{ ---- down / up ---- }

function DownFile: string;
begin
  Result := StoragePath('framework/down');
end;

function TDownCommand.Signature: string;
begin
  Result := 'down {--retry= : Seconds for the Retry-After header} {--refresh= : Seconds for the Refresh header}' +
    ' {--secret= : Requests that send X-Maintenance-Secret with this value still get in}' +
    ' {--with-secret : Generate a random secret} {--status=503 : Response status} {--except=* : Allowed paths, e.g. api/status}';
end;

function TDownCommand.Description: string;
begin
  Result := 'Put the API in maintenance mode';
end;

function TDownCommand.Handle: Integer;
var
  J, L: TJson;
  S, Secret_: string;
begin
  J := TJson.New(jkObject);
  if HasOption('retry') then J.Put('retry', OptionInt('retry'));
  if HasOption('refresh') then J.Put('refresh', OptionInt('refresh'));
  if (OptionInt('status') < 400) or (OptionInt('status') > 599) then Fail('--status must be between 400 and 599');
  J.Put('status', OptionInt('status'));
  Secret_ := Option('secret');
  if HasOption('with-secret') then
  begin
    Secret_ := Copy(NewAppKey, 8, 32);
    Secret_ := StringReplace(StringReplace(Secret_, '+', 'x', [rfReplaceAll]), '/', 'y', [rfReplaceAll]);
  end;
  if Secret_ <> '' then J.Put('secret', Secret_);
  L := TJson.New(jkArray);
  for S in OptionList('except') do L.Add('', TJson.New(jkString, S));
  J.Put('except', L);
  if not ForceDirectories(ExtractFilePath(DownFile)) then Fail('Could not create ' + ExtractFilePath(DownFile));
  WriteFile(DownFile, ObjectToJson(J));
  Info('The API is in maintenance mode.');
  if HasOption('with-secret') then Line('To get in anyway: X-Maintenance-Secret: ' + Secret_);
  Result := 0;
end;

function TUpCommand.Signature: string;
begin
  Result := 'up';
end;

function TUpCommand.Description: string;
begin
  Result := 'Bring the API out of maintenance mode';
end;

function TUpCommand.Handle: Integer;
begin
  Result := 0;
  if not FileExists(DownFile) then
  begin
    Info('The API is already up.');
    Exit;
  end;
  if not DeleteFile(DownFile) then Fail('Could not delete ' + DownFile);
  Info('The API is back up.');
end;

end.
