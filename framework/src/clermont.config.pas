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
    procedure Restore(const S: TConfigState);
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
function IsTrue(const S: string): Boolean;
{ splits on commas, trimming spaces and dropping empty items }
function SplitList(const S: string): TStringArray;

implementation

var
  Instance: TConfig;
  EnvVars: TStringList;
  EnvReady: Boolean = False;
  Base: string = '';

function IsTrue(const S: string): Boolean;
begin
  case LowerCase(S) of
    '1', 'true', 'on', 'yes', '(true)': Result := True;
  else
    Result := False;
  end;
end;

function SplitList(const S: string): TStringArray;
var
  I, Start, N: Integer;
  Item: string;
begin
  Result := nil;
  N := 0;
  Start := 1;
  for I := 1 to Length(S) + 1 do
    if (I > Length(S)) or (S[I] = ',') then
    begin
      Item := Trim(Copy(S, Start, I - Start));
      Start := I + 1;
      if Item = '' then Continue;
      SetLength(Result, N + 1);
      Result[N] := Item;
      Inc(N);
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
  I: Integer;
begin
  Value := GetEnvironmentVariable(Name);
  if Value <> '' then Exit(True);
  I := EnvIndex(Name);
  Result := I >= 0;
  if Result then Value := EnvVars.ValueFromIndex[I];
end;

