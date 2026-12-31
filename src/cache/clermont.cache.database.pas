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
    function K(const Key: string): string;
    function Exec(const Sql: string; const Params: array of TDbValue): Int64;
    function Read(const Key: string; out Raw: string; out Expires: Int64): Boolean;
    function Swap(const Key, OldRaw: string; OldExp: Int64; const NewRaw: string; NewExp: Int64): Boolean;
    function Insert(const Table, Column, Key, Value: string; Expires: Int64): Boolean;
  public
    { Conns: connections in the cache pool }
    constructor Create(const Config: TDbConfig; const Prefix: string = ''; Conns: Integer = 4);
    destructor Destroy; override;
    function Get(const Key: string; out V: TCacheValue): Boolean; override;
    procedure Put(const Key: string; const V: TCacheValue; Seconds: Int64); override;
    function Add(const Key: string; const V: TCacheValue; Seconds: Int64): Boolean; override;
    function Increment(const Key: string; Delta: Int64): Int64; override;
    function Pull(const Key: string; out V: TCacheValue): Boolean; override;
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
function Pack(const V: TCacheValue): string;
begin
  Result := EncodeCacheValue(V);
  if (V.Kind = ckText) and (ValidUtf8(Result) <> Result) then Result := 'x:' + Str.ToBase64(V.Text);
end;

function Unpack(const S: string): TCacheValue;
begin
  if Copy(S, 1, 2) = 'x:' then Result := Str.FromBase64(Copy(S, 3, MaxInt))
  else Result := DecodeCacheValue(S);
end;

constructor TDatabaseStore.Create(const Config: TDbConfig; const Prefix: string; Conns: Integer);
var
  C: TDbConfig;
  D: TDbDialect;
begin
  C := Config;
  C.MaxConns := Conns;
  FDb := TDatabase.Create;
  FDb.Configure(C);
  FPrefix := Prefix;
  D := FDb.Dialect;
  FTable := D.Quote('cache');
  FLocks := D.Quote('cache_locks');
  FKey := D.Quote('key');
  FValue := D.Quote('value');
  FExp := D.Quote('expiration');
  FOwner := D.Quote('owner');
  FUpsert := D.UpsertTail([FKey], [FValue, FExp]);
  FNextStore := Live;
  Live := Self;
end;

destructor TDatabaseStore.Destroy;
var
  P: ^TDatabaseStore;
begin
  P := @Live;
  while (P^ <> nil) and (P^ <> Self) do P := @P^.FNextStore;
  if P^ = Self then P^ := FNextStore;
  FDb.Free;
  inherited Destroy;
end;

function TDatabaseStore.K(const Key: string): string;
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
  S: TPairSink;
  R: TDbResult;
begin
  S := TPairSink.Create;
  try
    FDb.Run(FDb.Dialect.Finish('SELECT ' + FValue + ', ' + FExp + ' FROM ' + FTable + ' WHERE ' + FKey + ' = ? AND ' + FExp + ' > ?'),
      DbParams([Key, NowSec]), S, R);
    Result := S.Got;
    Raw := S.Value;
    Expires := S.Expires;
  finally
    S.Free;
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

function TDatabaseStore.Get(const Key: string; out V: TCacheValue): Boolean;
var
  Raw: string;
  E: Int64;
begin
  Result := Read(K(Key), Raw, E);
  if Result then V := Unpack(Raw) else V := CacheNull;
end;

procedure TDatabaseStore.Put(const Key: string; const V: TCacheValue; Seconds: Int64);
begin
  Exec('INSERT INTO ' + FTable + ' (' + FKey + ', ' + FValue + ', ' + FExp + ') VALUES (?, ?, ?)' + FUpsert,
    [K(Key), Pack(V), ExpiryOf(Seconds)]);
end;

function TDatabaseStore.Add(const Key: string; const V: TCacheValue; Seconds: Int64): Boolean;
begin
  Result := Insert(FTable, FValue, K(Key), Pack(V), ExpiryOf(Seconds));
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
  E: Int64;
  V: TCacheValue;
  I: Integer;
