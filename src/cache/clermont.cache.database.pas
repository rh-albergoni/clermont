{ Database cache (cache and cache_locks tables). Including this unit in the program enables the 'database' driver. }
unit Clermont.Cache.Database;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Db, Clermont.Db.Driver, Clermont.Cache;

type
  { Uses its own pool and always runs outside a transaction: an application rollback does not undo counters
    or locks, and an open transaction does not read old values. }
  TDatabaseStore = class(TCacheStore)
  private
    FDb: TDatabase;
    FPrefix, FTable, FLocks, FKey, FValue, FExp, FOwner: string;
    FUpsert: string;
    FNextStore: TDatabaseStore;
    function FullKey(const Key: string): string;
    function Exec(const Sql: string; const Params: array of TDbValue): Int64;
    function Read(const Key: string; out Raw: string; out Expires: Int64): Boolean;
    function Swap(const Key, OldRaw: string; OldExp: Int64; const NewRaw: string; NewExp: Int64): Boolean;
    function Insert(const Table, Column, Key, Value: string; Expires: Int64): Boolean;
  public
    { Conns: connections in the cache pool }
    constructor Create(const Config: TDbConfig; const Prefix: string = ''; Conns: Integer = 4);
    destructor Destroy; override;
    function Get(const Key: string; out Value: TCacheValue): Boolean; override;
    procedure Put(const Key: string; const Value: TCacheValue; Seconds: Int64); override;
    function Add(const Key: string; const Value: TCacheValue; Seconds: Int64): Boolean; override;
    function Increment(const Key: string; Delta: Int64): Int64; override;
    function Pull(const Key: string; out Value: TCacheValue): Boolean; override;
    function Forget(const Key: string): Boolean; override;
    function Touch(const Key: string; Seconds: Int64): Boolean; override;
    procedure Flush; override;
    function Prune: Int64; override;
    function Hit(const Key: string; Delta, Max, Seconds: Int64; out Total, ResetMs: Int64): Boolean; override;
    procedure Peek(const Key: string; out Total, ResetMs: Int64); override;
    function Acquire(const Name, Owner: string; Seconds: Int64): Boolean; override;
    function Release(const Name, Owner: string): Boolean; override;
    function Refresh(const Name, Owner: string; Seconds: Int64): Boolean; override;
    function LockOwner(const Name: string): string; override;
    procedure ForceRelease(const Name: string); override;
    procedure FlushLocks; override;
  end;

implementation

uses
  mormot.crypt.core, Clermont.Support;

const
  Forever = 315360000; { 10 years }
  MaxSwaps = 500;

var
  Live: TDatabaseStore = nil; { list of the ones created, boot only }

type
  TPairSink = class(TDbSink)
  public
    Value: string;
    Expires: Int64;
    Got: Boolean;
    procedure Row(Cells: PDbCell); override;
  end;

procedure TPairSink.Row(Cells: PDbCell);
begin
  Value := CellToText(@Cells[0]);
  Expires := CellToInt(@Cells[1]);
  Got := True;
end;

function NowSec: Int64;
begin
  Result := ClockMs div 1000;
end;

function ExpiryOf(Seconds: Int64): Int64;
begin
  if (Seconds <= 0) or (Seconds > Forever) then Seconds := Forever;
  Result := NowSec + Seconds;
end;

{ the column is UTF-8 text: binary content is stored as base64 }
function Pack(const Value: TCacheValue): string;
begin
  Result := EncodeCacheValue(Value);
  if (Value.Kind = ckText) and (ValidUtf8(Result) <> Result) then Result := 'x:' + Str.ToBase64(Value.Text);
end;

function Unpack(const Text: string): TCacheValue;
begin
  if Copy(Text, 1, 2) = 'x:' then Result := Str.FromBase64(Copy(Text, 3, MaxInt))
  else Result := DecodeCacheValue(Text);
end;

constructor TDatabaseStore.Create(const Config: TDbConfig; const Prefix: string; Conns: Integer);
var
  Settings: TDbConfig;
  Dialect: TDbDialect;
