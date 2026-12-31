{ Cache: Cache.Get/Put/Remember/Lock/Tags, with several stores.
  Stores here: array (process memory), file, redis, null. The database one is in Clermont.Cache.Database. }
unit Clermont.Cache;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Redis;

type
  ECache = class(Exception);
  { waited too long for a lock }
  ELockTimeout = class(ECache);

  TCacheKind = (ckNull, ckInt, ckText, ckBool, ckFloat, ckJson);

  { Accepts and returns directly: string, integer, boolean, Double and TJson.
      Name := Cache.Get('name');  Total := Cache.Get('total', 0); }
  TCacheValue = record
    Kind: TCacheKind;
    Int: Int64;
    Text: string;
    function IsNull: Boolean;
    function AsString: string;
    function AsInt: Int64;
    function AsBool: Boolean;
    function AsFloat: Double;
    { new on each call, in the current scope }
    function AsJson: TJson;
    class operator := (const Value: string): TCacheValue;
    class operator := (Value: Int64): TCacheValue;
    class operator := (Flag: Boolean): TCacheValue;
    class operator := (Number: Double): TCacheValue;
    { TJson, models and anything Clermont.Json can write; nil = CacheNull }
    class operator := (Instance: TObject): TCacheValue;
    class operator := (const Value: TCacheValue): string;
    class operator := (const Value: TCacheValue): Int64;
    class operator := (const Value: TCacheValue): LongInt;
    class operator := (const Value: TCacheValue): Boolean;
    class operator := (const Value: TCacheValue): Double;
    class operator := (const Value: TCacheValue): TJson;
  end;
  TCacheValues = array of TCacheValue;

  TCacheFunc = function: TCacheValue;
  TCacheMethod = function: TCacheValue of object;
  { receives the last parameter of Remember: Cache.Remember('user:' + Id, 60, @Load, Id) }
  TCacheArgFunc = function(const Arg: TCacheValue): TCacheValue;
  TCacheArgMethod = function(const Arg: TCacheValue): TCacheValue of object;
  TCacheProc = procedure of object;

  { Store. All methods can be called by several threads.
    Seconds = 0 means forever; the caller has already handled negative values. }
  TCacheStore = class
  public
    function Get(const Key: string; out Value: TCacheValue): Boolean; virtual; abstract;
    procedure Put(const Key: string; const Value: TCacheValue; Seconds: Int64); virtual; abstract;
    { saves only if it does not exist; atomic }
    function Add(const Key: string; const Value: TCacheValue; Seconds: Int64): Boolean; virtual; abstract;
    { creates it with Delta if it does not exist; keeps the expiry }
    function Increment(const Key: string; Delta: Int64): Int64; virtual; abstract;
    { reads and deletes, atomic: only one caller gets the value }
    function Pull(const Key: string; out Value: TCacheValue): Boolean; virtual; abstract;
    function Forget(const Key: string): Boolean; virtual; abstract;
    function Touch(const Key: string; Seconds: Int64): Boolean; virtual; abstract;
    procedure Flush; virtual; abstract;
    { deletes what has expired; returns how many (cache:prune) }
    function Prune: Int64; virtual;

    { Fixed window counter, atomic: adds Delta if the total does not exceed Max (0 = no limit).
      The window starts on first use and lasts Seconds. Total is the value afterwards; ResetMs, the time left. }
    function Hit(const Key: string; Delta, Max, Seconds: Int64; out Total, ResetMs: Int64): Boolean; virtual; abstract;
    { current total of the window, without adding }
    procedure Peek(const Key: string; out Total, ResetMs: Int64); virtual; abstract;

    function Acquire(const Name, Owner: string; Seconds: Int64): Boolean; virtual; abstract;
    function Release(const Name, Owner: string): Boolean; virtual; abstract;
    function Refresh(const Name, Owner: string; Seconds: Int64): Boolean; virtual; abstract;
    { '' if free }
    function LockOwner(const Name: string): string; virtual; abstract;
    procedure ForceRelease(const Name: string); virtual; abstract;
    procedure FlushLocks; virtual; abstract;

    { tags: real key of an item, tracking of writes, and clearing }
    function SupportsTags: Boolean; virtual;
    function TagKey(const Tags: TStringArray; const Key: string): string; virtual;
    procedure TagTrack(const Tags: TStringArray; const FullKey: string; Seconds: Int64); virtual;
    procedure TagFlush(const Tags: TStringArray); virtual;
  end;

  { Process memory. Split into parts, each with its own lock; past the limit, the least recently used item goes.
    Locks (Lock) are outside the limit and are never evicted. }
  TArrayStore = class(TCacheStore)
  private
    FShards: Pointer;
    FLimit: Int64;
    FLocks: Pointer;
    function ShardOf(const Key: string; out Hash: Cardinal): Pointer;
  public
    { approximate limit in bytes, counting keys, values and structure }
    constructor Create(MaxBytes: Int64 = 64 * 1024 * 1024);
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
    function SupportsTags: Boolean; override;
    function TagKey(const Tags: TStringArray; const Key: string): string; override;
    procedure TagFlush(const Tags: TStringArray); override;
    procedure Stats(out Items, Bytes: Int64);
  end;

  { storage/framework/cache/data. Works across processes on the same machine (flock) }
  TFileStore = class(TCacheStore)
  private
    FDir: string;
    function PathOf(const Key: string): string;
    function LockKey(const Key: string): THandle;
    { Slot = the last 2 digits of the key hash, the same as in the file name }
    function LockSlot(const Slot: string): THandle;
    procedure Unlock(Handle: THandle);
    function ReadFile(const Path: string; out ExpiresMs: Int64; out Value: TCacheValue): Boolean;
    procedure WriteFile(const Path: string; ExpiresMs: Int64; const Value: TCacheValue);
    procedure Walk(const Dir: string; OnlyExpired: Boolean; var Count: Int64);
  public
    constructor Create(const Dir: string);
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

  TRedisStore = class(TCacheStore)
  private
    FRedis: TRedis;
    FPrefix: string;
    procedure DeleteMatching(const Pattern: string);
  public
    { Prefix is added to the connection prefix }
    constructor Create(ARedis: TRedis; const Prefix: string);
    function Get(const Key: string; out Value: TCacheValue): Boolean; override;
    procedure Put(const Key: string; const Value: TCacheValue; Seconds: Int64); override;
    function Add(const Key: string; const Value: TCacheValue; Seconds: Int64): Boolean; override;
    function Increment(const Key: string; Delta: Int64): Int64; override;
    function Pull(const Key: string; out Value: TCacheValue): Boolean; override;
    function Forget(const Key: string): Boolean; override;
    function Touch(const Key: string; Seconds: Int64): Boolean; override;
    { deletes only the keys with this cache's prefix, not the whole database }
    procedure Flush; override;
    function Hit(const Key: string; Delta, Max, Seconds: Int64; out Total, ResetMs: Int64): Boolean; override;
    procedure Peek(const Key: string; out Total, ResetMs: Int64); override;
    function Acquire(const Name, Owner: string; Seconds: Int64): Boolean; override;
    function Release(const Name, Owner: string): Boolean; override;
    function Refresh(const Name, Owner: string; Seconds: Int64): Boolean; override;
    function LockOwner(const Name: string): string; override;
    procedure ForceRelease(const Name: string); override;
    procedure FlushLocks; override;
    function SupportsTags: Boolean; override;
    function TagKey(const Tags: TStringArray; const Key: string): string; override;
    procedure TagTrack(const Tags: TStringArray; const FullKey: string; Seconds: Int64); override;
    procedure TagFlush(const Tags: TStringArray); override;
  end;

  { stores nothing; locks are always free }
  TNullStore = class(TCacheStore)
  public
    function Get(const Key: string; out Value: TCacheValue): Boolean; override;
    procedure Put(const Key: string; const Value: TCacheValue; Seconds: Int64); override;
    function Add(const Key: string; const Value: TCacheValue; Seconds: Int64): Boolean; override;
    function Increment(const Key: string; Delta: Int64): Int64; override;
    function Pull(const Key: string; out Value: TCacheValue): Boolean; override;
    function Forget(const Key: string): Boolean; override;
    function Touch(const Key: string; Seconds: Int64): Boolean; override;
    procedure Flush; override;
    function Hit(const Key: string; Delta, Max, Seconds: Int64; out Total, ResetMs: Int64): Boolean; override;
    procedure Peek(const Key: string; out Total, ResetMs: Int64); override;
    function Acquire(const Name, Owner: string; Seconds: Int64): Boolean; override;
    function Release(const Name, Owner: string): Boolean; override;
    function Refresh(const Name, Owner: string; Seconds: Int64): Boolean; override;
    function LockOwner(const Name: string): string; override;
    procedure ForceRelease(const Name: string); override;
    procedure FlushLocks; override;
    function SupportsTags: Boolean; override;
    procedure TagFlush(const Tags: TStringArray); override;
  end;

  { Lock. When acquired inside a scope, it is released automatically at its end, even on an exception.
    To release it somewhere else (a job), call Detach and pass Owner along. }
  TCacheLock = class(TManaged)
  private
    FStore: TCacheStore;
    FName, FOwner: string;
    FSeconds: Int64;
    FHeld: Boolean;
  public
    destructor Destroy; override;
    { tries once }
    function Get: Boolean; overload;
    { runs and releases; False if it did not get the lock }
    function Get(Proc: TCacheProc): Boolean; overload;
    { waits up to WaitSeconds; ELockTimeout if it does not get it }
    function Block(WaitSeconds: Integer): Boolean; overload;
    procedure Block(WaitSeconds: Integer; Proc: TCacheProc); overload;
    { only releases if still the owner }
    function Release: Boolean;
    procedure ForceRelease;
    { renews the expiry; 0 = the original one. False if no longer the owner }
    function Refresh(Seconds: Int64 = 0): Boolean;
    function IsOwnedByCurrentProcess: Boolean;
    { do not release at the end of the scope }
    function Detach: TCacheLock;
    property Owner: string read FOwner;
    property Name: string read FName;
  end;

  { A configured cache. Cache points to the default one; Cache.Store('x') to the others }
  TCacheRepository = class
  private
    FName: string;
    FStore: TCacheStore;
    FTags: TStringArray;
    function Full(const Key: string): string;
    procedure Track(const FullKey: string; Seconds: Int64);
    function Compute(const Key: string; Kind: Byte; const Code: TMethod; const Arg: TCacheValue; Seconds: Int64;
      Forever: Boolean; Probe: Boolean = True): TCacheValue;
    function DoFlexible(const Key: string; Fresh, Stale: Int64; Kind: Byte; const Code: TMethod; const Arg: TCacheValue): TCacheValue;
  public
    constructor Create(const AName: string; AStore: TCacheStore);
    destructor Destroy; override;

    { CacheNull if it does not exist }
    function Get(const Key: string): TCacheValue; overload;
    function Get(const Key: string; const Default: TCacheValue): TCacheValue; overload;
    function TryGet(const Key: string; out Value: TCacheValue): Boolean;
    function Has(const Key: string): Boolean;
    function Missing(const Key: string): Boolean;
    { without Seconds, forever; zero or negative deletes }
    procedure Put(const Key: string; const Value: TCacheValue); overload;
    procedure Put(const Key: string; const Value: TCacheValue; Seconds: Int64); overload;
    procedure Forever(const Key: string; const Value: TCacheValue);
    function Add(const Key: string; const Value: TCacheValue; Seconds: Int64 = 0): Boolean;
    { reads and deletes; only one caller gets it }
    function Pull(const Key: string): TCacheValue; overload;
    function Pull(const Key: string; const Default: TCacheValue): TCacheValue; overload;
    function Forget(const Key: string): Boolean;
    procedure Flush;
    function Increment(const Key: string; By: Int64 = 1): Int64;
    function Decrement(const Key: string; By: Int64 = 1): Int64;
    function Touch(const Key: string; Seconds: Int64): Boolean;
    function Many(const Keys: array of string): TCacheValues;
    { PutMany(['a', 1, 'b', 'two'], 60) }
    procedure PutMany(const Pairs: array of TCacheValue; Seconds: Int64 = 0);

    { If missing, one thread computes it and the others wait for the same result (no stampede).
      A CacheNull result is not stored. }
    function Remember(const Key: string; Seconds: Int64; Func: TCacheFunc): TCacheValue; overload;
    function Remember(const Key: string; Seconds: Int64; Func: TCacheMethod): TCacheValue; overload;
    function Remember(const Key: string; Seconds: Int64; Func: TCacheArgFunc; const Arg: TCacheValue): TCacheValue; overload;
    function Remember(const Key: string; Seconds: Int64; Func: TCacheArgMethod; const Arg: TCacheValue): TCacheValue; overload;
    function RememberForever(const Key: string; Func: TCacheFunc): TCacheValue; overload;
    function RememberForever(const Key: string; Func: TCacheMethod): TCacheValue; overload;
    function RememberForever(const Key: string; Func: TCacheArgFunc; const Arg: TCacheValue): TCacheValue; overload;
    function RememberForever(const Key: string; Func: TCacheArgMethod; const Arg: TCacheValue): TCacheValue; overload;
    { Up to Fresh seconds returns the stored value; from Fresh to Stale returns the stored value and refreshes it.
      Plain function: refreshes in the background. Method: the first caller refreshes before responding
      (the object may belong to the request and not outlive it); the others get the old value. }
    function Flexible(const Key: string; Fresh, Stale: Int64; Func: TCacheFunc): TCacheValue; overload;
    function Flexible(const Key: string; Fresh, Stale: Int64; Func: TCacheMethod): TCacheValue; overload;
    function Flexible(const Key: string; Fresh, Stale: Int64; Func: TCacheArgFunc; const Arg: TCacheValue): TCacheValue; overload;

    { only in the array, redis and null caches }
    function Tags(const ANames: array of string): TCacheRepository; overload;
    function Tags(const AName: string): TCacheRepository; overload;

    { Seconds = 0: no expiry }
    function Lock(const AName: string; Seconds: Int64 = 0; const Owner: string = ''): TCacheLock;
    function RestoreLock(const AName, Owner: string): TCacheLock;
    procedure FlushLocks;
    { one run at a time across all servers; ELockTimeout if it waits too long }
    procedure WithoutOverlapping(const AName: string; Proc: TCacheProc; LockFor: Int64 = 0; WaitFor: Integer = 10);
    function Prune: Int64;

    { another configured cache }
    function Store(const AName: string): TCacheRepository;
    { at boot. The registry becomes the owner of AStore }
    procedure AddStore(const AName: string; AStore: TCacheStore);
    procedure SetDefault(const AName: string);
    { CACHE_STORE (array), CACHE_PREFIX, CACHE_PATH, CACHE_ARRAY_MB. Creates array, file, redis and null }
    procedure ConfigureFromEnv;
    property Name: string read FName;
    { direct access to the store, for the RateLimiter and extensions }
    property Driver: TCacheStore read FStore;
  end;

const
  { database cache tables. See docs/en/cache.md for the migration }
  CacheTableSql =
    'CREATE TABLE cache (`key` varchar(255) NOT NULL PRIMARY KEY, `value` mediumtext NOT NULL, ' +
    'expiration bigint NOT NULL, KEY cache_expiration_index (expiration)) ' +
    'ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin';
  CacheLocksTableSql =
    'CREATE TABLE cache_locks (`key` varchar(255) NOT NULL PRIMARY KEY, owner varchar(255) NOT NULL, ' +
    'expiration bigint NOT NULL, KEY cache_locks_expiration_index (expiration)) ' +
    'ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin';

var
  { filled in by Clermont.Cache.Database }
  DatabaseCacheFactory: function: TCacheStore = nil;

function Cache: TCacheRepository;
function CacheNull: TCacheValue;

{ format stored in file, database and redis: a plain integer, or a letter, a colon and the text }
function EncodeCacheValue(const Value: TCacheValue): string;
function DecodeCacheValue(const Text: string): TCacheValue;

implementation

uses
  BaseUnix, Unix, mormot.core.base, mormot.crypt.core, Clermont.Support;

const
  O_CLOEXEC = &2000000;
  ShardCount = 64;
  LockWaitMax = 100; { ms between Block attempts }

var
  HashSeed: Cardinal;
  Repos: array of TCacheRepository;
  Default_: TCacheRepository;

function Cache: TCacheRepository;
begin
  Result := Default_;
end;

{ ---------- values ---------- }

function CacheNull: TCacheValue;
begin
  Result.Kind := ckNull;
  Result.Int := 0;
  Result.Text := '';
end;

function TCacheValue.IsNull: Boolean;
begin
  Result := Kind = ckNull;
end;

function TCacheValue.AsString: string;
begin
  case Kind of
    ckNull: Result := '';
    ckInt: Result := IntToStr(Int);
    ckBool: if Int <> 0 then Result := 'true' else Result := 'false';
  else
    Result := Text;
  end;
end;

function TCacheValue.AsInt: Int64;
var
  Code: Integer;
  Float: Double;
begin
  case Kind of
    ckInt, ckBool: Result := Int;
    ckText: begin Val(Text, Result, Code); if Code <> 0 then Result := 0; end;
    ckFloat:
      begin
        Float := AsFloat;
        if Abs(Float) < 9.2e18 then Result := Trunc(Float) else Result := 0;
      end;
  else
    Result := 0;
  end;
end;

function TCacheValue.AsBool: Boolean;
begin
  case Kind of
    ckNull: Result := False;
    ckInt, ckBool: Result := Int <> 0;
    ckFloat: Result := AsFloat <> 0;
  else
    Result := (Text <> '') and (Text <> '0') and (Text <> 'false');
  end;
end;

function TCacheValue.AsFloat: Double;
begin
  case Kind of
    ckInt, ckBool: Result := Int;
    { 1e999 from outside does not fit in a Double: with plain Val the exception would show up later, somewhere else }
    ckText, ckFloat: if not TextToFloat(Text, Result) then Result := 0;
  else
    Result := 0;
  end;
end;

function TCacheValue.AsJson: TJson;
begin
  case Kind of
    ckNull: Result := nil;
    ckJson: Result := ParseJson(Text);
    ckInt, ckFloat: Result := TJson.New(jkNumber, AsString);
    ckBool: Result := TJson.New(jkBool, AsString);
  else
    Result := TJson.New(jkString, Text);
  end;
end;

class operator TCacheValue.:= (const Value: string): TCacheValue;
begin
  Result.Kind := ckText; Result.Int := 0; Result.Text := Value;
end;

class operator TCacheValue.:= (Value: Int64): TCacheValue;
begin
  Result.Kind := ckInt; Result.Int := Value; Result.Text := '';
end;

class operator TCacheValue.:= (Flag: Boolean): TCacheValue;
begin
  Result.Kind := ckBool; Result.Int := Ord(Flag); Result.Text := '';
end;

class operator TCacheValue.:= (Number: Double): TCacheValue;
var
  Writer: TJsonWriter;
begin
  Writer.Buf := '';
  Writer.Len := 0;
  Writer.Float(Number);
  Result.Kind := ckFloat; Result.Int := 0; Result.Text := Writer.Done;
end;

class operator TCacheValue.:= (Instance: TObject): TCacheValue;
begin
  if Instance = nil then Exit(CacheNull);
  Result.Kind := ckJson; Result.Int := 0; Result.Text := ObjectToJson(Instance);
end;

class operator TCacheValue.:= (const Value: TCacheValue): string;
begin
  Result := Value.AsString;
end;

class operator TCacheValue.:= (const Value: TCacheValue): Int64;
begin
  Result := Value.AsInt;
end;

class operator TCacheValue.:= (const Value: TCacheValue): LongInt;
begin
  Result := Value.AsInt;
end;

class operator TCacheValue.:= (const Value: TCacheValue): Boolean;
begin
  Result := Value.AsBool;
end;

class operator TCacheValue.:= (const Value: TCacheValue): Double;
begin
  Result := Value.AsFloat;
end;

class operator TCacheValue.:= (const Value: TCacheValue): TJson;
begin
  Result := Value.AsJson;
end;

function EncodeCacheValue(const Value: TCacheValue): string;
begin
  case Value.Kind of
    ckNull: Result := 'n:';
    ckInt: Result := IntToStr(Value.Int);
    ckBool: if Value.Int <> 0 then Result := 'b:1' else Result := 'b:0';
    ckFloat: Result := 'd:' + Value.Text;
    ckJson: Result := 'j:' + Value.Text;
  else
    Result := 's:' + Value.Text;
  end;
end;

function DecodeCacheValue(const Text: string): TCacheValue;
begin
  Result := CacheNull;
  if (Length(Text) >= 2) and (Text[2] = ':') then
  begin
    case Text[1] of
      'n': Exit;
      's': Result.Kind := ckText;
      'j': Result.Kind := ckJson;
      'd': Result.Kind := ckFloat;
      'b':
        begin
          Result.Kind := ckBool;
          Result.Int := Ord(Text = 'b:1');
          Exit;
        end;
    else
      raise ECache.Create('Cache value in an unknown format');
    end;
    Result.Text := Copy(Text, 3, MaxInt);
    Exit;
  end;
  if not TryStrToInt64(Text, Result.Int) then
    raise ECache.Create('Cache value in an unknown format');
  Result.Kind := ckInt;
end;

procedure NotInt(const Key: string);
begin
  raise ECache.Create('The value of "' + EscapeControls(Key) + '" in the cache is not an integer');
end;

{ adds without wrapping around }
function SafeAdd(Left, Right: Int64; const Key: string): Int64;
begin
  if ((Right > 0) and (Left > High(Int64) - Right)) or ((Right < 0) and (Left < Low(Int64) - Right)) then
    raise ECache.Create('The value of "' + EscapeControls(Key) + '" in the cache exceeded the limit');
  Result := Left + Right;
end;

{ ---------- TCacheStore ---------- }

function TCacheStore.Prune: Int64;
begin
  Result := 0;
end;

function TCacheStore.SupportsTags: Boolean;
begin
  Result := False;
end;

function TCacheStore.TagKey(const Tags: TStringArray; const Key: string): string;
begin
  Result := Key;
end;

procedure TCacheStore.TagTrack(const Tags: TStringArray; const FullKey: string; Seconds: Int64);
begin
end;

procedure TCacheStore.TagFlush(const Tags: TStringArray);
begin
  raise ECache.Create('This cache does not support tags');
end;

{ ---------- TArrayStore ---------- }

type
  PEntry = ^TEntry;
  TEntry = record
    Hash: Cardinal;
    Kind: TCacheKind;
    Key, Text: string;
    Int: Int64;
    ExpiresMs: Int64; { 0 = never }
    Size: PtrInt;
    Next: PEntry;            { same table slot }
    Newer, Older: PEntry;    { usage order }
  end;

  PShard = ^TShard;
  TShard = record
    Lock: TRTLCriticalSection;
    Buckets: array of PEntry;
    Count: Integer;
    Bytes: Int64;
    Newest, Oldest: PEntry;
    Hand: Cardinal; { next slot to scan for expired items }
    Pad: array[0..63] of Byte;
  end;
  TShards = array[0..ShardCount - 1] of TShard;
  PShards = ^TShards;

  PMemLock = ^TMemLock;
  TMemLock = record
    Name, Owner: string;
    ExpiresMs: Int64;
    Next: PMemLock;
  end;
  TMemLocks = record
    Lock: TRTLCriticalSection;
    Heads: array[0..255] of PMemLock;
  end;
  PMemLocks = ^TMemLocks;

function HashOf(const Text: string): Cardinal; inline;
begin
  { random seed per process: makes it hard to force collisions by choosing the keys }
  Result := DefaultHasher(HashSeed, Pointer(Text), Length(Text));
end;

constructor TArrayStore.Create(MaxBytes: Int64);
var
  I: Integer;
  Shards: PShards;
begin
  if MaxBytes < 1024 * 1024 then MaxBytes := 1024 * 1024;
  FLimit := MaxBytes div ShardCount;
  New(Shards);
  FillChar(Shards^, SizeOf(Shards^), 0);
  for I := 0 to ShardCount - 1 do
  begin
    InitCriticalSection(Shards^[I].Lock);
    SetLength(Shards^[I].Buckets, 16);
  end;
  FShards := Shards;
  FLocks := AllocMem(SizeOf(TMemLocks));
  InitCriticalSection(PMemLocks(FLocks)^.Lock);
end;

procedure ClearShard(Shard: PShard);
var
  Entry, CurrentEntry: PEntry;
begin
  Entry := Shard^.Newest;
  while Entry <> nil do
  begin
    CurrentEntry := Entry^.Older;
    Dispose(Entry);
    Entry := CurrentEntry;
  end;
  Shard^.Newest := nil;
  Shard^.Oldest := nil;
  Shard^.Count := 0;
  Shard^.Bytes := 0;
  Shard^.Buckets := nil;
  SetLength(Shard^.Buckets, 16);
end;

destructor TArrayStore.Destroy;
var
  I: Integer;
  Shards: PShards;
begin
  Shards := FShards;
  if Shards <> nil then
  begin
    for I := 0 to ShardCount - 1 do
    begin
      ClearShard(@Shards^[I]);
      Shards^[I].Buckets := nil;
      DoneCriticalSection(Shards^[I].Lock);
    end;
    Dispose(Shards);
  end;
  if FLocks <> nil then
  begin
    FlushLocks;
    DoneCriticalSection(PMemLocks(FLocks)^.Lock);
    FreeMem(FLocks);
  end;
  inherited Destroy;
end;

function TArrayStore.ShardOf(const Key: string; out Hash: Cardinal): Pointer;
begin
  Hash := HashOf(Key);
  Result := @PShards(FShards)^[Hash and (ShardCount - 1)];
end;

procedure Detach_(Shard: PShard; Entry: PEntry); inline;
begin
  if Entry^.Newer <> nil then Entry^.Newer^.Older := Entry^.Older else Shard^.Newest := Entry^.Older;
  if Entry^.Older <> nil then Entry^.Older^.Newer := Entry^.Newer else Shard^.Oldest := Entry^.Newer;
end;

procedure Attach(Shard: PShard; Entry: PEntry); inline;
begin
  Entry^.Newer := nil;
  Entry^.Older := Shard^.Newest;
  if Shard^.Newest <> nil then Shard^.Newest^.Newer := Entry else Shard^.Oldest := Entry;
  Shard^.Newest := Entry;
end;

procedure RemoveEntry(Shard: PShard; Entry: PEntry);
var
  Buckets: ^PEntry;
begin
  Buckets := @Shard^.Buckets[(Entry^.Hash shr 6) and Cardinal(High(Shard^.Buckets))];
  while Buckets^ <> Entry do Buckets := @Buckets^^.Next;
  Buckets^ := Entry^.Next;
  Detach_(Shard, Entry);
  Dec(Shard^.Count);
  Dec(Shard^.Bytes, Entry^.Size);
  Dispose(Entry);
end;

{ valid item, already marked as most recently used; nil if missing or expired }
function FindEntry(Shard: PShard; const Key: string; Hash: Cardinal): PEntry;
begin
  Result := Shard^.Buckets[(Hash shr 6) and Cardinal(High(Shard^.Buckets))];
  while Result <> nil do
  begin
    if (Result^.Hash = Hash) and (Result^.Key = Key) then
    begin
      if (Result^.ExpiresMs <> 0) and (Result^.ExpiresMs <= ClockMs) then
      begin
        RemoveEntry(Shard, Result);
        Exit(nil);
      end;
      if Shard^.Newest <> Result then
      begin
        Detach_(Shard, Result);
        Attach(Shard, Result);
      end;
      Exit;
    end;
    Result := Result^.Next;
  end;
end;

procedure Rehash(Shard: PShard);
var
  Entry: PEntry;
  Index: Cardinal;
begin
  Shard^.Buckets := nil;
  SetLength(Shard^.Buckets, Shard^.Count * 2);
  Entry := Shard^.Newest;
  while Entry <> nil do
  begin
    Index := (Entry^.Hash shr 6) and Cardinal(High(Shard^.Buckets));
    Entry^.Next := Shard^.Buckets[Index];
    Shard^.Buckets[Index] := Entry;
    Entry := Entry^.Older;
  end;
end;

{ checks a few slots per write: expired items go away without a long pause }
procedure SweepSome(Shard: PShard; Steps: Integer);
var
  Entry, CurrentEntry: PEntry;
  Ticks: Int64;
begin
  Ticks := ClockMs;
  while Steps > 0 do
  begin
    Entry := Shard^.Buckets[Shard^.Hand and Cardinal(High(Shard^.Buckets))];
    Inc(Shard^.Hand);
    while Entry <> nil do
    begin
      CurrentEntry := Entry^.Next;
      if (Entry^.ExpiresMs <> 0) and (Entry^.ExpiresMs <= Ticks) then RemoveEntry(Shard, Entry);
      Entry := CurrentEntry;
    end;
    Dec(Steps);
  end;
end;

function ExpiryOf(Seconds: Int64): Int64;
begin
  if Seconds <= 0 then Exit(0);
  if Seconds > 3153600000 then Seconds := 3153600000; { 100 years }
  Result := ClockMs + Seconds * 1000;
end;

{ Text already belongs only to the cache: nothing outside changes a string by reference }
procedure StoreEntry(Shard: PShard; Entry: PEntry; const Key: string; Hash: Cardinal; const Value: TCacheValue; ExpiresMs, Limit: Int64);
var
  Size: PtrInt;
  Index: Cardinal;
begin
  Size := SizeOf(TEntry) + Length(Key) + Length(Value.Text) + 80;
  if Size > Limit then
  begin
    { bigger than the whole part: not stored, and the old value cannot stay }
    if Entry <> nil then RemoveEntry(Shard, Entry);
    Exit;
  end;
  if Entry = nil then
  begin
    if Shard^.Count >= Length(Shard^.Buckets) then Rehash(Shard);
    New(Entry);
    Entry^.Hash := Hash;
    Entry^.Key := Key;
    UniqueString(Entry^.Key);
    Index := (Hash shr 6) and Cardinal(High(Shard^.Buckets));
    Entry^.Next := Shard^.Buckets[Index];
    Shard^.Buckets[Index] := Entry;
    Attach(Shard, Entry);
    Inc(Shard^.Count);
    Entry^.Size := 0;
  end;
  Inc(Shard^.Bytes, Size - Entry^.Size);
  Entry^.Size := Size;
  Entry^.Kind := Value.Kind;
  Entry^.Int := Value.Int;
  Entry^.Text := Value.Text;
  Entry^.ExpiresMs := ExpiresMs;
  while (Shard^.Bytes > Limit) and (Shard^.Oldest <> Entry) do RemoveEntry(Shard, Shard^.Oldest);
end;

function TArrayStore.Get(const Key: string; out Value: TCacheValue): Boolean;
var
  Shard: PShard;
  Hash: Cardinal;
  Entry: PEntry;
begin
  Shard := ShardOf(Key, Hash);
  EnterCriticalSection(Shard^.Lock);
  Entry := FindEntry(Shard, Key, Hash);
  Result := Entry <> nil;
  if Result then
  begin
    Value.Kind := Entry^.Kind;
    Value.Int := Entry^.Int;
    Value.Text := Entry^.Text;
  end;
  LeaveCriticalSection(Shard^.Lock);
  if not Result then Value := CacheNull;
end;

procedure TArrayStore.Put(const Key: string; const Value: TCacheValue; Seconds: Int64);
var
  Shard: PShard;
  Hash: Cardinal;
begin
  Shard := ShardOf(Key, Hash);
  EnterCriticalSection(Shard^.Lock);
  try
    SweepSome(Shard, 2);
    StoreEntry(Shard, FindEntry(Shard, Key, Hash), Key, Hash, Value, ExpiryOf(Seconds), FLimit);
  finally
    LeaveCriticalSection(Shard^.Lock);
  end;
end;

function TArrayStore.Add(const Key: string; const Value: TCacheValue; Seconds: Int64): Boolean;
var
  Shard: PShard;
  Hash: Cardinal;
begin
  Shard := ShardOf(Key, Hash);
  EnterCriticalSection(Shard^.Lock);
  try
    SweepSome(Shard, 2);
    Result := FindEntry(Shard, Key, Hash) = nil;
    if Result then StoreEntry(Shard, nil, Key, Hash, Value, ExpiryOf(Seconds), FLimit);
  finally
    LeaveCriticalSection(Shard^.Lock);
  end;
end;

function TArrayStore.Increment(const Key: string; Delta: Int64): Int64;
var
  Shard: PShard;
  Hash: Cardinal;
  Entry: PEntry;
begin
  Shard := ShardOf(Key, Hash);
  EnterCriticalSection(Shard^.Lock);
  try
    Entry := FindEntry(Shard, Key, Hash);
    if Entry = nil then
    begin
      StoreEntry(Shard, nil, Key, Hash, Delta, 0, FLimit);
      Exit(Delta);
    end;
    if Entry^.Kind <> ckInt then NotInt(Key);
    Entry^.Int := SafeAdd(Entry^.Int, Delta, Key);
    Result := Entry^.Int;
  finally
    LeaveCriticalSection(Shard^.Lock);
  end;
end;

function TArrayStore.Pull(const Key: string; out Value: TCacheValue): Boolean;
var
  Shard: PShard;
  Hash: Cardinal;
  Entry: PEntry;
begin
  Value := CacheNull;
  Shard := ShardOf(Key, Hash);
  EnterCriticalSection(Shard^.Lock);
  try
    Entry := FindEntry(Shard, Key, Hash);
    Result := Entry <> nil;
    if not Result then Exit;
    Value.Kind := Entry^.Kind;
    Value.Int := Entry^.Int;
    Value.Text := Entry^.Text;
    RemoveEntry(Shard, Entry);
  finally
    LeaveCriticalSection(Shard^.Lock);
  end;
end;

function TArrayStore.Forget(const Key: string): Boolean;
var
  Value: TCacheValue;
begin
  Result := Pull(Key, Value);
end;

function TArrayStore.Touch(const Key: string; Seconds: Int64): Boolean;
var
  Shard: PShard;
  Hash: Cardinal;
  Entry: PEntry;
begin
  Shard := ShardOf(Key, Hash);
  EnterCriticalSection(Shard^.Lock);
  Entry := FindEntry(Shard, Key, Hash);
  Result := Entry <> nil;
  if Result then Entry^.ExpiresMs := ExpiryOf(Seconds);
  LeaveCriticalSection(Shard^.Lock);
end;

procedure TArrayStore.Flush;
var
  I: Integer;
  Shard: PShard;
begin
  for I := 0 to ShardCount - 1 do
  begin
    Shard := @PShards(FShards)^[I];
    EnterCriticalSection(Shard^.Lock);
    try
      ClearShard(Shard);
    finally
      LeaveCriticalSection(Shard^.Lock);
    end;
  end;
end;

function TArrayStore.Prune: Int64;
var
  I, Before: Integer;
  Shard: PShard;
begin
  Result := 0;
  for I := 0 to ShardCount - 1 do
  begin
    Shard := @PShards(FShards)^[I];
    EnterCriticalSection(Shard^.Lock);
    Before := Shard^.Count;
    SweepSome(Shard, Length(Shard^.Buckets));
    Inc(Result, Before - Shard^.Count);
    LeaveCriticalSection(Shard^.Lock);
  end;
end;

procedure TArrayStore.Stats(out Items, Bytes: Int64);
var
  I: Integer;
  Shard: PShard;
begin
  Items := 0;
  Bytes := 0;
  for I := 0 to ShardCount - 1 do
  begin
    Shard := @PShards(FShards)^[I];
    EnterCriticalSection(Shard^.Lock);
    Inc(Items, Shard^.Count);
    Inc(Bytes, Shard^.Bytes);
    LeaveCriticalSection(Shard^.Lock);
  end;
end;

function TArrayStore.Hit(const Key: string; Delta, Max, Seconds: Int64; out Total, ResetMs: Int64): Boolean;
var
  Shard: PShard;
  Hash: Cardinal;
  Entry: PEntry;
begin
  Shard := ShardOf(Key, Hash);
  EnterCriticalSection(Shard^.Lock);
  try
    Entry := FindEntry(Shard, Key, Hash);
    if Entry = nil then
    begin
      Result := (Max <= 0) or (Delta <= Max);
      Total := 0;
      ResetMs := Seconds * 1000;
      if not Result or (Delta < 0) then Exit; { giving back a slot in a window that is already over does nothing }
      Total := Delta;
      SweepSome(Shard, 2);
      StoreEntry(Shard, nil, Key, Hash, Delta, ExpiryOf(Seconds), FLimit);
      Exit;
    end;
    if Entry^.Kind <> ckInt then NotInt(Key);
    Result := (Max <= 0) or (Entry^.Int + Delta <= Max);
    if Result then Entry^.Int := SafeAdd(Entry^.Int, Delta, Key);
    Total := Entry^.Int;
    if Entry^.ExpiresMs = 0 then ResetMs := 0 else ResetMs := Entry^.ExpiresMs - ClockMs;
  finally
    LeaveCriticalSection(Shard^.Lock);
  end;
end;

procedure TArrayStore.Peek(const Key: string; out Total, ResetMs: Int64);
var
  Shard: PShard;
  Hash: Cardinal;
  Entry: PEntry;
begin
  Total := 0;
  ResetMs := 0;
  Shard := ShardOf(Key, Hash);
  EnterCriticalSection(Shard^.Lock);
  Entry := FindEntry(Shard, Key, Hash);
  if Entry <> nil then
  begin
    Total := Entry^.Int;
    if Entry^.ExpiresMs <> 0 then ResetMs := Entry^.ExpiresMs - ClockMs;
  end;
  LeaveCriticalSection(Shard^.Lock);
end;

type
  PPMemLock = ^PMemLock;

{ with the table lock held; clears expired ones out of the way }
function FindLock(MemLocks: PMemLocks; const Name: string): PPMemLock;
var
  Dead: PMemLock;
begin
  Result := @MemLocks^.Heads[HashOf(Name) and 255];
  while Result^ <> nil do
    if (Result^^.ExpiresMs <> 0) and (Result^^.ExpiresMs <= ClockMs) then
    begin
      Dead := Result^;
      Result^ := Dead^.Next;
      Dispose(Dead);
    end
    else if Result^^.Name = Name then Exit
    else Result := @Result^^.Next;
end;

function TArrayStore.Acquire(const Name, Owner: string; Seconds: Int64): Boolean;
var
  MemLock: PPMemLock;
  Entry: PMemLock;
begin
  EnterCriticalSection(PMemLocks(FLocks)^.Lock);
  try
    MemLock := FindLock(FLocks, Name);
    Result := MemLock^ = nil;
    if not Result then Exit;
    New(Entry);
    Entry^.Name := Name;
    Entry^.Owner := Owner;
    Entry^.ExpiresMs := ExpiryOf(Seconds);
    Entry^.Next := nil;
    MemLock^ := Entry;
  finally
    LeaveCriticalSection(PMemLocks(FLocks)^.Lock);
  end;
end;

function TArrayStore.Release(const Name, Owner: string): Boolean;
var
  MemLock: PPMemLock;
  Entry: PMemLock;
begin
  EnterCriticalSection(PMemLocks(FLocks)^.Lock);
  try
    MemLock := FindLock(FLocks, Name);
    Result := (MemLock^ <> nil) and (MemLock^^.Owner = Owner);
    if not Result then Exit;
    Entry := MemLock^;
    MemLock^ := Entry^.Next;
    Dispose(Entry);
  finally
    LeaveCriticalSection(PMemLocks(FLocks)^.Lock);
  end;
end;

function TArrayStore.Refresh(const Name, Owner: string; Seconds: Int64): Boolean;
var
  MemLock: PPMemLock;
begin
  EnterCriticalSection(PMemLocks(FLocks)^.Lock);
  MemLock := FindLock(FLocks, Name);
  Result := (MemLock^ <> nil) and (MemLock^^.Owner = Owner);
  if Result then MemLock^^.ExpiresMs := ExpiryOf(Seconds);
  LeaveCriticalSection(PMemLocks(FLocks)^.Lock);
end;

function TArrayStore.LockOwner(const Name: string): string;
var
  MemLock: PPMemLock;
begin
  Result := '';
  EnterCriticalSection(PMemLocks(FLocks)^.Lock);
  MemLock := FindLock(FLocks, Name);
  if MemLock^ <> nil then Result := MemLock^^.Owner;
  LeaveCriticalSection(PMemLocks(FLocks)^.Lock);
end;

procedure TArrayStore.ForceRelease(const Name: string);
var
  Text: string;
begin
  Text := LockOwner(Name);
  if Text <> '' then Release(Name, Text);
end;

procedure TArrayStore.FlushLocks;
var
  I: Integer;
  MemLock: PMemLock;
  MemLocks: PMemLocks;
begin
  MemLocks := FLocks;
  EnterCriticalSection(MemLocks^.Lock);
  for I := 0 to High(MemLocks^.Heads) do
    while MemLocks^.Heads[I] <> nil do
    begin
      MemLock := MemLocks^.Heads[I];
      MemLocks^.Heads[I] := MemLock^.Next;
      Dispose(MemLock);
    end;
  LeaveCriticalSection(MemLocks^.Lock);
end;

function TArrayStore.SupportsTags: Boolean;
begin
  Result := True;
end;

{ each tag has a number; clearing the tag changes the number, and the old keys go away on their own through the limit }
function TArrayStore.TagKey(const Tags: TStringArray; const Key: string): string;
var
  I: Integer;
  Value: TCacheValue;
  Id: string;
begin
  Result := '';
  for I := 0 to High(Tags) do
  begin
    Id := 'tag:' + Tags[I] + ':id';
    if not Get(Id, Value) then
    begin
      Value := Str.Random(12);
      if not Add(Id, Value, 0) then Get(Id, Value);
    end;
    Result := Result + Value.Text + '|';
  end;
  Result := Result + Key;
end;

procedure TArrayStore.TagFlush(const Tags: TStringArray);
var
  I: Integer;
begin
  for I := 0 to High(Tags) do Put('tag:' + Tags[I] + ':id', Str.Random(12), 0);
end;

{ ---------- TFileStore ---------- }

constructor TFileStore.Create(const Dir: string);
begin
  FDir := ExcludeTrailingPathDelimiter(ExpandFileName(Dir));
  if not ForceDirectories(FDir) then raise ECache.Create('Could not create ' + FDir);
end;

{ the file name is a hash: the key never becomes a path }
function TFileStore.PathOf(const Key: string): string;
var
  Header: string;
begin
  Header := Sha1(Key);
  Result := FDir + '/' + Copy(Header, 1, 2) + '/' + Copy(Header, 3, 2) + '/' + Header;
end;

{ lock across threads and processes: each time the file is opened it gets its own flock }
function TFileStore.LockKey(const Key: string): THandle;
begin
  Result := LockSlot(Copy(Sha1(Key), 39, 2));
end;

function TFileStore.LockSlot(const Slot: string): THandle;
var
  Name: string;
begin
  Name := FDir + '/.lock-' + Slot;
  Result := fpOpen(Name, O_RDWR or O_CREAT or O_CLOEXEC, &600);
  if Result < 0 then raise ECache.Create('Could not lock the cache in ' + FDir);
  while fpFlock(Result, LOCK_EX) <> 0 do
    if fpGetErrno <> ESysEINTR then
    begin
      fpClose(Result);
      raise ECache.Create('Could not lock the cache in ' + FDir);
    end;
end;

procedure TFileStore.Unlock(Handle: THandle);
begin
  fpClose(Handle); { also releases the flock }
end;

function TFileStore.ReadFile(const Path: string; out ExpiresMs: Int64; out Value: TCacheValue): Boolean;
var
  Handle: THandle;
  Text: string;
  Size, Count, Got: Int64;
begin
  Value := CacheNull;
  ExpiresMs := 0;
  Handle := fpOpen(Path, O_RDONLY or O_CLOEXEC);
  if Handle < 0 then Exit(False);
  try
    Size := FileSeek(Handle, Int64(0), fsFromEnd);
    if Size < 13 then Exit(False);
    FileSeek(Handle, Int64(0), fsFromBeginning);
    SetLength(Text, Size);
    Got := 0;
    while Got < Size do
    begin
      Count := fpRead(Handle, Text[Got + 1], Size - Got);
      if Count <= 0 then Exit(False);
      Inc(Got, Count);
    end;
  finally
    fpClose(Handle);
  end;
  { 13 digits of expiry in ms, then the value }
  if not TryStrToInt64(Copy(Text, 1, 13), ExpiresMs) then Exit(False);
  if (ExpiresMs <> 0) and (ExpiresMs <= ClockMs) then Exit(False);
  try
    Value := DecodeCacheValue(Copy(Text, 14, MaxInt));
  except
    on ECache do Exit(False);
  end;
  Result := True;
end;

procedure TFileStore.WriteFile(const Path: string; ExpiresMs: Int64; const Value: TCacheValue);
var
  Handle: THandle;
  Text, Tmp, Dir: string;
  Count, Put_: Int64;
  Try_: Integer;
begin
  if ExpiresMs > 9999999999999 then ExpiresMs := 0;
  Text := IntToStr(ExpiresMs);
  Text := StringOfChar('0', 13 - Length(Text)) + Text + EncodeCacheValue(Value);
  Dir := ExtractFileDir(Path);
  Tmp := Path + '.' + Str.Random(8);
  for Try_ := 1 to 3 do
  begin
    Handle := fpOpen(Tmp, O_WRONLY or O_CREAT or O_EXCL or O_CLOEXEC, &600);
    if Handle >= 0 then Break;
    ForceDirectories(Dir); { another thread may have cleared the folder }
  end;
  if Handle < 0 then raise ECache.Create('Could not write the cache in ' + FDir);
  Put_ := 0;
  while Put_ < Length(Text) do
  begin
    Count := fpWrite(Handle, Text[Put_ + 1], Length(Text) - Put_);
    if Count <= 0 then
    begin
      if fpGetErrno = ESysEINTR then Continue;
      Break;
    end;
    Inc(Put_, Count);
  end;
  fpClose(Handle);
  if (Put_ < Length(Text)) or (fpRename(Tmp, Path) <> 0) then
  begin
    fpUnlink(Tmp);
    raise ECache.Create('Could not write the cache in ' + FDir);
  end;
end;

function TFileStore.Get(const Key: string; out Value: TCacheValue): Boolean;
var
  Finish: Int64;
begin
  Result := ReadFile(PathOf(Key), Finish, Value);
end;

procedure TFileStore.Put(const Key: string; const Value: TCacheValue; Seconds: Int64);
var
  Handle: THandle;
begin
  { with the lock: an Increment in between must not be lost }
  Handle := LockKey(Key);
  try
    WriteFile(PathOf(Key), ExpiryOf(Seconds), Value);
  finally
    Unlock(Handle);
  end;
end;

function TFileStore.Add(const Key: string; const Value: TCacheValue; Seconds: Int64): Boolean;
var
  Handle: THandle;
  Old: TCacheValue;
  Finish: Int64;
begin
  Handle := LockKey(Key);
  try
    Result := not ReadFile(PathOf(Key), Finish, Old);
    if Result then WriteFile(PathOf(Key), ExpiryOf(Seconds), Value);
  finally
    Unlock(Handle);
  end;
end;

function TFileStore.Increment(const Key: string; Delta: Int64): Int64;
var
  Handle: THandle;
  Value: TCacheValue;
  Finish: Int64;
begin
  Handle := LockKey(Key);
  try
    Result := Delta;
    if ReadFile(PathOf(Key), Finish, Value) then
    begin
      if Value.Kind <> ckInt then NotInt(Key);
      Result := SafeAdd(Value.Int, Delta, Key);
    end
    else
      Finish := 0;
    WriteFile(PathOf(Key), Finish, Result);
  finally
    Unlock(Handle);
  end;
end;

function TFileStore.Pull(const Key: string; out Value: TCacheValue): Boolean;
var
  Handle: THandle;
  Finish: Int64;
begin
  Handle := LockKey(Key);
  try
    Result := ReadFile(PathOf(Key), Finish, Value);
    fpUnlink(PathOf(Key));
  finally
    Unlock(Handle);
  end;
end;

function TFileStore.Forget(const Key: string): Boolean;
var
  Value: TCacheValue;
begin
  Result := Pull(Key, Value);
end;

function TFileStore.Touch(const Key: string; Seconds: Int64): Boolean;
var
  Handle: THandle;
  Value: TCacheValue;
  Finish: Int64;
begin
  Handle := LockKey(Key);
  try
    Result := ReadFile(PathOf(Key), Finish, Value);
    if Result then WriteFile(PathOf(Key), ExpiryOf(Seconds), Value);
  finally
    Unlock(Handle);
  end;
end;

function IsHex(const Text: string): Boolean;
var
  Character: Char;
begin
  for Character in Text do
    if not (Character in ['0'..'9', 'a'..'f']) then Exit(False);
  Result := Text <> '';
end;

{ only enters folders and deletes files with names that this cache creates }
procedure TFileStore.Walk(const Dir: string; OnlyExpired: Boolean; var Count: Int64);
var
  Entry: TSearchRec;
  Finish: Int64;
  Value: TCacheValue;
  Handle: THandle;
begin
  if FindFirst(Dir + '/*', faAnyFile or faSymLink, Entry) = 0 then
  try
    repeat
      if (Entry.Attr and faSymLink) <> 0 then Continue;
      if (Entry.Attr and faDirectory) <> 0 then
      begin
        if (Length(Entry.Name) = 2) and IsHex(Entry.Name) then Walk(Dir + '/' + Entry.Name, OnlyExpired, Count);
        Continue;
      end;
      if (Length(Entry.Name) < 40) or not IsHex(Copy(Entry.Name, 1, 40)) then Continue;
      if OnlyExpired and (Length(Entry.Name) = 40) and ReadFile(Dir + '/' + Entry.Name, Finish, Value) then Continue;
      { with the lock held nobody is writing this key: a temporary file here was left by a process that crashed,
        and the expired one may have been rewritten (or the lock reacquired) since the read above }
      Handle := LockSlot(Copy(Entry.Name, 39, 2));
      try
        if OnlyExpired and (Length(Entry.Name) = 40) and ReadFile(Dir + '/' + Entry.Name, Finish, Value) then Continue;
        if (fpUnlink(Dir + '/' + Entry.Name) = 0) and (Length(Entry.Name) = 40) then Inc(Count);
      finally
        Unlock(Handle);
      end;
    until FindNext(Entry) <> 0;
  finally
    FindClose(Entry);
  end;
end;

procedure TFileStore.Flush;
var
  Count: Int64;
begin
  Count := 0;
  Walk(FDir, False, Count);
end;

function TFileStore.Prune: Int64;
begin
  Result := 0;
  Walk(FDir, True, Result);
end;

function TFileStore.Hit(const Key: string; Delta, Max, Seconds: Int64; out Total, ResetMs: Int64): Boolean;
var
  Handle: THandle;
  Value: TCacheValue;
  Finish: Int64;
begin
  Handle := LockKey(Key);
  try
    if not ReadFile(PathOf(Key), Finish, Value) then
    begin
      Total := 0;
      ResetMs := 0;
      if Delta < 0 then Exit(True);
      Value := 0;
      Finish := ExpiryOf(Seconds);
    end
    else if Value.Kind <> ckInt then NotInt(Key);
    Result := (Max <= 0) or (Value.Int + Delta <= Max);
    if Result then
    begin
      Value.Int := SafeAdd(Value.Int, Delta, Key);
      WriteFile(PathOf(Key), Finish, Value);
    end;
    Total := Value.Int;
    if Finish = 0 then ResetMs := 0 else ResetMs := Finish - ClockMs;
  finally
    Unlock(Handle);
  end;
end;

procedure TFileStore.Peek(const Key: string; out Total, ResetMs: Int64);
var
  Value: TCacheValue;
begin
  Total := 0;
  ResetMs := 0;
  if not ReadFile(PathOf(Key), ResetMs, Value) then
  begin
    ResetMs := 0;
    Exit;
  end;
  Total := Value.AsInt;
  if ResetMs <> 0 then Dec(ResetMs, ClockMs);
end;

function LockFile(const Name: string): string;
begin
  Result := 'lock'#0 + Name;
end;

function TFileStore.Acquire(const Name, Owner: string; Seconds: Int64): Boolean;
begin
  Result := Add(LockFile(Name), Owner, Seconds);
end;

function TFileStore.LockOwner(const Name: string): string;
var
  Value: TCacheValue;
begin
  Get(LockFile(Name), Value);
  Result := Value.Text;
end;

function TFileStore.Release(const Name, Owner: string): Boolean;
var
  Handle: THandle;
  Key: string;
begin
  Key := LockFile(Name);
  Handle := LockKey(Key);
  try
    Result := LockOwner(Name) = Owner;
    if Result then fpUnlink(PathOf(Key));
  finally
    Unlock(Handle);
  end;
end;

function TFileStore.Refresh(const Name, Owner: string; Seconds: Int64): Boolean;
var
  Handle: THandle;
  Key: string;
begin
  Key := LockFile(Name);
  Handle := LockKey(Key);
  try
    Result := LockOwner(Name) = Owner;
    if Result then WriteFile(PathOf(Key), ExpiryOf(Seconds), Owner);
  finally
    Unlock(Handle);
  end;
end;

procedure TFileStore.ForceRelease(const Name: string);
begin
  Forget(LockFile(Name));
end;

procedure TFileStore.FlushLocks;
begin
  raise ECache.Create('The file cache keeps locks and values together: use Flush');
end;

{ ---------- TRedisStore ---------- }

constructor TRedisStore.Create(ARedis: TRedis; const Prefix: string);
begin
  FRedis := ARedis;
  FPrefix := Prefix;
end;

function TRedisStore.Get(const Key: string; out Value: TCacheValue): Boolean;
var
  Text: string;
begin
  Result := FRedis.TryGet(FPrefix + Key, Text);
  if Result then Value := DecodeCacheValue(Text) else Value := CacheNull;
end;

procedure TRedisStore.Put(const Key: string; const Value: TCacheValue; Seconds: Int64);
begin
  FRedis.Put(FPrefix + Key, EncodeCacheValue(Value), Seconds);
end;

function TRedisStore.Add(const Key: string; const Value: TCacheValue; Seconds: Int64): Boolean;
begin
  Result := FRedis.SetNx(FPrefix + Key, EncodeCacheValue(Value), Seconds);
end;

function TRedisStore.Increment(const Key: string; Delta: Int64): Int64;
begin
  Result := FRedis.Incr(FPrefix + Key, Delta);
end;

function TRedisStore.Pull(const Key: string; out Value: TCacheValue): Boolean;
var
  Text: string;
begin
  Result := FRedis.GetDel(FPrefix + Key, Text);
  if Result then Value := DecodeCacheValue(Text) else Value := CacheNull;
end;

function TRedisStore.Forget(const Key: string): Boolean;
begin
  Result := FRedis.Del(FPrefix + Key) > 0;
end;

function TRedisStore.Touch(const Key: string; Seconds: Int64): Boolean;
begin
  if Seconds > 0 then Exit(FRedis.Expire(FPrefix + Key, Seconds));
  Result := FRedis.Exists(FPrefix + Key);
  if Result then FRedis.Persist(FPrefix + Key);
end;

function GlobText(const Text: string): string;
var
  Character: Char;
begin
  Result := '';
  for Character in Text do
  begin
    if Character in ['*', '?', '[', ']', '\', '^', '-'] then Result := Result + '\';
    Result := Result + Character;
  end;
end;

procedure TRedisStore.DeleteMatching(const Pattern: string);
var
  Keys, Part: TStringArray;
  Index: Integer;
begin
  Keys := FRedis.Keys(GlobText(FPrefix) + Pattern);
  Index := 0;
  while Index < Length(Keys) do
  begin
    Part := Copy(Keys, Index, 1000);
    FRedis.Del(Part);
    Inc(Index, 1000);
  end;
end;

procedure TRedisStore.Flush;
begin
  DeleteMatching('*');
end;

function TRedisStore.Hit(const Key: string; Delta, Max, Seconds: Int64; out Total, ResetMs: Int64): Boolean;
const
  Script =
    'local v = tonumber(redis.call(''GET'', KEYS[1]) or ''0'') ' +
    'local d, m = tonumber(ARGV[1]), tonumber(ARGV[2]) ' +
    'if d < 0 and redis.call(''EXISTS'', KEYS[1]) == 0 then return {1, 0, 0} end ' +
    'local ok = 1 ' +
    'if m > 0 and v + d > m then ok = 0 else v = redis.call(''INCRBY'', KEYS[1], ARGV[1]) end ' +
    'local t = redis.call(''PTTL'', KEYS[1]) ' +
    'if ok == 1 and t < 0 then redis.call(''PEXPIRE'', KEYS[1], ARGV[3]) t = tonumber(ARGV[3]) end ' +
    'return {ok, v, t}';
var
  Reply: TRedisReply;
begin
  Reply := FRedis.Eval(Script, [FPrefix + Key], [IntToStr(Delta), IntToStr(Max), IntToStr(Seconds * 1000)]);
  Result := Reply.Items[0].Int = 1;
  Total := Reply.Items[1].Int;
  ResetMs := Reply.Items[2].Int;
  if ResetMs < 0 then ResetMs := Seconds * 1000;
end;

procedure TRedisStore.Peek(const Key: string; out Total, ResetMs: Int64);
var
  Reply: TRedisReply;
begin
  Reply := FRedis.Eval('return {redis.call(''GET'', KEYS[1]) or ''0'', redis.call(''PTTL'', KEYS[1])}', [FPrefix + Key], []);
  Total := Reply.Items[0].AsInt;
  ResetMs := Reply.Items[1].Int;
  if ResetMs < 0 then ResetMs := 0;
end;

function TRedisStore.Acquire(const Name, Owner: string; Seconds: Int64): Boolean;
begin
  Result := FRedis.SetNx(FPrefix + 'lock:' + Name, Owner, Seconds);
end;

function TRedisStore.Release(const Name, Owner: string): Boolean;
begin
  Result := FRedis.Eval('if redis.call(''GET'', KEYS[1]) == ARGV[1] then return redis.call(''DEL'', KEYS[1]) end return 0',
    [FPrefix + 'lock:' + Name], [Owner]).Int = 1;
end;

function TRedisStore.Refresh(const Name, Owner: string; Seconds: Int64): Boolean;
begin
  Result := FRedis.Eval('if redis.call(''GET'', KEYS[1]) ~= ARGV[1] then return 0 end ' +
    'if ARGV[2] == ''0'' then redis.call(''PERSIST'', KEYS[1]) else redis.call(''EXPIRE'', KEYS[1], ARGV[2]) end return 1',
    [FPrefix + 'lock:' + Name], [Owner, IntToStr(Seconds)]).Int = 1;
end;

function TRedisStore.LockOwner(const Name: string): string;
begin
  Result := FRedis.Get(FPrefix + 'lock:' + Name);
end;

procedure TRedisStore.ForceRelease(const Name: string);
begin
  FRedis.Del(FPrefix + 'lock:' + Name);
end;

procedure TRedisStore.FlushLocks;
begin
  DeleteMatching('lock:*');
end;

function TRedisStore.SupportsTags: Boolean;
begin
  Result := True;
end;

function TRedisStore.TagKey(const Tags: TStringArray; const Key: string): string;
var
  I: Integer;
  Text: string;
begin
  Text := '';
  for I := 0 to High(Tags) do Text := Text + Tags[I] + '|';
  Result := Sha1(Text) + ':' + Key;
end;

{ each tag keeps the list of its keys, ordered by expiry }
procedure TRedisStore.TagTrack(const Tags: TStringArray; const FullKey: string; Seconds: Int64);
var
  I: Integer;
  Score: string;
begin
  if Seconds > 0 then Score := IntToStr(ClockMs div 1000 + Seconds) else Score := '+inf';
  for I := 0 to High(Tags) do
    FRedis.Eval('redis.call(''ZADD'', KEYS[1], ARGV[1], ARGV[2]) ' +
      'if tonumber(ARGV[4]) == 1 then redis.call(''ZREMRANGEBYSCORE'', KEYS[1], ''-inf'', ARGV[3]) end return 1',
      [FPrefix + 'tag:' + Tags[I]], [Score, FullKey, IntToStr(ClockMs div 1000), IntToStr(Ord(Random(100) = 0))]);
end;

procedure TRedisStore.TagFlush(const Tags: TStringArray);
var
  I, J: Integer;
  Items: TStringArray;
  Tag: string;
begin
  for I := 0 to High(Tags) do
  begin
    Tag := FPrefix + 'tag:' + Tags[I];
    repeat
      Items := FRedis.ZRange(Tag, 0, 999);
      if Items = nil then Break;
      FRedis.ZRem(Tag, Items);
      for J := 0 to High(Items) do Items[J] := FPrefix + Items[J];
      FRedis.Del(Items);
    until False;
  end;
end;

{ ---------- TNullStore ---------- }

function TNullStore.Get(const Key: string; out Value: TCacheValue): Boolean;
begin
  Value := CacheNull;
  Result := False;
end;

procedure TNullStore.Put(const Key: string; const Value: TCacheValue; Seconds: Int64);
begin
end;

function TNullStore.Add(const Key: string; const Value: TCacheValue; Seconds: Int64): Boolean;
begin
  Result := True;
end;

function TNullStore.Increment(const Key: string; Delta: Int64): Int64;
begin
  Result := Delta;
end;

function TNullStore.Pull(const Key: string; out Value: TCacheValue): Boolean;
begin
  Result := Get(Key, Value);
end;

function TNullStore.Forget(const Key: string): Boolean;
begin
  Result := False;
end;

function TNullStore.Touch(const Key: string; Seconds: Int64): Boolean;
begin
  Result := False;
end;

procedure TNullStore.Flush;
begin
end;

function TNullStore.Hit(const Key: string; Delta, Max, Seconds: Int64; out Total, ResetMs: Int64): Boolean;
begin
  Total := Delta;
  ResetMs := Seconds * 1000;
  Result := True;
end;

procedure TNullStore.Peek(const Key: string; out Total, ResetMs: Int64);
begin
  Total := 0;
  ResetMs := 0;
end;

function TNullStore.Acquire(const Name, Owner: string; Seconds: Int64): Boolean;
begin
  Result := True;
end;

function TNullStore.Release(const Name, Owner: string): Boolean;
begin
  Result := True;
end;

function TNullStore.Refresh(const Name, Owner: string; Seconds: Int64): Boolean;
begin
  Result := True;
end;

function TNullStore.LockOwner(const Name: string): string;
begin
  Result := '';
end;

procedure TNullStore.ForceRelease(const Name: string);
begin
end;

procedure TNullStore.FlushLocks;
begin
end;

function TNullStore.SupportsTags: Boolean;
begin
  Result := True;
end;

procedure TNullStore.TagFlush(const Tags: TStringArray);
begin
end;

{ ---------- TCacheLock ---------- }

destructor TCacheLock.Destroy;
begin
  if FHeld then
    try
      Release;
    except
      { if the cache server is down, the lock expiry takes care of it }
      on Exception do ;
    end;
  inherited Destroy;
end;

function TCacheLock.Get: Boolean;
begin
  { the store decides: this object's lock may have expired }
  Result := FStore.Acquire(FName, FOwner, FSeconds);
  if Result then FHeld := True;
end;

function TCacheLock.Get(Proc: TCacheProc): Boolean;
begin
  Result := Self.Get(); { without the parentheses it would be this function's own result }
  if Result then
    try
      Proc();
    finally
      Release;
    end;
end;

function TCacheLock.Block(WaitSeconds: Integer): Boolean;
var
  Limit: QWord;
  Wait: Integer;
begin
  Limit := GetTickCount64 + QWord(WaitSeconds) * 1000;
  Wait := 2;
  while not Get do
  begin
    if GetTickCount64 >= Limit then
      raise ELockTimeout.Create('The lock "' + EscapeControls(FName) + '" was not released in time');
    { random: waiters do not all wake up together }
    Sleep(Wait div 2 + Random(Wait div 2 + 1));
    if Wait < LockWaitMax then Wait := Wait * 2;
  end;
  Result := True;
end;

procedure TCacheLock.Block(WaitSeconds: Integer; Proc: TCacheProc);
begin
  Block(WaitSeconds);
  try
    Proc();
  finally
    Release;
  end;
end;

function TCacheLock.Release: Boolean;
begin
  FHeld := False;
  Result := FStore.Release(FName, FOwner);
end;

procedure TCacheLock.ForceRelease;
begin
  FHeld := False;
  FStore.ForceRelease(FName);
end;

function TCacheLock.Refresh(Seconds: Int64): Boolean;
begin
  if Seconds = 0 then Seconds := FSeconds;
  Result := FStore.Refresh(FName, FOwner, Seconds);
end;

function TCacheLock.IsOwnedByCurrentProcess: Boolean;
begin
  Result := FStore.LockOwner(FName) = FOwner;
end;

function TCacheLock.Detach: TCacheLock;
begin
  FHeld := False;
  Result := Self;
end;

{ ---------- single computation per key ---------- }

type
  PFlight = ^TFlight;
  TFlight = record
    Repo: TCacheStore;
    Key: string;
    Thread: TThreadID;
    Waiters: Integer;
    Done, Failed: Boolean;
    Value: TCacheValue;
    Next: PFlight;
  end;

var
  FlightLock: TRTLCriticalSection;
  Flights: PFlight;
  FlightDone: PRTLEvent; { wakes the waiters; each one checks its own }

const
  { kinds of Compute }
  fkFunc = 0;
  fkMethod = 1;
  fkArgFunc = 2;
  fkArgMethod = 3;
  FlightWaitMs = 10000;

function CallFunc(Kind: Byte; const Code: TMethod; const Arg: TCacheValue): TCacheValue;
begin
  case Kind of
    fkFunc: Result := TCacheFunc(Code.Code)();
    fkMethod: Result := TCacheMethod(Code)();
    fkArgFunc: Result := TCacheArgFunc(Code.Code)(Arg);
  else
    Result := TCacheArgMethod(Code)(Arg);
  end;
end;

procedure FreeFlight(Flight: PFlight);
begin
  Dispose(Flight);
end;

{ ---------- background refresh (Flexible) ---------- }

type
  PRefreshTask = ^TRefreshTask;
  TRefreshTask = record
    Repo: TCacheRepository;
    Key, Owner: string;
    Fresh, Stale: Int64;
    Kind: Byte;
    Code: TMethod;
    Arg: TCacheValue;
    Next: PRefreshTask;
  end;

  TRefresher = class(TThread)
  protected
    procedure Execute; override;
  end;

var
  TaskLock: TRTLCriticalSection;
  TaskFirst, TaskLast: PRefreshTask;
  TaskEvent: PRTLEvent;
  Refresher: TRefresher;
  Closing: Boolean = False;

const
  CreatedSuffix = ':flexible:created';

procedure StoreFlexible(Repo: TCacheRepository; const Key: string; const Value: TCacheValue; Stale: Int64);
begin
  if Value.IsNull then Exit;
  Repo.Put(Key, Value, Stale);
  Repo.Put(Key + CreatedSuffix, ClockMs div 1000, Stale);
end;

procedure TRefresher.Execute;
var
  RefreshTask: PRefreshTask;
begin
  while True do
  begin
    EnterCriticalSection(TaskLock);
    RefreshTask := TaskFirst;
    if RefreshTask <> nil then
    begin
      TaskFirst := RefreshTask^.Next;
      if TaskFirst = nil then TaskLast := nil;
    end;
    LeaveCriticalSection(TaskLock);
    if RefreshTask = nil then
    begin
      if Closing then Break;
      RTLEventWaitFor(TaskEvent, 1000);
      Continue;
    end;
    if not Closing then
      try
        BeginScope;
        try
          StoreFlexible(RefreshTask^.Repo, RefreshTask^.Key, CallFunc(RefreshTask^.Kind, RefreshTask^.Code, RefreshTask^.Arg), RefreshTask^.Stale);
        finally
          EndScope;
        end;
      except
        { the old value stays until it expires; the next read tries again }
        on Exception do ;
      end;
    try
      RefreshTask^.Repo.FStore.Release(RefreshTask^.Key + ':flexible', RefreshTask^.Owner);
    except
      on Exception do ;
    end;
    Dispose(RefreshTask);
  end;
  ReleaseThreadScope;
end;

procedure Enqueue(RefreshTask: PRefreshTask);
begin
  EnterCriticalSection(TaskLock);
  RefreshTask^.Next := nil;
  if TaskLast = nil then TaskFirst := RefreshTask else TaskLast^.Next := RefreshTask;
  TaskLast := RefreshTask;
  if Refresher = nil then
  begin
    Refresher := TRefresher.Create(True);
    Refresher.Start;
  end;
  LeaveCriticalSection(TaskLock);
  RTLEventSetEvent(TaskEvent);
end;

{ ---------- TCacheRepository ---------- }

constructor TCacheRepository.Create(const AName: string; AStore: TCacheStore);
begin
  FName := AName;
  FStore := AStore;
end;

destructor TCacheRepository.Destroy;
begin
  if FTags = nil then FStore.Free;
  inherited Destroy;
end;

function TCacheRepository.Full(const Key: string): string;
begin
  if FTags = nil then Result := Key else Result := FStore.TagKey(FTags, Key);
end;

procedure TCacheRepository.Track(const FullKey: string; Seconds: Int64);
begin
  if FTags <> nil then FStore.TagTrack(FTags, FullKey, Seconds);
end;

function TCacheRepository.TryGet(const Key: string; out Value: TCacheValue): Boolean;
begin
  if FTags = nil then Result := FStore.Get(Key, Value) else Result := FStore.Get(Full(Key), Value);
end;

function TCacheRepository.Get(const Key: string): TCacheValue;
begin
  TryGet(Key, Result);
end;

function TCacheRepository.Get(const Key: string; const Default: TCacheValue): TCacheValue;
begin
  if not TryGet(Key, Result) or (Result.Kind = ckNull) then Result := Default;
end;

function TCacheRepository.Has(const Key: string): Boolean;
begin
  Result := not Get(Key).IsNull;
end;

function TCacheRepository.Missing(const Key: string): Boolean;
begin
  Result := not Has(Key);
end;

procedure TCacheRepository.Forever(const Key: string; const Value: TCacheValue);
var
  Entry: string;
begin
  Entry := Full(Key);
  FStore.Put(Entry, Value, 0);
  Track(Entry, 0);
end;

procedure TCacheRepository.Put(const Key: string; const Value: TCacheValue);
begin
  Forever(Key, Value);
end;

procedure TCacheRepository.Put(const Key: string; const Value: TCacheValue; Seconds: Int64);
var
  Entry: string;
begin
  if Seconds <= 0 then
  begin
    Forget(Key);
    Exit;
  end;
  Entry := Full(Key);
  FStore.Put(Entry, Value, Seconds);
  Track(Entry, Seconds);
end;

function TCacheRepository.Add(const Key: string; const Value: TCacheValue; Seconds: Int64): Boolean;
var
  Entry: string;
begin
  if Seconds < 0 then Exit(False);
  Entry := Full(Key);
  Result := FStore.Add(Entry, Value, Seconds);
  if Result then Track(Entry, Seconds);
end;

function TCacheRepository.Pull(const Key: string): TCacheValue;
begin
  FStore.Pull(Full(Key), Result);
end;

function TCacheRepository.Pull(const Key: string; const Default: TCacheValue): TCacheValue;
begin
  if not FStore.Pull(Full(Key), Result) or Result.IsNull then Result := Default;
end;

function TCacheRepository.Forget(const Key: string): Boolean;
begin
  Result := FStore.Forget(Full(Key));
end;

procedure TCacheRepository.Flush;
begin
  if FTags = nil then FStore.Flush else FStore.TagFlush(FTags);
end;

function TCacheRepository.Increment(const Key: string; By: Int64): Int64;
var
  Entry: string;
begin
  Entry := Full(Key);
  Result := FStore.Increment(Entry, By);
  if (FTags <> nil) and (Result = By) then Track(Entry, 0);
end;

function TCacheRepository.Decrement(const Key: string; By: Int64): Int64;
begin
  Result := Increment(Key, -By);
end;

function TCacheRepository.Touch(const Key: string; Seconds: Int64): Boolean;
var
  Entry: string;
begin
  if Seconds <= 0 then
  begin
    Forget(Key);
    Exit(False);
  end;
  Entry := Full(Key);
  Result := FStore.Touch(Entry, Seconds);
  if Result then Track(Entry, Seconds);
end;

function TCacheRepository.Many(const Keys: array of string): TCacheValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Keys));
  for I := 0 to High(Keys) do TryGet(Keys[I], Result[I]);
end;

procedure TCacheRepository.PutMany(const Pairs: array of TCacheValue; Seconds: Int64);
var
  Index: Integer;
begin
  if Odd(Length(Pairs)) then raise ECache.Create('PutMany: provide key and value pairs');
  Index := 0;
  while Index < High(Pairs) do
  begin
    if Seconds = 0 then Forever(Pairs[Index].AsString, Pairs[Index + 1])
    else Put(Pairs[Index].AsString, Pairs[Index + 1], Seconds);
    Inc(Index, 2);
  end;
end;

function TCacheRepository.Compute(const Key: string; Kind: Byte; const Code: TMethod; const Arg: TCacheValue;
  Seconds: Int64; Forever: Boolean; Probe: Boolean): TCacheValue;
var
  Flight: PFlight;
  Proc: ^PFlight;
  Entry: string;
  Limit: QWord;
  Leader: Boolean;
begin
  if Probe and TryGet(Key, Result) and (Result.Kind <> ckNull) then Exit;
  Entry := Full(Key);
  Limit := GetTickCount64 + FlightWaitMs;
  Leader := False;
  Flight := nil;
  repeat
    EnterCriticalSection(FlightLock);
    Flight := Flights;
    while (Flight <> nil) and not ((Flight^.Repo = FStore) and (Flight^.Key = Entry)) do Flight := Flight^.Next;
    if Flight = nil then
    begin
      New(Flight);
      Flight^ := Default(TFlight);
      Flight^.Repo := FStore;
      Flight^.Key := Entry;
      Flight^.Thread := GetCurrentThreadId;
      Flight^.Next := Flights;
      Flights := Flight;
      Leader := True;
    end
    else if Flight^.Thread = GetCurrentThreadId then Flight := nil { Remember inside its own computation }
    else Inc(Flight^.Waiters);
    LeaveCriticalSection(FlightLock);
    if (Flight = nil) or Leader then Break;

    { another thread is computing it }
    repeat
      EnterCriticalSection(FlightLock);
      if Flight^.Done or (GetTickCount64 >= Limit) then Break; { leaves with the lock held }
      LeaveCriticalSection(FlightLock);
      RTLEventWaitFor(FlightDone, 5);
    until False;
    Leader := not Flight^.Done; { waited too long: computes it on its own }
    if not Leader and not Flight^.Failed then Result := Flight^.Value;
    Leader := Leader or Flight^.Failed;
    Dec(Flight^.Waiters);
    if Flight^.Done and (Flight^.Waiters = 0) then FreeFlight(Flight);
    LeaveCriticalSection(FlightLock);
    Flight := nil;
    if not Leader then Exit;
    Leader := False;
    { the thread that was computing failed: tries to take its place }
    if GetTickCount64 >= Limit then Break;
  until False;

  if Flight <> nil then
  begin
    { it may have become ready between the read and getting here }
    Flight^.Failed := True;
  end;
  try
    if Probe and (Flight <> nil) and TryGet(Key, Result) and (Result.Kind <> ckNull) then
      Flight^.Failed := False
    else
    begin
      Result := CallFunc(Kind, Code, Arg);
      if Result.Kind <> ckNull then
        if Forever then Self.Forever(Key, Result) else Put(Key, Result, Seconds);
      if Flight <> nil then Flight^.Failed := False;
    end;
  finally
    if Flight <> nil then
    begin
      EnterCriticalSection(FlightLock);
      Proc := @Flights;
      while Proc^ <> Flight do Proc := @Proc^^.Next;
      Proc^ := Flight^.Next;
      if not Flight^.Failed then Flight^.Value := Result;
      Flight^.Done := True;
      if Flight^.Waiters = 0 then FreeFlight(Flight);
      LeaveCriticalSection(FlightLock);
      RTLEventSetEvent(FlightDone);
    end;
  end;
end;

function PlainCode(Code: Pointer): TMethod;
begin
  Result.Code := Code;
  Result.Data := nil;
end;

function TCacheRepository.Remember(const Key: string; Seconds: Int64; Func: TCacheFunc): TCacheValue;
begin
  Result := Compute(Key, fkFunc, PlainCode(Func), CacheNull, Seconds, False);
end;

function TCacheRepository.Remember(const Key: string; Seconds: Int64; Func: TCacheMethod): TCacheValue;
begin
  Result := Compute(Key, fkMethod, TMethod(Func), CacheNull, Seconds, False);
end;

function TCacheRepository.Remember(const Key: string; Seconds: Int64; Func: TCacheArgFunc; const Arg: TCacheValue): TCacheValue;
begin
  Result := Compute(Key, fkArgFunc, PlainCode(Func), Arg, Seconds, False);
end;

function TCacheRepository.Remember(const Key: string; Seconds: Int64; Func: TCacheArgMethod; const Arg: TCacheValue): TCacheValue;
begin
  Result := Compute(Key, fkArgMethod, TMethod(Func), Arg, Seconds, False);
end;

function TCacheRepository.RememberForever(const Key: string; Func: TCacheFunc): TCacheValue;
begin
  Result := Compute(Key, fkFunc, PlainCode(Func), CacheNull, 0, True);
end;

function TCacheRepository.RememberForever(const Key: string; Func: TCacheMethod): TCacheValue;
begin
  Result := Compute(Key, fkMethod, TMethod(Func), CacheNull, 0, True);
end;

function TCacheRepository.RememberForever(const Key: string; Func: TCacheArgFunc; const Arg: TCacheValue): TCacheValue;
begin
  Result := Compute(Key, fkArgFunc, PlainCode(Func), Arg, 0, True);
end;

function TCacheRepository.RememberForever(const Key: string; Func: TCacheArgMethod; const Arg: TCacheValue): TCacheValue;
begin
  Result := Compute(Key, fkArgMethod, TMethod(Func), Arg, 0, True);
end;

function TCacheRepository.DoFlexible(const Key: string; Fresh, Stale: Int64; Kind: Byte; const Code: TMethod;
  const Arg: TCacheValue): TCacheValue;
var
  Created: TCacheValue;
  Owner: string;
  RefreshTask: PRefreshTask;
begin
  if (Fresh < 0) or (Stale <= Fresh) then raise ECache.Create('Flexible: Stale must be greater than Fresh');
  if FTags <> nil then raise ECache.Create('Flexible does not work with Tags');
  if not TryGet(Key, Result) or Result.IsNull or not TryGet(Key + CreatedSuffix, Created) then
  begin
    Result := Compute(Key, Kind, Code, Arg, Stale, False);
    if not Result.IsNull then Put(Key + CreatedSuffix, ClockMs div 1000, Stale);
    Exit;
  end;
  if Created.AsInt + Fresh > ClockMs div 1000 then Exit;
  { old, but still usable: only one refreshes it }
  Owner := Str.Random(16);
  if not FStore.Acquire(Key + ':flexible', Owner, 60) then Exit;
  if Kind in [fkFunc, fkArgFunc] then
  begin
    New(RefreshTask);
    RefreshTask^ := Default(TRefreshTask);
    RefreshTask^.Repo := Self;
    RefreshTask^.Key := Key;
    RefreshTask^.Owner := Owner;
    RefreshTask^.Stale := Stale;
    RefreshTask^.Kind := Kind;
    RefreshTask^.Code := Code;
    RefreshTask^.Arg := Arg;
    Enqueue(RefreshTask);
    Exit;
  end;
  try
    Created := CallFunc(Kind, Code, Arg);
    StoreFlexible(Self, Key, Created, Stale);
    if not Created.IsNull then Result := Created;
  finally
    FStore.Release(Key + ':flexible', Owner);
  end;
end;

function TCacheRepository.Flexible(const Key: string; Fresh, Stale: Int64; Func: TCacheFunc): TCacheValue;
begin
  Result := DoFlexible(Key, Fresh, Stale, fkFunc, PlainCode(Func), CacheNull);
end;

function TCacheRepository.Flexible(const Key: string; Fresh, Stale: Int64; Func: TCacheMethod): TCacheValue;
begin
  Result := DoFlexible(Key, Fresh, Stale, fkMethod, TMethod(Func), CacheNull);
end;

function TCacheRepository.Flexible(const Key: string; Fresh, Stale: Int64; Func: TCacheArgFunc; const Arg: TCacheValue): TCacheValue;
begin
  Result := DoFlexible(Key, Fresh, Stale, fkArgFunc, PlainCode(Func), Arg);
end;

function TCacheRepository.Tags(const ANames: array of string): TCacheRepository;
var
  I: Integer;
begin
  if not FStore.SupportsTags then raise ECache.Create('The cache "' + FName + '" does not support tags: use array or redis');
  if Length(ANames) = 0 then raise ECache.Create('Provide at least one tag');
  Result := TCacheRepository.Create(FName, FStore);
  SetLength(Result.FTags, Length(ANames));
  for I := 0 to High(ANames) do Result.FTags[I] := ANames[I];
  Scope.Own(Result);
end;

function TCacheRepository.Tags(const AName: string): TCacheRepository;
begin
  Result := Tags([AName]);
end;

function TCacheRepository.Lock(const AName: string; Seconds: Int64; const Owner: string): TCacheLock;
begin
  Scope; { the scope is what releases the lock }
  if Seconds < 0 then raise ECache.Create('Invalid lock expiry');
  Result := TCacheLock.Create;
  Result.FStore := FStore;
  Result.FName := AName;
  Result.FSeconds := Seconds;
  Result.FOwner := Owner;
  if Owner = '' then Result.FOwner := Str.Random(24);
end;

function TCacheRepository.RestoreLock(const AName, Owner: string): TCacheLock;
begin
  if Owner = '' then raise ECache.Create('Provide the lock owner');
  Result := Lock(AName, 0, Owner);
end;

procedure TCacheRepository.FlushLocks;
begin
  FStore.FlushLocks;
end;

procedure TCacheRepository.WithoutOverlapping(const AName: string; Proc: TCacheProc; LockFor: Int64; WaitFor: Integer);
begin
  Lock(AName, LockFor).Block(WaitFor, Proc);
end;

function TCacheRepository.Prune: Int64;
begin
  Result := FStore.Prune;
end;

function TCacheRepository.Store(const AName: string): TCacheRepository;
var
  I: Integer;
begin
  for I := 0 to High(Repos) do
    if Repos[I].FName = AName then Exit(Repos[I]);
  raise ECache.Create('Cache not configured: ' + AName);
end;

procedure TCacheRepository.AddStore(const AName: string; AStore: TCacheStore);
var
  I: Integer;
begin
  for I := 0 to High(Repos) do
    if Repos[I].FName = AName then
    begin
      Repos[I].FStore.Free;
      Repos[I].FStore := AStore;
      Exit;
    end;
  SetLength(Repos, Length(Repos) + 1);
  Repos[High(Repos)] := TCacheRepository.Create(AName, AStore);
end;

procedure TCacheRepository.SetDefault(const AName: string);
begin
  Default_ := Store(AName);
end;

procedure TCacheRepository.ConfigureFromEnv;
var
  Chosen, Prefix: string;
begin
  Prefix := EnvStr('CACHE_PREFIX', Str.Slug(EnvStr('APP_NAME', 'clermont')) + '-cache-');
  AddStore('array', TArrayStore.Create(EnvInt('CACHE_ARRAY_MB', 64) * 1024 * 1024));
  AddStore('file', TFileStore.Create(EnvStr('CACHE_PATH', 'storage/framework/cache/data')));
  Chosen := EnvStr('CACHE_STORE', 'array');
  if (Chosen = 'redis') or (EnvStr('REDIS_HOST') + EnvStr('REDIS_URL') <> '') then
    AddStore('redis', TRedisStore.Create(Redis.Connection(EnvStr('REDIS_CACHE_CONNECTION', 'cache')), Prefix));
  if Chosen = 'database' then
  begin
    if DatabaseCacheFactory = nil then raise ECache.Create('CACHE_STORE=database: add Clermont.Cache.Database to the program''s uses');
    AddStore('database', DatabaseCacheFactory());
  end;
  SetDefault(Chosen);
end;

procedure Shutdown;
var
  I: Integer;
  RefreshTask: PRefreshTask;
begin
  Closing := True;
  if Refresher <> nil then
  begin
    RTLEventSetEvent(TaskEvent);
    Refresher.WaitFor;
    FreeAndNil(Refresher);
  end;
  while TaskFirst <> nil do
  begin
    RefreshTask := TaskFirst;
    TaskFirst := RefreshTask^.Next;
    Dispose(RefreshTask);
  end;
  for I := 0 to High(Repos) do Repos[I].Free;
  Repos := nil;
end;

initialization
  TAesPrng.Main.FillRandom(@HashSeed, SizeOf(HashSeed));
  InitCriticalSection(FlightLock);
  InitCriticalSection(TaskLock);
  FlightDone := RTLEventCreate;
  TaskEvent := RTLEventCreate;
  SetLength(Repos, 1);
  Repos[0] := TCacheRepository.Create('array', TArrayStore.Create);
  Default_ := Repos[0];
  Default_.AddStore('null', TNullStore.Create);

finalization
  Shutdown;
  RTLEventDestroy(FlightDone);
  RTLEventDestroy(TaskEvent);
  DoneCriticalSection(FlightLock);
  DoneCriticalSection(TaskLock);

end.