procedure ParseEnv(const Text: string; Override: Boolean);
var
  P, Start: PChar;
  Name, Value: string;
  Line: Integer;

  procedure Fail(const Why: string);
  begin
    raise EConfig.CreateFmt('.env, line %d: %s', [Line, Why]);
  end;

  procedure SkipLine;
  begin
    while not (P^ in [#0, #10]) do Inc(P);
  end;

  { ${NAME}: uses what has already been read; an unknown one stays as is }
  procedure Interpolate;
  var
    Stop: PChar;
    V, Key: string;
  begin
    Stop := P + 2;
    while Stop^ in ['A'..'Z', 'a'..'z', '0'..'9', '_', '.'] do Inc(Stop);
    if Stop^ <> '}' then
    begin
      Value := Value + P^;
      Inc(P);
      Exit;
    end;
    SetString(Key, P + 2, Stop - P - 2);
    if LookupEnv(Key, V) then Value := Value + V
    else Value := Value + '${' + Key + '}';
    P := Stop + 1;
  end;

begin
  P := PChar(Text);
  Line := 1;
  if (P^ = #$EF) and (P[1] = #$BB) and (P[2] = #$BF) then Inc(P, 3);
  while P^ <> #0 do
  begin
    while P^ in [' ', #9, #13] do Inc(P);
    if P^ = #10 then
    begin
      Inc(P);
      Inc(Line);
      Continue;
    end;
    if P^ = #0 then Break;
    if P^ = '#' then
    begin
      SkipLine;
      Continue;
    end;
    if (StrLComp(P, 'export', 6) = 0) and (P[6] in [' ', #9]) then
    begin
      Inc(P, 6);
      while P^ in [' ', #9] do Inc(P);
    end;
    Start := P;
    while P^ in ['A'..'Z', 'a'..'z', '0'..'9', '_', '.'] do Inc(P);
    SetString(Name, Start, P - Start);
    while P^ in [' ', #9] do Inc(P);
    if (Name = '') or (P^ <> '=') then Fail('expected NAME=value');
    Inc(P);
    while P^ in [' ', #9] do Inc(P);
    Value := '';
    case P^ of
      '''':
        begin
          Inc(P);
          Start := P;
          while not (P^ in [#0, '''']) do
          begin
            if P^ = #10 then Inc(Line);
            Inc(P);
          end;
          if P^ = #0 then Fail('missing closing quote for ' + Name);
          SetString(Value, Start, P - Start);
          Inc(P);
        end;
      '"':
        begin
          Inc(P);
          while not (P^ in [#0, '"']) do
            if P^ = '\' then
            begin
              case P[1] of
                'n': Value := Value + #10;
                'r': Value := Value + #13;
                't': Value := Value + #9;
                '"', '\', '$': Value := Value + P[1];
                #0: Fail('missing closing quote for ' + Name);
              else
                Value := Value + '\' + P[1];
              end;
              Inc(P, 2);
            end
            else if (P^ = '$') and (P[1] = '{') then Interpolate
            else
            begin
              if P^ = #10 then Inc(Line);
              Value := Value + P^;
              Inc(P);
            end;
          if P^ = #0 then Fail('missing closing quote for ' + Name);
          Inc(P);
        end;
    else
      while not (P^ in [#0, #10, #13]) do
      begin
        { a comment only counts after a space: password#123 is a value }
        if (P^ = '#') and ((Value = '') or (P[-1] in [' ', #9])) then Break;
        if (P^ = '$') and (P[1] = '{') then Interpolate
        else
        begin
          Value := Value + P^;
          Inc(P);
        end;
      end;
      Value := TrimRight(Value);
      case LowerCase(Value) of
        'null', '(null)', 'empty', '(empty)': Value := '';
      end;
    end;
    while P^ in [' ', #9, #13] do Inc(P);
    if P^ = '#' then SkipLine;
    if not (P^ in [#0, #10]) then Fail('text after the value of ' + Name);
    if EnvIndex(Name) < 0 then EnvVars.Add(Name + '=' + Value)
    else if Override then EnvVars.Strings[EnvIndex(Name)] := Name + '=' + Value;
  end;
end;

procedure LoadEnv(const FileName: string; Override: Boolean);
var
  S: TStringStream;
begin
  S := TStringStream.Create('');
  try
    S.LoadFromFile(FileName);
    ParseEnv(S.DataString, Override);
  finally
    S.Free;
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
  S: string;
begin
  S := Env(Name);
  if S = '' then Exit(Default);
  if not TryStrToInt64(S, Result) then
    raise EConfig.CreateFmt('%s must be an integer in .env', [Name]);
end;

function EnvBool(const Name: string; Default: Boolean): Boolean;
var
  S: string;
begin
  S := Env(Name);
  if S = '' then Result := Default else Result := IsTrue(S);
end;

{ ---------- TConfig ---------- }

function TConfig.Slot(const Key: string): Integer;
var
  H: Cardinal;
  I: Integer;
begin
  H := 2166136261;
  for I := 1 to Length(Key) do
    H := Cardinal((H xor Ord(Key[I])) * QWord(16777619));
  Result := H and Cardinal(High(FKeys));
  while (FKeys[Result] <> '') and (FKeys[Result] <> Key) do
    Result := (Result + 1) and High(FKeys);
end;

procedure TConfig.Rehash(Size: Integer);
var
  OldKeys, OldValues: array of string;
  I, S: Integer;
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
      S := Slot(OldKeys[I]);
      FKeys[S] := OldKeys[I];
      FValues[S] := OldValues[I];
    end;
end;

procedure TConfig.Store(const Key, Value: string);
var
  S: Integer;
begin
  if FFrozen then
    raise EConfig.Create('Config.Put can only be used at boot: ' + Key);
  if Key = '' then raise EConfig.Create('Config.Put without a key');
  if (FCount + 1) * 2 > Length(FKeys) then Rehash(Length(FKeys) * 2);
  S := Slot(Key);
  if FKeys[S] = '' then Inc(FCount);
  FKeys[S] := Key;
  FValues[S] := Value;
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
  S: string;
begin
  S := '';
  for I := 0 to High(Values) do
  begin
    if I > 0 then S := S + ',';
    S := S + Values[I];
  end;
  Store(Key, S);
end;

function TConfig.Has(const Key: string): Boolean;
begin
  Result := (Key <> '') and (FKeys[Slot(Key)] <> '');
end;

function TConfig.Get(const Key: string; const Default: string): string;
var
  S: Integer;
begin
  S := Slot(Key);
  if FKeys[S] = '' then Result := Default else Result := FValues[S];
end;

function TConfig.Keys(const Prefix: string): TStringArray;
var
  L: TStringList;
  I: Integer;
begin
  Result := nil;
  L := TStringList.Create;
  try
    for I := 0 to High(FKeys) do
      if (FKeys[I] <> '') and (Copy(FKeys[I], 1, Length(Prefix)) = Prefix) then L.Add(FKeys[I]);
    L.Sort;
    SetLength(Result, L.Count);
    for I := 0 to L.Count - 1 do Result[I] := L[I];
  finally
    L.Free;
  end;
end;

procedure TConfig.Load;
var
  I: Integer;
begin
  while FLoaded < Length(FLoaders) do
  begin
    I := FLoaded;
    Inc(FLoaded);
    try
      FLoaders[I]();
    except
      on E: Exception do
        raise EConfig.CreateFmt('config/%s.pas: %s', [FNames[I], E.Message]);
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

procedure TConfig.Restore(const S: TConfigState);
begin
  FKeys := Copy(S.Keys);
  FValues := Copy(S.Values);
  FCount := S.Count;
end;

procedure ConfigFile(const Name: string; Loader: TConfigLoader);
var
  N: Integer;
begin
  N := Length(Instance.FLoaders);
  SetLength(Instance.FLoaders, N + 1);
  SetLength(Instance.FNames, N + 1);
  Instance.FLoaders[N] := Loader;
  Instance.FNames[N] := Name;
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
  S: string;
begin
  S := Instance.Get(Key);
  if S = '' then Exit(Default);
  if not TryStrToInt64(S, Result) then
    raise EConfig.CreateFmt('The %s setting must be an integer', [Key]);
end;

function ConfigBool(const Key: string; Default: Boolean): Boolean;
var
  S: string;
begin
  S := Instance.Get(Key);
  if S = '' then Result := Default else Result := IsTrue(S);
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
