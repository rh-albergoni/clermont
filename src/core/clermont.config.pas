{ .env, Env() and Config(). Everything is read at boot; once the server is up, it is read-only, with no locks. }
unit Clermont.Config;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Clermont.Contracts;

type
  EConfig = class(Exception);
  TConfigLoader = procedure;
  { copy of all keys, for the tests }
  TConfigState = record
    Keys, Values: array of string;
    Count: Integer;
  end;

  TConfig = class
  private
    FKeys, FValues: array of string; { hash table; '' = free }
    FCount: Integer;
    FNames: TStringArray;
    FLoaders: array of TConfigLoader;
    FLoaded: Integer;
    FFrozen: Boolean;
    function Slot(const Key: string): Integer;
    procedure Rehash(Size: Integer);
    procedure Store(const Key, Value: string);
  public
    { sets a key. Only at boot (config/*.pas, providers) and in tests }
    procedure Put(const Key, Value: string); overload;
    procedure Put(const Key: string; Value: Int64); overload;
    procedure Put(const Key: string; Value: Boolean); overload;
    { list: stored separated by commas; read it with ConfigList }
    procedure Put(const Key: string; const Values: array of string); overload;
    function Has(const Key: string): Boolean;
    function Get(const Key: string; const Default: string = ''): string;
    { existing keys that start with Prefix, in alphabetical order }
    function Keys(const Prefix: string = ''): TStringArray;
    { runs the registered config files that have not been read yet }
    procedure Load;
    { from here on Put raises an error: other threads are reading }
    procedure Freeze;
    procedure Unfreeze;
    function Snapshot: TConfigState;
    procedure Restore(const ConfigState: TConfigState);
  end;

{ config/x.pas calls this in its initialization: ConfigFile('x', Load) }
procedure ConfigFile(const Name: string; Loader: TConfigLoader);

function Config: TConfig; overload;
function Config(const Key: string; const Default: string = ''): string; overload;
function ConfigInt(const Key: string; Default: Int64 = 0): Int64;
function ConfigBool(const Key: string; Default: Boolean = False): Boolean;
function ConfigList(const Key: string): TStringArray;

{ Variable from the environment or .env. The system environment wins over the file }
function Env(const Name: string; const Default: string = ''): string;
function EnvInt(const Name: string; Default: Int64 = 0): Int64;
function EnvBool(const Name: string; Default: Boolean = False): Boolean;

{ Reads a .env. Override: replaces what was already read from another file }
procedure LoadEnv(const FileName: string; Override: Boolean = False);
{ same format, from text }
procedure ParseEnv(const Text: string; Override: Boolean = False);

{ project folder, with a trailing slash }
function BasePath(const Path: string = ''): string;
function StoragePath(const Path: string = ''): string;
function DatabasePath(const Path: string = ''): string;
procedure SetBasePath(const Path: string);

{ 'true', '1', 'on', 'yes' }
function IsTrue(const Text: string): Boolean;
{ splits on commas, trimming spaces and dropping empty items }
function SplitList(const Text: string): TStringArray;

implementation

var
  Instance: TConfig;
  EnvVars: TStringList;
  EnvReady: Boolean = False;
  Base: string = '';

function IsTrue(const Text: string): Boolean;
begin
  case LowerCase(Text) of
    '1', 'true', 'on', 'yes', '(true)': Result := True;
  else
    Result := False;
  end;
end;

function SplitList(const Text: string): TStringArray;
var
  I, Start, Count: Integer;
  Item: string;
begin
  Result := nil;
  Count := 0;
  Start := 1;
  for I := 1 to Length(Text) + 1 do
    if (I > Length(Text)) or (Text[I] = ',') then
    begin
      Item := Trim(Copy(Text, Start, I - Start));
      Start := I + 1;
      if Item = '' then Continue;
      SetLength(Result, Count + 1);
      Result[Count] := Item;
      Inc(Count);
    end;
end;

{ ---------- folders ---------- }

function IsProject(const Dir: string): Boolean;
begin
  Result := FileExists(Dir + 'clermont') or FileExists(Dir + '.env') or FileExists(Dir + 'bootstrap/app.pas');
end;

function FindBase: string;
var
  I: Integer;
begin
  Result := GetEnvironmentVariable('APP_BASE_PATH');
  if Result <> '' then Exit(IncludeTrailingPathDelimiter(ExpandFileName(Result)));
  Result := IncludeTrailingPathDelimiter(GetCurrentDir);
  if IsProject(Result) then Exit;
  Result := ExtractFilePath(ExpandFileName(ParamStr(0)));
  for I := 1 to 4 do
  begin
    if IsProject(Result) then Exit;
    Result := ExtractFilePath(ExcludeTrailingPathDelimiter(Result));
    if Result = '' then Break;
  end;
  Result := IncludeTrailingPathDelimiter(GetCurrentDir);
end;

function BasePath(const Path: string): string;
begin
  if Base = '' then Base := FindBase;
  Result := Base + Path;
end;

function StoragePath(const Path: string): string;
begin
  Result := BasePath('storage/') + Path;
end;

function DatabasePath(const Path: string): string;
begin
  Result := BasePath('database/') + Path;
end;

procedure SetBasePath(const Path: string);
begin
  Base := IncludeTrailingPathDelimiter(ExpandFileName(Path));
end;

{ ---------- .env ---------- }

function EnvIndex(const Name: string): Integer;
begin
  Result := EnvVars.IndexOfName(Name);
end;

function LookupEnv(const Name: string; out Value: string): Boolean;
var
  Index: Integer;
begin
  Value := GetEnvironmentVariable(Name);
  if Value <> '' then Exit(True);
  Index := EnvIndex(Name);
  Result := Index >= 0;
  if Result then Value := EnvVars.ValueFromIndex[Index];
end;

procedure ParseEnv(const Text: string; Override: Boolean);
var
  Cursor, Start: PChar;
  Name, Value: string;
  Line: Integer;

  procedure Fail(const Why: string);
  begin
    raise EConfig.CreateFmt('.env, line %d: %s', [Line, Why]);
  end;

  procedure SkipLine;
  begin
    while not (Cursor^ in [#0, #10]) do Inc(Cursor);
  end;

  { ${NAME}: uses what has already been read; an unknown one stays as is }
  procedure Interpolate;
  var
    Stop: PChar;
    Text, Key: string;
  begin
    Stop := Cursor + 2;
    while Stop^ in ['A'..'Z', 'a'..'z', '0'..'9', '_', '.'] do Inc(Stop);
    if Stop^ <> '}' then
    begin
      Value := Value + Cursor^;
      Inc(Cursor);
      Exit;
    end;
    SetString(Key, Cursor + 2, Stop - Cursor - 2);
    if LookupEnv(Key, Text) then Value := Value + Text
    else Value := Value + '${' + Key + '}';
    Cursor := Stop + 1;
  end;

begin
  Cursor := PChar(Text);
  Line := 1;
  if (Cursor^ = #$EF) and (Cursor[1] = #$BB) and (Cursor[2] = #$BF) then Inc(Cursor, 3);
  while Cursor^ <> #0 do
  begin
    while Cursor^ in [' ', #9, #13] do Inc(Cursor);
    if Cursor^ = #10 then
    begin
      Inc(Cursor);
      Inc(Line);
      Continue;
    end;
    if Cursor^ = #0 then Break;
    if Cursor^ = '#' then
    begin
      SkipLine;
      Continue;
    end;
    if (StrLComp(Cursor, 'export', 6) = 0) and (Cursor[6] in [' ', #9]) then
    begin
      Inc(Cursor, 6);
      while Cursor^ in [' ', #9] do Inc(Cursor);
    end;
    Start := Cursor;
    while Cursor^ in ['A'..'Z', 'a'..'z', '0'..'9', '_', '.'] do Inc(Cursor);
    SetString(Name, Start, Cursor - Start);
    while Cursor^ in [' ', #9] do Inc(Cursor);
    if (Name = '') or (Cursor^ <> '=') then Fail('expected NAME=value');
    Inc(Cursor);
    while Cursor^ in [' ', #9] do Inc(Cursor);
    Value := '';
    case Cursor^ of
      '''':
        begin
          Inc(Cursor);
          Start := Cursor;
          while not (Cursor^ in [#0, '''']) do
          begin
            if Cursor^ = #10 then Inc(Line);
            Inc(Cursor);
          end;
          if Cursor^ = #0 then Fail('missing closing quote for ' + Name);
          SetString(Value, Start, Cursor - Start);
          Inc(Cursor);
        end;
      '"':
        begin
          Inc(Cursor);
          while not (Cursor^ in [#0, '"']) do
            if Cursor^ = '\' then
            begin
              case Cursor[1] of
                'n': Value := Value + #10;
                'r': Value := Value + #13;
                't': Value := Value + #9;
                '"', '\', '$': Value := Value + Cursor[1];
                #0: Fail('missing closing quote for ' + Name);
              else
                Value := Value + '\' + Cursor[1];
              end;
              Inc(Cursor, 2);
            end
            else if (Cursor^ = '$') and (Cursor[1] = '{') then Interpolate
            else
            begin
              if Cursor^ = #10 then Inc(Line);
              Value := Value + Cursor^;
              Inc(Cursor);
            end;
          if Cursor^ = #0 then Fail('missing closing quote for ' + Name);
          Inc(Cursor);
        end;
    else
      while not (Cursor^ in [#0, #10, #13]) do
      begin
        { a comment only counts after a space: password#123 is a value }
        if (Cursor^ = '#') and ((Value = '') or (Cursor[-1] in [' ', #9])) then Break;
        if (Cursor^ = '$') and (Cursor[1] = '{') then Interpolate
        else
        begin
          Value := Value + Cursor^;
          Inc(Cursor);
        end;
      end;
      Value := TrimRight(Value);
      case LowerCase(Value) of
        'null', '(null)', 'empty', '(empty)': Value := '';
      end;
    end;
    while Cursor^ in [' ', #9, #13] do Inc(Cursor);
    if Cursor^ = '#' then SkipLine;
    if not (Cursor^ in [#0, #10]) then Fail('text after the value of ' + Name);
    if EnvIndex(Name) < 0 then EnvVars.Add(Name + '=' + Value)
    else if Override then EnvVars.Strings[EnvIndex(Name)] := Name + '=' + Value;
  end;
end;

procedure LoadEnv(const FileName: string; Override: Boolean);
var
  Stream: TStringStream;
begin
  Stream := TStringStream.Create('');
  try
    Stream.LoadFromFile(FileName);
    ParseEnv(Stream.DataString, Override);
  finally
    Stream.Free;
  end;
end;

{ APP_ENV from the system picks .env.testing etc. }
procedure ReadyEnv;
var
  Name: string;
begin
  if EnvReady then Exit;
  EnvReady := True;
  Name := GetEnvironmentVariable('APP_ENV');
  if (Name <> '') and FileExists(BasePath('.env.' + Name)) then LoadEnv(BasePath('.env.' + Name))
  else if FileExists(BasePath('.env')) then LoadEnv(BasePath('.env'));
end;

function Env(const Name: string; const Default: string): string;
begin
  ReadyEnv;
  if not LookupEnv(Name, Result) then Result := Default;
end;

function EnvInt(const Name: string; Default: Int64): Int64;
var
  Text: string;
begin
  Text := Env(Name);
  if Text = '' then Exit(Default);
  if not TryStrToInt64(Text, Result) then
    raise EConfig.CreateFmt('%s must be an integer in .env', [Name]);
end;

function EnvBool(const Name: string; Default: Boolean): Boolean;
var
  Text: string;
begin
  Text := Env(Name);
  if Text = '' then Result := Default else Result := IsTrue(Text);
end;

{ ---------- TConfig ---------- }

function TConfig.Slot(const Key: string): Integer;
var
  Hash: Cardinal;
  I: Integer;
begin
  Hash := 2166136261;
  for I := 1 to Length(Key) do
    Hash := Cardinal((Hash xor Ord(Key[I])) * QWord(16777619));
  Result := Hash and Cardinal(High(FKeys));
  while (FKeys[Result] <> '') and (FKeys[Result] <> Key) do
    Result := (Result + 1) and High(FKeys);
end;

procedure TConfig.Rehash(Size: Integer);
var
  OldKeys, OldValues: array of string;
  I, Seconds: Integer;
begin
  OldKeys := FKeys;
  OldValues := FValues;
  FKeys := nil;
  FValues := nil;
  SetLength(FKeys, Size);
  SetLength(FValues, Size);
  for I := 0 to High(OldKeys) do
    if OldKeys[I] <> '' then
    begin
      Seconds := Slot(OldKeys[I]);
      FKeys[Seconds] := OldKeys[I];
      FValues[Seconds] := OldValues[I];
    end;
end;

procedure TConfig.Store(const Key, Value: string);
var
  Size: Integer;
begin
  if FFrozen then
    raise EConfig.Create('Config.Put can only be used at boot: ' + Key);
  if Key = '' then raise EConfig.Create('Config.Put without a key');
  if (FCount + 1) * 2 > Length(FKeys) then Rehash(Length(FKeys) * 2);
  Size := Slot(Key);
  if FKeys[Size] = '' then Inc(FCount);
  FKeys[Size] := Key;
  FValues[Size] := Value;
end;

procedure TConfig.Put(const Key, Value: string);
begin
  Store(Key, Value);
end;

procedure TConfig.Put(const Key: string; Value: Int64);
begin
  Store(Key, IntToStr(Value));
end;

procedure TConfig.Put(const Key: string; Value: Boolean);
begin
  if Value then Store(Key, 'true') else Store(Key, 'false');
end;

procedure TConfig.Put(const Key: string; const Values: array of string);
var
  I: Integer;
  Text: string;
begin
  Text := '';
  for I := 0 to High(Values) do
  begin
    if I > 0 then Text := Text + ',';
    Text := Text + Values[I];
  end;
  Store(Key, Text);
end;

function TConfig.Has(const Key: string): Boolean;
begin
  Result := (Key <> '') and (FKeys[Slot(Key)] <> '');
end;

function TConfig.Get(const Key: string; const Default: string): string;
var
  Size: Integer;
begin
  Size := Slot(Key);
  if FKeys[Size] = '' then Result := Default else Result := FValues[Size];
end;

function TConfig.Keys(const Prefix: string): TStringArray;
var
  Lines: TStringList;
  I: Integer;
begin
  Result := nil;
  Lines := TStringList.Create;
  try
    for I := 0 to High(FKeys) do
      if (FKeys[I] <> '') and (Copy(FKeys[I], 1, Length(Prefix)) = Prefix) then Lines.Add(FKeys[I]);
    Lines.Sort;
    SetLength(Result, Lines.Count);
    for I := 0 to Lines.Count - 1 do Result[I] := Lines[I];
  finally
    Lines.Free;
  end;
end;

procedure TConfig.Load;
var
  Index: Integer;
begin
  while FLoaded < Length(FLoaders) do
  begin
    Index := FLoaded;
    Inc(FLoaded);
    try
      FLoaders[Index]();
    except
      on E: Exception do
        raise EConfig.CreateFmt('config/%s.pas: %s', [FNames[Index], E.Message]);
    end;
  end;
end;

procedure TConfig.Freeze;
begin
  FFrozen := True;
end;

procedure TConfig.Unfreeze;
begin
  FFrozen := False;
end;

function TConfig.Snapshot: TConfigState;
begin
  Result.Keys := Copy(FKeys);
  Result.Values := Copy(FValues);
  Result.Count := FCount;
end;

procedure TConfig.Restore(const ConfigState: TConfigState);
begin
  FKeys := Copy(ConfigState.Keys);
  FValues := Copy(ConfigState.Values);
  FCount := ConfigState.Count;
end;

procedure ConfigFile(const Name: string; Loader: TConfigLoader);
var
  Size: Integer;
begin
  Size := Length(Instance.FLoaders);
  SetLength(Instance.FLoaders, Size + 1);
  SetLength(Instance.FNames, Size + 1);
  Instance.FLoaders[Size] := Loader;
  Instance.FNames[Size] := Name;
end;

function Config: TConfig;
begin
  Result := Instance;
end;

function Config(const Key: string; const Default: string): string;
begin
  Result := Instance.Get(Key, Default);
end;

function ConfigInt(const Key: string; Default: Int64): Int64;
var
  Text: string;
begin
  Text := Instance.Get(Key);
  if Text = '' then Exit(Default);
  if not TryStrToInt64(Text, Result) then
    raise EConfig.CreateFmt('The %s setting must be an integer', [Key]);
end;

function ConfigBool(const Key: string; Default: Boolean): Boolean;
var
  Text: string;
begin
  Text := Instance.Get(Key);
  if Text = '' then Result := Default else Result := IsTrue(Text);
end;

function ConfigList(const Key: string): TStringArray;
begin
  Result := SplitList(Instance.Get(Key));
end;

initialization
  Instance := TConfig.Create;
  Instance.Rehash(256);
  EnvVars := TStringList.Create;
  EnvVars.CaseSensitive := True;

finalization
  Instance.Free;
  EnvVars.Free;

end.