begin
  Settings := Config;
  Settings.MaxConns := Conns;
  FDb := TDatabase.Create;
  FDb.Configure(Settings);
  FPrefix := Prefix;
  Dialect := FDb.Dialect;
  FTable := Dialect.Quote('cache');
  FLocks := Dialect.Quote('cache_locks');
  FKey := Dialect.Quote('key');
  FValue := Dialect.Quote('value');
  FExp := Dialect.Quote('expiration');
  FOwner := Dialect.Quote('owner');
  FUpsert := Dialect.UpsertTail([FKey], [FValue, FExp]);
  FNextStore := Live;
  Live := Self;
end;

destructor TDatabaseStore.Destroy;
var
  Proc: ^TDatabaseStore;
begin
  Proc := @Live;
  while (Proc^ <> nil) and (Proc^ <> Self) do Proc := @Proc^.FNextStore;
  if Proc^ = Self then Proc^ := FNextStore;
  FDb.Free;
  inherited Destroy;
end;

function TDatabaseStore.FullKey(const Key: string): string;
begin
  Result := FPrefix + Key;
  { MySQL ignores trailing spaces when comparing: 'x' and 'x ' would be the same item }
  if (Length(Result) > 200) or (Result = '') or (Result[Length(Result)] = ' ') or (ValidUtf8(Result) <> Result) then Result := FPrefix + 'sha256:' + Sha256(Key);
end;

{ each statement is its own transaction: on a deadlock it was rolled back and can be repeated }
function TDatabaseStore.Exec(const Sql: string; const Params: array of TDbValue): Int64;
var
  I: Integer;
begin
  for I := 1 to 20 do
    try
      Exit(FDb.Execute(Sql, Params));
    except
      on EDbDeadlock do
      begin
        if I = 20 then raise;
        Sleep(Random(I * 3) + 1);
      end;
    end;
  Result := 0;
end;

{ valid items only }
function TDatabaseStore.Read(const Key: string; out Raw: string; out Expires: Int64): Boolean;
var
  Sink: TPairSink;
  Reply: TDbResult;
begin
  Sink := TPairSink.Create;
  try
    FDb.Run(FDb.Dialect.Finish('SELECT ' + FValue + ', ' + FExp + ' FROM ' + FTable + ' WHERE ' + FKey + ' = ? AND ' + FExp + ' > ?'),
      DbParams([Key, NowSec]), Sink, Reply);
    Result := Sink.Got;
    Raw := Sink.Value;
    Expires := Sink.Expires;
  finally
    Sink.Free;
  end;
end;

{ saves only if nobody changed it since it was read }
function TDatabaseStore.Swap(const Key, OldRaw: string; OldExp: Int64; const NewRaw: string; NewExp: Int64): Boolean;
begin
  Result := Exec('UPDATE ' + FTable + ' SET ' + FValue + ' = ?, ' + FExp + ' = ? WHERE ' + FKey + ' = ? AND ' +
    FValue + ' = ? AND ' + FExp + ' = ?', [NewRaw, NewExp, Key, OldRaw, OldExp]) = 1;
end;

{ False if a valid one already exists; an expired one is replaced, atomically }
function TDatabaseStore.Insert(const Table, Column, Key, Value: string; Expires: Int64): Boolean;
begin
  try
    Exec('INSERT INTO ' + Table + ' (' + FKey + ', ' + Column + ', ' + FExp + ') VALUES (?, ?, ?)', [Key, Value, Expires]);
    Exit(True);
  except
    on EDbDuplicate do ;
  end;
  Result := Exec('UPDATE ' + Table + ' SET ' + Column + ' = ?, ' + FExp + ' = ? WHERE ' + FKey + ' = ? AND ' + FExp + ' <= ?',
    [Value, Expires, Key, NowSec]) = 1;
end;

function TDatabaseStore.Get(const Key: string; out Value: TCacheValue): Boolean;
var
  Raw: string;
  Finish: Int64;
begin
  Result := Read(FullKey(Key), Raw, Finish);
  if Result then Value := Unpack(Raw) else Value := CacheNull;
