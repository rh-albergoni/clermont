{ Calls to the SQLite library of the system (libsqlite3), loaded only when a SQLite connection is opened. }
unit Clermont.Db.Sqlite.Lib;

{$mode objfpc}{$H+}

interface

const
  SQLITE_OK = 0;
  SQLITE_ERROR = 1;
  SQLITE_BUSY = 5;
  SQLITE_LOCKED = 6;
  SQLITE_ROW = 100;
  SQLITE_DONE = 101;
  CONSTRAINT_FOREIGNKEY = 787;
  CONSTRAINT_PRIMARYKEY = 1555;
  CONSTRAINT_UNIQUE = 2067;
  { read and write, create, one thread at a time per connection }
  OPEN_FLAGS = $2 or $4 or $8000;
  { function whose result depends only on the arguments, with UTF-8 text }
  UTF8 = 1;
  DETERMINISTIC = $801;
  TYPE_INTEGER = 1;
  TYPE_FLOAT = 2;
  TYPE_TEXT = 3;
  TYPE_NULL = 5;
  STATUS_REPREPARE = 5;

type
  THandle_ = Pointer;
  TCallback = procedure(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
  TCompare = function(Arg: Pointer; LeftSize: LongInt; Left: PChar; RightSize: LongInt; Right: PChar): LongInt; cdecl;

const
  { SQLite makes its own copy of the text }
  Transient = Pointer(-1);

var
  sqlite3_open_v2: function(Name: PChar; out Conn: THandle_; Flags: LongInt; Vfs: PChar): LongInt; cdecl;
  sqlite3_close_v2: function(Conn: THandle_): LongInt; cdecl;
  sqlite3_errmsg: function(Conn: THandle_): PChar; cdecl;
  sqlite3_extended_errcode: function(Conn: THandle_): LongInt; cdecl;
  sqlite3_busy_timeout: function(Conn: THandle_; Ms: LongInt): LongInt; cdecl;
  sqlite3_prepare_v2: function(Conn: THandle_; Sql: PChar; Bytes: LongInt; out Statement: THandle_; out Tail: PChar): LongInt; cdecl;
  sqlite3_finalize: function(Statement: THandle_): LongInt; cdecl;
  sqlite3_step: function(Statement: THandle_): LongInt; cdecl;
  sqlite3_reset: function(Statement: THandle_): LongInt; cdecl;
  sqlite3_clear_bindings: function(Statement: THandle_): LongInt; cdecl;
  sqlite3_stmt_status: function(Statement: THandle_; Op, Reset: LongInt): LongInt; cdecl;
  sqlite3_stmt_readonly: function(Statement: THandle_): LongInt; cdecl;
  sqlite3_bind_parameter_count: function(Statement: THandle_): LongInt; cdecl;
  sqlite3_bind_null: function(Statement: THandle_; Index: LongInt): LongInt; cdecl;
  sqlite3_bind_int64: function(Statement: THandle_; Index: LongInt; Value: Int64): LongInt; cdecl;
  sqlite3_bind_double: function(Statement: THandle_; Index: LongInt; Value: Double): LongInt; cdecl;
  sqlite3_bind_text: function(Statement: THandle_; Index: LongInt; Text: PChar; Bytes: LongInt; Free: Pointer): LongInt; cdecl;
  sqlite3_bind_blob: function(Statement: THandle_; Index: LongInt; Data: PChar; Bytes: LongInt; Free: Pointer): LongInt; cdecl;
  sqlite3_column_count: function(Statement: THandle_): LongInt; cdecl;
  sqlite3_column_name: function(Statement: THandle_; Index: LongInt): PChar; cdecl;
  sqlite3_column_decltype: function(Statement: THandle_; Index: LongInt): PChar; cdecl;
  sqlite3_column_type: function(Statement: THandle_; Index: LongInt): LongInt; cdecl;
  sqlite3_column_int64: function(Statement: THandle_; Index: LongInt): Int64; cdecl;
  sqlite3_column_double: function(Statement: THandle_; Index: LongInt): Double; cdecl;
  sqlite3_column_text: function(Statement: THandle_; Index: LongInt): PChar; cdecl;
  sqlite3_column_blob: function(Statement: THandle_; Index: LongInt): PChar; cdecl;
  sqlite3_column_bytes: function(Statement: THandle_; Index: LongInt): LongInt; cdecl;
  sqlite3_changes: function(Conn: THandle_): LongInt; cdecl;
  sqlite3_total_changes: function(Conn: THandle_): LongInt; cdecl;
  sqlite3_last_insert_rowid: function(Conn: THandle_): Int64; cdecl;
  sqlite3_get_autocommit: function(Conn: THandle_): LongInt; cdecl;
  sqlite3_create_function_v2: function(Conn: THandle_; Name: PChar; Args, Encoding: LongInt; App: Pointer; Func: TCallback;
    Step, Final, Free: Pointer): LongInt; cdecl;
  sqlite3_value_text: function(Value: Pointer): PChar; cdecl;
  sqlite3_value_bytes: function(Value: Pointer): LongInt; cdecl;
  sqlite3_result_int: procedure(Context: THandle_; Value: LongInt); cdecl;
  sqlite3_result_null: procedure(Context: THandle_); cdecl;
  sqlite3_create_collation: function(Conn: THandle_; Name: PChar; Encoding: LongInt; Arg: Pointer; Compare: TCompare): LongInt; cdecl;
  sqlite3_user_data: function(Context: THandle_): Pointer; cdecl;
  sqlite3_value_type: function(Value: Pointer): LongInt; cdecl;
  sqlite3_value_double: function(Value: Pointer): Double; cdecl;
  sqlite3_value_int64: function(Value: Pointer): Int64; cdecl;
  sqlite3_result_value: procedure(Context: THandle_; Value: Pointer); cdecl;
  sqlite3_result_double: procedure(Context: THandle_; Value: Double); cdecl;
  sqlite3_result_text: procedure(Context: THandle_; Text: PChar; Bytes: LongInt; Free: Pointer); cdecl;
  sqlite3_result_error: procedure(Context: THandle_; Text: PChar; Bytes: LongInt); cdecl;

{ once per program; error if the library is not installed }
procedure LoadSqlite;

implementation

uses
  SysUtils, DynLibs, Clermont.Db.Driver;

const
  {$ifdef windows}
  LibraryNames: array[0..0] of string = ('sqlite3.dll');
  {$else}{$ifdef darwin}
  LibraryNames: array[0..0] of string = ('libsqlite3.dylib');
  {$else}
  LibraryNames: array[0..1] of string = ('libsqlite3.so.0', 'libsqlite3.so');
  {$endif}{$endif}

var
  LibraryLock: TRTLCriticalSection;
  LibraryHandle: TLibHandle = NilHandle;

procedure LoadSqlite;
var
  Name: string;
  Found: TLibHandle;

  function Need(const Symbol: string): Pointer;
  begin
    Result := GetProcAddress(Found, Symbol);
    if Result = nil then raise EDb.Create(0, '', 'The SQLite library is too old: ' + Symbol + ' is missing');
  end;

begin
  EnterCriticalSection(LibraryLock);
  try
    if LibraryHandle <> NilHandle then Exit;
    Found := NilHandle;
    for Name in LibraryNames do
      if Found = NilHandle then Found := LoadLibrary(Name);
    if Found = NilHandle then
      raise EDb.Create(0, '', 'SQLite library not found. Install it (Ubuntu: apt install libsqlite3-0)');
    Pointer(sqlite3_open_v2) := Need('sqlite3_open_v2');
    Pointer(sqlite3_close_v2) := Need('sqlite3_close_v2');
    Pointer(sqlite3_errmsg) := Need('sqlite3_errmsg');
    Pointer(sqlite3_extended_errcode) := Need('sqlite3_extended_errcode');
    Pointer(sqlite3_busy_timeout) := Need('sqlite3_busy_timeout');
    Pointer(sqlite3_prepare_v2) := Need('sqlite3_prepare_v2');
    Pointer(sqlite3_finalize) := Need('sqlite3_finalize');
    Pointer(sqlite3_step) := Need('sqlite3_step');
    Pointer(sqlite3_reset) := Need('sqlite3_reset');
    Pointer(sqlite3_clear_bindings) := Need('sqlite3_clear_bindings');
    Pointer(sqlite3_stmt_status) := Need('sqlite3_stmt_status');
    Pointer(sqlite3_stmt_readonly) := Need('sqlite3_stmt_readonly');
    Pointer(sqlite3_bind_parameter_count) := Need('sqlite3_bind_parameter_count');
    Pointer(sqlite3_bind_null) := Need('sqlite3_bind_null');
    Pointer(sqlite3_bind_int64) := Need('sqlite3_bind_int64');
    Pointer(sqlite3_bind_double) := Need('sqlite3_bind_double');
    Pointer(sqlite3_bind_text) := Need('sqlite3_bind_text');
    Pointer(sqlite3_bind_blob) := Need('sqlite3_bind_blob');
    Pointer(sqlite3_column_count) := Need('sqlite3_column_count');
    Pointer(sqlite3_column_name) := Need('sqlite3_column_name');
    Pointer(sqlite3_column_decltype) := Need('sqlite3_column_decltype');
    Pointer(sqlite3_column_type) := Need('sqlite3_column_type');
    Pointer(sqlite3_column_int64) := Need('sqlite3_column_int64');
    Pointer(sqlite3_column_double) := Need('sqlite3_column_double');
    Pointer(sqlite3_column_text) := Need('sqlite3_column_text');
    Pointer(sqlite3_column_blob) := Need('sqlite3_column_blob');
    Pointer(sqlite3_column_bytes) := Need('sqlite3_column_bytes');
    Pointer(sqlite3_changes) := Need('sqlite3_changes');
    Pointer(sqlite3_total_changes) := Need('sqlite3_total_changes');
    Pointer(sqlite3_last_insert_rowid) := Need('sqlite3_last_insert_rowid');
    Pointer(sqlite3_get_autocommit) := Need('sqlite3_get_autocommit');
    Pointer(sqlite3_create_function_v2) := Need('sqlite3_create_function_v2');
    Pointer(sqlite3_value_text) := Need('sqlite3_value_text');
    Pointer(sqlite3_value_bytes) := Need('sqlite3_value_bytes');
    Pointer(sqlite3_result_int) := Need('sqlite3_result_int');
    Pointer(sqlite3_result_null) := Need('sqlite3_result_null');
    Pointer(sqlite3_create_collation) := Need('sqlite3_create_collation');
    Pointer(sqlite3_user_data) := Need('sqlite3_user_data');
    Pointer(sqlite3_value_type) := Need('sqlite3_value_type');
    Pointer(sqlite3_value_double) := Need('sqlite3_value_double');
    Pointer(sqlite3_value_int64) := Need('sqlite3_value_int64');
    Pointer(sqlite3_result_value) := Need('sqlite3_result_value');
    Pointer(sqlite3_result_double) := Need('sqlite3_result_double');
    Pointer(sqlite3_result_text) := Need('sqlite3_result_text');
    Pointer(sqlite3_result_error) := Need('sqlite3_result_error');
    LibraryHandle := Found;
  finally
    LeaveCriticalSection(LibraryLock);
  end;
end;

initialization
  InitCriticalSection(LibraryLock);

finalization
  DoneCriticalSection(LibraryLock);

end.