begin
  Name := K(Key);
  for I := 1 to MaxSwaps do
  begin
    if Read(Name, Raw, E) then
    begin
      V := Unpack(Raw);
      if V.Kind <> ckInt then raise ECache.Create('The value of "' + EscapeControls(Key) + '" in the cache is not an integer');
      if ((Delta > 0) and (V.Int > High(Int64) - Delta)) or ((Delta < 0) and (V.Int < Low(Int64) - Delta)) then
        raise ECache.Create('The value of "' + EscapeControls(Key) + '" in the cache exceeded the limit');
      Result := V.Int + Delta;
      if Swap(Name, Raw, E, IntToStr(Result), E) then Exit;
    end
    else if Insert(FTable, FValue, Name, IntToStr(Delta), ExpiryOf(0)) then Exit(Delta);
    Pause(I);
  end;
  Busy;
end;

function TDatabaseStore.Pull(const Key: string; out V: TCacheValue): Boolean;
var
  Raw: string;
  E: Int64;
begin
  V := CacheNull;
  if not Read(K(Key), Raw, E) then Exit(False);
  { whoever deletes it gets it }
  Result := Exec('DELETE FROM ' + FTable + ' WHERE ' + FKey + ' = ? AND ' + FValue + ' = ? AND ' + FExp + ' = ?', [K(Key), Raw, E]) = 1;
  if Result then V := Unpack(Raw);
end;

function TDatabaseStore.Forget(const Key: string): Boolean;
begin
  Result := Exec('DELETE FROM ' + FTable + ' WHERE ' + FKey + ' = ?', [K(Key)]) > 0;
end;

function TDatabaseStore.Touch(const Key: string; Seconds: Int64): Boolean;
begin
  Result := Exec('UPDATE ' + FTable + ' SET ' + FExp + ' = ? WHERE ' + FKey + ' = ? AND ' + FExp + ' > ?',
    [ExpiryOf(Seconds), K(Key), NowSec]) = 1;
end;

function LikePrefix(const S: string): string;
begin
  Result := StringReplace(S, '\', '\\', [rfReplaceAll]);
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
  E: Int64;
  I: Integer;
begin
  Name := K(Key);
  for I := 1 to MaxSwaps do
  begin
    if Read(Name, Raw, E) then
    begin
      Total := Unpack(Raw).AsInt;
      ResetMs := (E - NowSec) * 1000;
      Result := (Max <= 0) or (Total + Delta <= Max);
      if not Result then Exit;
      Inc(Total, Delta);
      if Swap(Name, Raw, E, IntToStr(Total), E) then Exit;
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
  E: Int64;
begin
  Total := 0;
  ResetMs := 0;
  if not Read(K(Key), Raw, E) then Exit;
  Total := Unpack(Raw).AsInt;
  ResetMs := (E - NowSec) * 1000;
end;

function TDatabaseStore.Acquire(const Name, Owner: string; Seconds: Int64): Boolean;
begin
  Result := Insert(FLocks, FOwner, K(Name), Owner, ExpiryOf(Seconds));
end;

function TDatabaseStore.Release(const Name, Owner: string): Boolean;
begin
  Result := Exec('DELETE FROM ' + FLocks + ' WHERE ' + FKey + ' = ? AND ' + FOwner + ' = ?', [K(Name), Owner]) = 1;
end;

function TDatabaseStore.Refresh(const Name, Owner: string; Seconds: Int64): Boolean;
begin
  Result := Exec('UPDATE ' + FLocks + ' SET ' + FExp + ' = ? WHERE ' + FKey + ' = ? AND ' + FOwner + ' = ? AND ' + FExp + ' > ?',
    [ExpiryOf(Seconds), K(Name), Owner, NowSec]) = 1;
end;

function TDatabaseStore.LockOwner(const Name: string): string;
begin
  Result := FDb.Scalar('SELECT ' + FOwner + ' FROM ' + FLocks + ' WHERE ' + FKey + ' = ? AND ' + FExp + ' > ?',
    DbParams([K(Name), NowSec])).AsText;
end;

procedure TDatabaseStore.ForceRelease(const Name: string);
begin
  Exec('DELETE FROM ' + FLocks + ' WHERE ' + FKey + ' = ?', [K(Name)]);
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
  S: TDatabaseStore;
begin
  S := Live;
  while S <> nil do
  begin
    FreeAndNil(S.FDb);
    S := S.FNextStore;
  end;
end;

initialization
  DatabaseCacheFactory := @FromEnv;

finalization
  CloseAll;

end.