end;

procedure TDatabaseStore.Put(const Key: string; const Value: TCacheValue; Seconds: Int64);
begin
  Exec('INSERT INTO ' + FTable + ' (' + FKey + ', ' + FValue + ', ' + FExp + ') VALUES (?, ?, ?)' + FUpsert,
    [FullKey(Key), Pack(Value), ExpiryOf(Seconds)]);
end;

function TDatabaseStore.Add(const Key: string; const Value: TCacheValue; Seconds: Int64): Boolean;
begin
  Result := Insert(FTable, FValue, FullKey(Key), Pack(Value), ExpiryOf(Seconds));
end;

procedure Busy;
begin
  raise ECache.Create('Too much contention on the cache counter');
end;

procedure Pause(Attempt: Integer);
begin
  if Attempt > 3 then Sleep(Random(Attempt div 4 + 2));
end;

function TDatabaseStore.Increment(const Key: string; Delta: Int64): Int64;
var
  Name, Raw: string;
  Finish: Int64;
  Value: TCacheValue;
  I: Integer;
begin
  Name := FullKey(Key);
  for I := 1 to MaxSwaps do
  begin
    if Read(Name, Raw, Finish) then
    begin
      Value := Unpack(Raw);
      if Value.Kind <> ckInt then raise ECache.Create('The value of "' + EscapeControls(Key) + '" in the cache is not an integer');
      if ((Delta > 0) and (Value.Int > High(Int64) - Delta)) or ((Delta < 0) and (Value.Int < Low(Int64) - Delta)) then
        raise ECache.Create('The value of "' + EscapeControls(Key) + '" in the cache exceeded the limit');
      Result := Value.Int + Delta;
      if Swap(Name, Raw, Finish, IntToStr(Result), Finish) then Exit;
    end
    else if Insert(FTable, FValue, Name, IntToStr(Delta), ExpiryOf(0)) then Exit(Delta);
    Pause(I);
  end;
  Busy;
end;

function TDatabaseStore.Pull(const Key: string; out Value: TCacheValue): Boolean;
var
  Raw: string;
  Finish: Int64;
begin
  Value := CacheNull;
  if not Read(FullKey(Key), Raw, Finish) then Exit(False);
  { whoever deletes it gets it }
  Result := Exec('DELETE FROM ' + FTable + ' WHERE ' + FKey + ' = ? AND ' + FValue + ' = ? AND ' + FExp + ' = ?', [FullKey(Key), Raw, Finish]) = 1;
  if Result then Value := Unpack(Raw);
end;

function TDatabaseStore.Forget(const Key: string): Boolean;
begin
  Result := Exec('DELETE FROM ' + FTable + ' WHERE ' + FKey + ' = ?', [FullKey(Key)]) > 0;
end;

function TDatabaseStore.Touch(const Key: string; Seconds: Int64): Boolean;
begin
  Result := Exec('UPDATE ' + FTable + ' SET ' + FExp + ' = ? WHERE ' + FKey + ' = ? AND ' + FExp + ' > ?',
    [ExpiryOf(Seconds), FullKey(Key), NowSec]) = 1;
end;

function LikePrefix(const Text: string): string;
begin
  Result := StringReplace(Text, '\', '\\', [rfReplaceAll]);
  Result := StringReplace(Result, '%', '\%', [rfReplaceAll]);
  Result := StringReplace(Result, '_', '\_', [rfReplaceAll]) + '%';
end;

procedure TDatabaseStore.Flush;
begin
  if FPrefix = '' then Exec('DELETE FROM ' + FTable, [])
  else Exec('DELETE FROM ' + FTable + ' WHERE ' + FKey + ' LIKE ?', [LikePrefix(FPrefix)]);
end;

function TDatabaseStore.Prune: Int64;
begin
  Result := Exec('DELETE FROM ' + FTable + ' WHERE ' + FExp + ' <= ?', [NowSec]) +
    Exec('DELETE FROM ' + FLocks + ' WHERE ' + FExp + ' <= ?', [NowSec]);
end;

function TDatabaseStore.Hit(const Key: string; Delta, Max, Seconds: Int64; out Total, ResetMs: Int64): Boolean;
var
  Name, Raw: string;
  Finish: Int64;
  I: Integer;
begin
  Name := FullKey(Key);
  for I := 1 to MaxSwaps do
  begin
    if Read(Name, Raw, Finish) then
    begin
      Total := Unpack(Raw).AsInt;
      ResetMs := (Finish - NowSec) * 1000;
      Result := (Max <= 0) or (Total + Delta <= Max);
      if not Result then Exit;
      Inc(Total, Delta);
      if Swap(Name, Raw, Finish, IntToStr(Total), Finish) then Exit;
    end
    else
    begin
      Result := (Max <= 0) or (Delta <= Max);
      Total := 0;
      ResetMs := Seconds * 1000;
      if not Result or (Delta < 0) then Exit;
      Total := Delta;
      if Insert(FTable, FValue, Name, IntToStr(Delta), ExpiryOf(Seconds)) then Exit;
    end;
    Pause(I);
  end;
  Busy;
end;

procedure TDatabaseStore.Peek(const Key: string; out Total, ResetMs: Int64);
var
  Raw: string;
  Finish: Int64;
begin
  Total := 0;
  ResetMs := 0;
  if not Read(FullKey(Key), Raw, Finish) then Exit;
  Total := Unpack(Raw).AsInt;
  ResetMs := (Finish - NowSec) * 1000;
end;

function TDatabaseStore.Acquire(const Name, Owner: string; Seconds: Int64): Boolean;
begin
  Result := Insert(FLocks, FOwner, FullKey(Name), Owner, ExpiryOf(Seconds));
end;

function TDatabaseStore.Release(const Name, Owner: string): Boolean;
begin
  Result := Exec('DELETE FROM ' + FLocks + ' WHERE ' + FKey + ' = ? AND ' + FOwner + ' = ?', [FullKey(Name), Owner]) = 1;
end;

function TDatabaseStore.Refresh(const Name, Owner: string; Seconds: Int64): Boolean;
begin
  Result := Exec('UPDATE ' + FLocks + ' SET ' + FExp + ' = ? WHERE ' + FKey + ' = ? AND ' + FOwner + ' = ? AND ' + FExp + ' > ?',
    [ExpiryOf(Seconds), FullKey(Name), Owner, NowSec]) = 1;
end;

function TDatabaseStore.LockOwner(const Name: string): string;
begin
  Result := FDb.Scalar('SELECT ' + FOwner + ' FROM ' + FLocks + ' WHERE ' + FKey + ' = ? AND ' + FExp + ' > ?',
    DbParams([FullKey(Name), NowSec])).AsText;
end;

procedure TDatabaseStore.ForceRelease(const Name: string);
begin
  Exec('DELETE FROM ' + FLocks + ' WHERE ' + FKey + ' = ?', [FullKey(Name)]);
end;

procedure TDatabaseStore.FlushLocks;
begin
  if FPrefix = '' then Exec('DELETE FROM ' + FLocks, [])
  else Exec('DELETE FROM ' + FLocks + ' WHERE ' + FKey + ' LIKE ?', [LikePrefix(FPrefix)]);
end;

{ same database as the application; DB_CACHE_POOL connections just for the cache }
function FromEnv: TCacheStore;
begin
  Result := TDatabaseStore.Create(Db.Config,
    EnvStr('CACHE_PREFIX', Str.Slug(EnvStr('APP_NAME', 'clermont')) + '-cache-'), EnvInt('DB_CACHE_POOL', 4));
end;

{ Clermont.Cache only frees the stores after the database driver is gone: closes the connections before that }
procedure CloseAll;
var
  DatabaseStore: TDatabaseStore;
begin
  DatabaseStore := Live;
  while DatabaseStore <> nil do
  begin
    FreeAndNil(DatabaseStore.FDb);
    DatabaseStore := DatabaseStore.FNextStore;
  end;
end;

initialization
  DatabaseCacheFactory := @FromEnv;

finalization
  CloseAll;

end.
