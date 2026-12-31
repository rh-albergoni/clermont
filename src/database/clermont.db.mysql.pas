{ MySQL/MariaDB driver in pure Pascal: speaks the protocol directly, without libmysqlclient.
  Uses prepared statements and the binary protocol. }
unit Clermont.Db.MySql;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Db.Driver;

implementation

uses
  mormot.core.base, mormot.core.os, mormot.net.sock,
  {$ifdef unix}mormot.lib.openssl11,{$endif}
  mormot.crypt.core, mormot.crypt.rsa;

const
  CLIENT_FOUND_ROWS = $2;
  CLIENT_CONNECT_WITH_DB = $8;
  CLIENT_SSL = $800;
  CLIENT_BASE = $1 or CLIENT_FOUND_ROWS or $4 or $200 or $2000 or $8000 or $20000 or $40000 or $80000;
  CLIENT_AUTH_LENENC = $200000;
  CLIENT_DEPRECATE_EOF = $1000000;
  SERVER_MORE_RESULTS = 8;
  MaxPacket = $FFFFFF;
  Utf8mb4 = 45;

type
  TMyStmt = class(TDbStmt)
  public
    Id: Cardinal;
    Params: Integer;
    Sql: string;
    Hash: Cardinal;
    Used: QWord;
    Next: TMyStmt;
    Types: array of record Kind: Byte; Flags: Word; end;
  end;

  TMyConn = class(TDbConn)
  private
    FSock: TCrtSocket;
    FBuf: PByte;
    FCap, FPos, FEnd: PtrInt;
    FBig: RawByteString;
    FOut: RawByteString;
    FOutLen: PtrInt;
    FSeq: Byte;
    FEofStyle: Boolean; { old server: sends EOF packets }
    FStmts: array[0..127] of TMyStmt;
    FStmtCount, FMaxStmts: Integer;
    FTick: QWord;
    FCells: array of TDbCell;
    procedure Lost(const Msg: string);
    procedure Need(Count: PtrInt);
    function ReadPacket(out Len: PtrInt): PByte;
    procedure Put(Address: Pointer; Len: PtrInt);
    procedure PutByte(Code: Byte);
    procedure PutInt(Value: QWord; Bytes: Integer);
    procedure PutLenStr(const Text: string);
    procedure Start;
    procedure Send;
    procedure Fail(Cursor: PByte; Len: PtrInt);
    procedure Handshake(const Settings: TDbConfig);
    function ReadOk(Cursor: PByte; Len: PtrInt; var Res: TDbResult): Word;
    procedure ReadColumn(Statement: TMyStmt; Index: Integer; Compare: Boolean);
    procedure SkipEof;
    function Prepare(const Sql: string): TMyStmt;
    procedure Close(Statement: TMyStmt);
    procedure Evict;
    procedure DecodeRow(Statement: TMyStmt; Cursor: PByte);
    procedure DoRun(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult);
    procedure ReadResults(Statement: TMyStmt; Sink: TDbSink; out Res: TDbResult);
  public
    constructor Create(const Settings: TDbConfig);
    destructor Destroy; override;
    procedure Run(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult); override;
    procedure Exec(const Sql: string); override;
    function StillOpen: Boolean; override;
    procedure SetReadTimeout(Ms: Integer); override;
  end;

  TMyDialect = class(TDbDialect)
  public
    function Quote(const Name: string): string; override;
    { ==== schema ==== }
    function QuoteAny(const Name: string): string; override;
    function QuoteText(const Text: string): string; override;
    function CompileTable(Table: TTableDef): TStringArray; override;
    function TableExistsSql: string; override;
    function TablesSql: string; override;
    function ViewsSql: string; override;
    function ColumnsSql: string; override;
    function IndexesSql: string; override;
    function ForeignKeysSql: string; override;
    function ServerSql: string; override;
    function OpenConnectionsSql: string; override;
    function IsUnknownDatabase(E: EDb): Boolean; override;
    function DumpSchema(Fetch: TDbFetch): string; override;
    function MigrationLockSql(TimeoutSeconds: Integer): string; override;
    function MigrationUnlockSql: string; override;
    function DisableForeignSql: string; override;
    function EnableForeignSql: string; override;
    { ==== schema: end ==== }
    function UpsertTail(const QuotedKeys, QuotedCols: array of string): string; override;
    function MaxParams: Integer; override;
    function SkipLocked: string; override;
    function SharedLock: string; override;
    function JsonValue(const Col, Path: string): string; override;
    function JsonBool(const Col, Path, Op: string; Value: Boolean): string; override;
    function JsonContains(const Col, Path: string): string; override;
    function JsonHasKey(const Col, Path: string): string; override;
    function JsonLength(const Col, Path: string): string; override;
    function JsonSet(const Col, Path: string; AsJson: Boolean): string; override;
    function DatePart(Part: TDatePart; const Col: string): string; override;
    function Like(const Col: string; Negate, CaseSensitive: Boolean): string; override;
    function FullText(const Cols, Mode: string): string; override;
    function NullSafeEquals(const Col: string): string; override;
    function RandomOrder(Seed: Int64): string; override;
    function InsertIgnore(const InsertSql: string): string; override;
    function EmptyInsert(const QTable: string): string; override;
    function UpdateSql(const QTable, QAlias, Joins, Sets, Tail: string): string; override;
    function DeleteSql(const QTable, QAlias, Joins, Tail: string): string; override;
  end;

  TMyDriver = class(TDbDriver)
  public
    constructor Create;
    function DefaultPort: Word; override;
    function Connect(const Config: TDbConfig): TDbConn; override;
  end;

  { MySQL 8 wants the password encrypted with RSA-OAEP; mORMot only exposes PKCS#1 v1.5 }
  TOaep = class(TRsa)
  public
    function Encrypt(const Msg: RawByteString): RawByteString;
  end;

{ ---------- login encryption ---------- }

function Sha1Of(const Text: RawByteString): RawByteString;
var
  Sha256: TSha1;
  Digest: TSha1Digest;
begin
  Sha256.Full(Pointer(Text), Length(Text), Digest);
  SetString(Result, PAnsiChar(@Digest), SizeOf(Digest));
end;

function Sha256Of(const Text: RawByteString): RawByteString;
var
  Sha256: TSha256;
  Digest: TSha256Digest;
begin
  Sha256.Full(Pointer(Text), Length(Text), Digest);
  SetString(Result, PAnsiChar(@Digest), SizeOf(Digest));
end;

function XorStr(const Left, Right: RawByteString): RawByteString;
var
  I: Integer;
begin
  SetLength(Result, Length(Left));
  for I := 1 to Length(Left) do
    Result[I] := AnsiChar(Ord(Left[I]) xor Ord(Right[(I - 1) mod Length(Right) + 1]));
end;

function Mgf1(const Seed: RawByteString; Len: Integer): RawByteString;
var
  Index: Integer;
begin
  Result := '';
  Index := 0;
  while Length(Result) < Len do
  begin
    Result := Result + Sha1Of(Seed + AnsiChar(Index shr 24) + AnsiChar(Index shr 16 and 255) +
      AnsiChar(Index shr 8 and 255) + AnsiChar(Index and 255));
    Inc(Index);
  end;
  SetLength(Result, Len);
end;

function TOaep.Encrypt(const Msg: RawByteString): RawByteString;
var
  Index: Integer;
  Db, Seed, Em: RawByteString;
  Num: PBigInt;
begin
  Index := fModulusLen;
  if Length(Msg) > Index - 42 then
    raise EDb.Create(0, '', 'Password too long for the server key');
  Db := Sha1Of('') + StringOfChar(AnsiChar(#0), Index - Length(Msg) - 42) + #1 + Msg;
  SetLength(Seed, 20);
  RandomBytes(PByte(Seed), 20);
  Db := XorStr(Db, Mgf1(Seed, Length(Db)));
  Seed := XorStr(Seed, Mgf1(Db, 20));
  Em := #0 + Seed + Db;
  Num := Load(Pointer(Em), Index);
  CurrentModulo := rmM;
  Num := ModPower(Num, fE, nil);
  Result := Num^.Save(True);
  while Length(Result) < Index do Result := #0 + Result;
end;

function Scramble(const Plugin, Password, Salt: RawByteString; Tls: Boolean): RawByteString;
var
  Header: RawByteString;
begin
  if Plugin = 'mysql_native_password' then
  begin
    if Password = '' then Exit('');
    Header := Sha1Of(Password);
    Result := XorStr(Header, Sha1Of(Salt + Sha1Of(Header)));
  end
  else if Plugin = 'caching_sha2_password' then
  begin
    if Password = '' then Exit('');
    Header := Sha256Of(Password);
    Result := XorStr(Header, Sha256Of(Sha256Of(Header) + Salt));
  end
  else if (Plugin = 'mysql_clear_password') and Tls then
    Result := Password + #0
  else
    { for a user that does not exist, the server picks a random login method, often sha256_password }
    raise EDb.Create(0, '', 'Unsupported MySQL login method: ' + Plugin + '. MySQL also answers this way when the user does not exist: ' +
      'check DB_USERNAME and DB_PASSWORD');
end;

{ ---------- reading fields ---------- }

function LenInt(var Cursor: PByte): Int64; inline;
begin
  case Cursor^ of
    0..250: begin Result := Cursor^; Inc(Cursor); end;
    252: begin Result := PWord(Cursor + 1)^; Inc(Cursor, 3); end;
    253: begin Result := PWord(Cursor + 1)^ or (Cardinal((Cursor + 3)^) shl 16); Inc(Cursor, 4); end;
    254: begin Result := PInt64(Cursor + 1)^; Inc(Cursor, 9); end;
  else
    Result := 0;
    Inc(Cursor);
  end;
end;

function ZStr(var Cursor: PByte; Stop: PByte): RawByteString;
var
  Scan: PByte;
begin
  Scan := Cursor;
  while (Cursor < Stop) and (Cursor^ <> 0) do Inc(Cursor);
  SetString(Result, PAnsiChar(Scan), Cursor - Scan);
  if Cursor < Stop then Inc(Cursor);
end;

{ ---------- TMyConn ---------- }

constructor TMyConn.Create(const Settings: TDbConfig);
begin
  FMaxStmts := Settings.MaxStatements;
  FCap := 32 * 1024;
  FBuf := GetMem(FCap);
  SetLength(FOut, 4096);
  try
    FSock := TCrtSocket.Open(Settings.Host, IntToStr(Settings.Port), nlTcp, Settings.TimeoutMs);
  except
    on E: Exception do
      raise EDbLost.Create(2002, 'HY000', Format('Cannot connect to the database at %s:%d (%s)', [Settings.Host, Settings.Port, E.Message]));
  end;
  FSock.TcpNoDelay := True;
  Handshake(Settings);
  { innodb_parallel_read_threads: without this, each COUNT(*) with no WHERE opens 4 InnoDB threads, and under concurrent
    access a paginated list gets about 25 times slower. The versioned comment spares old MySQL and MariaDB }
  Exec('SET NAMES utf8mb4, sql_mode=CONCAT(@@sql_mode,'',STRICT_TRANS_TABLES'')' +
    ' /*!80014 , SESSION innodb_parallel_read_threads=1 */');
end;

destructor TMyConn.Destroy;
var
  I: Integer;
  Statement: TMyStmt;
begin
  if (FSock <> nil) and not Broken then
    try
      Start;
      PutByte(1); { COM_QUIT }
      Send;
    except
    end;
  for I := 0 to High(FStmts) do
    while FStmts[I] <> nil do
    begin
      Statement := FStmts[I];
      FStmts[I] := Statement.Next;
      Statement.Free;
    end;
  FSock.Free;
  if FBuf <> nil then FreeMem(FBuf);
  inherited Destroy;
end;

procedure TMyConn.Lost(const Msg: string);
begin
  Broken := True;
  raise EDbLost.Create(2013, 'HY000', 'Database connection lost: ' + Msg);
end;

{ makes sure there are Count bytes from FPos on }
procedure TMyConn.Need(Count: PtrInt);
var
  Got: Integer;
begin
  if FEnd - FPos >= Count then Exit;
  if FCap - FPos < Count then
  begin
    Move((FBuf + FPos)^, FBuf^, FEnd - FPos);
    Dec(FEnd, FPos);
    FPos := 0;
    if FCap < Count then
    begin
      FCap := Count + Count div 2;
      ReallocMem(FBuf, FCap);
    end;
  end;
  while FEnd - FPos < Count do
  begin
    Got := FCap - FEnd;
    if not FSock.TrySockRecv(FBuf + FEnd, Got, True) or (Got <= 0) then
      Lost('no response');
    Inc(FEnd, Got);
  end;
end;

{ The pointer is valid until the next read }
function TMyConn.ReadPacket(out Len: PtrInt): PByte;
var
  Part: PtrInt;
begin
  if FPos = FEnd then
  begin
    FPos := 0;
    FEnd := 0;
  end;
  Need(4);
  Part := PCardinal(FBuf + FPos)^ and $FFFFFF;
  FSeq := (FBuf + FPos + 3)^ + 1;
  if Part < MaxPacket then
  begin
    Need(4 + Part);
    Result := FBuf + FPos + 4;
    Inc(FPos, 4 + Part);
    Len := Part;
    if (Len = 0) then Lost('empty packet');
    Exit;
  end;
  { row larger than 16 MB: joins the pieces }
  FBig := '';
  repeat
    Need(4);
    Part := PCardinal(FBuf + FPos)^ and $FFFFFF;
    FSeq := (FBuf + FPos + 3)^ + 1;
    Need(4 + Part);
    Len := Length(FBig);
    SetLength(FBig, Len + Part);
    if Part > 0 then Move((FBuf + FPos + 4)^, (PByte(Pointer(FBig)) + Len)^, Part);
    Inc(FPos, 4 + Part);
  until Part < MaxPacket;
  Result := Pointer(FBig);
  Len := Length(FBig);
end;

procedure TMyConn.Start;
begin
  FSeq := 0;
  FOutLen := 4;
end;

procedure TMyConn.Put(Address: Pointer; Len: PtrInt);
begin
  if FOutLen + Len > Length(FOut) then
    SetLength(FOut, (FOutLen + Len) * 2);
  if Len > 0 then Move(Address^, (PByte(Pointer(FOut)) + FOutLen)^, Len);
  Inc(FOutLen, Len);
end;

procedure TMyConn.PutByte(Code: Byte);
begin
  Put(@Code, 1);
end;

procedure TMyConn.PutInt(Value: QWord; Bytes: Integer);
begin
  Put(@Value, Bytes);
end;

procedure TMyConn.PutLenStr(const Text: string);
begin
  if Length(Text) < 251 then PutByte(Length(Text))
  else if Length(Text) < $10000 then begin PutByte(252); PutInt(Length(Text), 2); end
  else if Length(Text) < $1000000 then begin PutByte(253); PutInt(Length(Text), 3); end
  else begin PutByte(254); PutInt(Length(Text), 8); end;
  Put(Pointer(Text), Length(Text));
end;

procedure TMyConn.Send;
var
  Cursor: PByte;
  Left, Part: PtrInt;
begin
  Cursor := Pointer(FOut);
  Left := FOutLen - 4;
  repeat
    { the header of each piece takes the 4 bytes before it, already sent or reserved }
    Part := Left;
    if Part > MaxPacket then Part := MaxPacket;
    PCardinal(Cursor)^ := Part or (Cardinal(FSeq) shl 24);
    Inc(FSeq);
    if not FSock.TrySndLow(Cursor, Part + 4) then Lost('send failed');
    Inc(Cursor, Part);
    Dec(Left, Part);
  until (Left <= 0) and (Part < MaxPacket);
end;

procedure TMyConn.Fail(Cursor: PByte; Len: PtrInt);
var
  Code: Word;
  State, Msg: string;
begin
  Code := PWord(Cursor + 1)^;
  Inc(Cursor, 3);
  Dec(Len, 3);
  State := '';
  if (Len >= 6) and (Cursor^ = Ord('#')) then
  begin
    SetString(State, PChar(Cursor + 1), 5);
    Inc(Cursor, 6);
    Dec(Len, 6);
  end;
  SetString(Msg, PChar(Cursor), Len);
  Msg := Format('MySQL %d: %s', [Code, Msg]);
  case Code of
    1062, 1586: raise EDbDuplicate.Create(Code, State, Msg);
    1216, 1217, 1451, 1452: raise EDbForeignKey.Create(Code, State, Msg);
    1205, 1213, 3572: raise EDbDeadlock.Create(Code, State, Msg);
    1053, 1927, 3169, 4031:
      begin
        Broken := True;
        raise EDbLost.Create(Code, State, Msg);
      end;
  else
    raise EDb.Create(Code, State, Msg);
  end;
end;

procedure TMyConn.Handshake(const Settings: TDbConfig);
var
  Cursor, Stop: PByte;
  Len: PtrInt;
  Caps, Mine: Cardinal;
  Salt, Plugin, Auth, Pem: RawByteString;
  Rsa: TOaep;
  Tls: Boolean;

  procedure PutHead;
  begin
    PutInt(Mine, 4);
    PutInt(1 shl 30, 4);
    PutByte(Utf8mb4);
    Put(Pointer(RawByteString(StringOfChar(#0, 23))), 23);
  end;

begin
  Broken := True; { until login finishes }
  Cursor := ReadPacket(Len);
  Stop := Cursor + Len;
  if Cursor^ = $FF then Fail(Cursor, Len);
  if Cursor^ <> 10 then raise EDb.Create(0, '', 'Unsupported MySQL protocol');
  Inc(Cursor);
  ZStr(Cursor, Stop);
  Inc(Cursor, 4);
  SetString(Salt, PAnsiChar(Cursor), 8);
  Inc(Cursor, 9);
  Caps := PWord(Cursor)^;
  Inc(Cursor, 5);
  Caps := Caps or (Cardinal(PWord(Cursor)^) shl 16);
  Inc(Cursor, 13);
  Salt := Salt + ZStr(Cursor, Stop);
  SetLength(Salt, 20);
  Plugin := ZStr(Cursor, Stop);
  if Plugin = '' then Plugin := 'mysql_native_password';

  Mine := CLIENT_BASE or CLIENT_AUTH_LENENC or (Caps and CLIENT_DEPRECATE_EOF);
  FEofStyle := Caps and CLIENT_DEPRECATE_EOF = 0;
  if Settings.Database <> '' then Mine := Mine or CLIENT_CONNECT_WITH_DB;
  Tls := Settings.Tls <> '';
  if Tls then
  begin
    if (Settings.Tls <> 'require') and (Settings.Tls <> 'insecure') then
      raise EDb.Create(0, '', 'Invalid TLS option: ' + Settings.Tls);
    if Caps and CLIENT_SSL = 0 then
      raise EDb.Create(0, '', 'The MySQL server does not offer TLS');
    Mine := Mine or CLIENT_SSL;
    FOutLen := 4;
    PutHead;
    Send;
    FSock.TLS.IgnoreCertificateErrors := Settings.Tls = 'insecure';
    try
      FSock.DoTlsAfter(cstaConnect);
    except
      on E: Exception do
        raise EDbLost.Create(2026, 'HY000', 'TLS with MySQL failed: ' + E.Message);
    end;
  end;

  { unknown plugin: answers with the new one and lets the server ask for the switch }
  if (Plugin <> 'mysql_native_password') and (Plugin <> 'caching_sha2_password') then
    Plugin := 'caching_sha2_password';
  FOutLen := 4;
  PutHead;
  Put(PChar(Settings.User), Length(Settings.User) + 1);
  PutLenStr(Scramble(Plugin, Settings.Password, Salt, Tls));
  if Settings.Database <> '' then Put(PChar(Settings.Database), Length(Settings.Database) + 1);
  Put(PAnsiChar(Plugin), Length(Plugin) + 1);
  Send;

  repeat
    Cursor := ReadPacket(Len);
    Stop := Cursor + Len;
    case Cursor^ of
      $00: Break;
      $FF: Fail(Cursor, Len);
      $FE:
        begin
          Inc(Cursor);
          Plugin := ZStr(Cursor, Stop);
          SetString(Salt, PAnsiChar(Cursor), Stop - Cursor);
          if Length(Salt) > 20 then SetLength(Salt, 20);
          FOutLen := 4;
          Auth := Scramble(Plugin, Settings.Password, Salt, Tls);
          Put(Pointer(Auth), Length(Auth));
          Send;
        end;
      $01:
        if (Cursor + 1)^ = 4 then
        begin
          { the server does not have the password cached: it needs the full password, protected }
          if not Tls then
          begin
            FOutLen := 4;
            PutByte(2);
            Send;
            Cursor := ReadPacket(Len);
            if Cursor^ = $FF then Fail(Cursor, Len);
            SetString(Pem, PAnsiChar(Cursor + 1), Len - 1);
            Rsa := TOaep.Create;
            try
              if not Rsa.LoadFromPublicKeyPem(Pem) then
                raise EDb.Create(0, '', 'Invalid MySQL public key');
              Auth := Rsa.Encrypt(XorStr(RawByteString(Settings.Password) + #0, Salt));
            finally
              Rsa.Free;
            end;
          end
          else
            Auth := RawByteString(Settings.Password) + #0;
          FOutLen := 4;
          Put(Pointer(Auth), Length(Auth));
          Send;
        end;
    else
      raise EDb.Create(0, '', 'Unexpected response during MySQL login');
    end;
  until False;
  Broken := False;
end;

{ returns the server status }
function TMyConn.ReadOk(Cursor: PByte; Len: PtrInt; var Res: TDbResult): Word;
begin
  Inc(Cursor);
  Res.Affected := LenInt(Cursor);
  Res.LastId := LenInt(Cursor);
  Result := PWord(Cursor)^;
end;

procedure TMyConn.SkipEof;
var
  Len: PtrInt;
begin
  if FEofStyle then ReadPacket(Len);
end;

function KindOf(Ticks: Byte; Flags, Charset: Word): TDbKind;
begin
  case Ticks of
    1, 2, 3, 8, 9, 13: if Flags and $20 <> 0 then Result := dkUInt else Result := dkInt;
    16: Result := dkUInt;
    4, 5: Result := dkFloat;
    0, 246: Result := dkDecimal;
    10: Result := dkDate;
    7, 12: Result := dkDateTime;
    11: Result := dkTime;
    245: Result := dkJson;
  else
    if Charset = 63 then Result := dkBlob else Result := dkText;
  end;
end;

procedure TMyConn.ReadColumn(Statement: TMyStmt; Index: Integer; Compare: Boolean);
var
  Cursor, Tail: PByte;
  Len: PtrInt;
  I, Count: Integer;
  DbKind: TDbKind;
begin
  Cursor := ReadPacket(Len);
  if Cursor^ = $FF then Fail(Cursor, Len);
  Tail := Cursor + Len - 12;
  for I := 1 to 4 do
  begin { catalog, schema, table, original table }
    Count := LenInt(Cursor);
    Inc(Cursor, Count);
  end;
  Count := LenInt(Cursor);
  DbKind := KindOf((Tail + 6)^, PWord(Tail + 7)^, PWord(Tail)^);
  if not Compare or (Length(Statement.Cols[Index].Name) <> Count) or
     (CompareByte(Pointer(Statement.Cols[Index].Name)^, Cursor^, Count) <> 0) or (Statement.Cols[Index].Kind <> DbKind) then
  begin
    if Compare then Statement.ColumnsChanged;
    SetString(Statement.Cols[Index].Name, PChar(Cursor), Count);
    Statement.Cols[Index].Kind := DbKind;
  end;
  Statement.Types[Index].Kind := (Tail + 6)^;
  Statement.Types[Index].Flags := PWord(Tail + 7)^;
end;

function TMyConn.Prepare(const Sql: string): TMyStmt;
var
  Cursor: PByte;
  Len: PtrInt;
  Hash: Cardinal;
  I, Cols: Integer;
begin
  Hash := crc32c(0, Pointer(Sql), Length(Sql));
  Inc(FTick);
  Result := FStmts[Hash and High(FStmts)];
  while Result <> nil do
  begin
    if (Result.Hash = Hash) and (Result.Sql = Sql) then
    begin
      Result.Used := FTick;
      Exit;
    end;
    Result := Result.Next;
  end;
  if FStmtCount >= FMaxStmts then Evict;
  Start;
  PutByte($16);
  Put(Pointer(Sql), Length(Sql));
  Send;
  Cursor := ReadPacket(Len);
  if Cursor^ = $FF then Fail(Cursor, Len);
  Result := TMyStmt.Create;
  try
    Result.Id := PCardinal(Cursor + 1)^;
    Cols := PWord(Cursor + 5)^;
    Result.Params := PWord(Cursor + 7)^;
    Result.Sql := Sql;
    Result.Hash := Hash;
    Result.Used := FTick;
    if Result.Params > 0 then
    begin
      for I := 1 to Result.Params do ReadPacket(Len);
      SkipEof;
    end;
    SetLength(Result.Cols, Cols);
    SetLength(Result.Types, Cols);
    if Cols > 0 then
    begin
      for I := 0 to Cols - 1 do ReadColumn(Result, I, False);
      SkipEof;
    end;
  except
    Broken := True;
    Result.Free;
    raise;
  end;
  Result.Next := FStmts[Hash and High(FStmts)];
  FStmts[Hash and High(FStmts)] := Result;
  Inc(FStmtCount);
end;

{ removes it from the cache and closes it on the server }
procedure TMyConn.Close(Statement: TMyStmt);
var
  Stmts: ^TMyStmt;
begin
  Stmts := @FStmts[Statement.Hash and High(FStmts)];
  while Stmts^ <> Statement do Stmts := @Stmts^.Next;
  Stmts^ := Statement.Next;
  Dec(FStmtCount);
  Start;
  PutByte($19);
  PutInt(Statement.Id, 4);
  Statement.Free;
  Send;
end;

{ closes the least recently used }
procedure TMyConn.Evict;
var
  I: Integer;
  Statement, Old: TMyStmt;
begin
  Old := nil;
  for I := 0 to High(FStmts) do
  begin
    Statement := FStmts[I];
    while Statement <> nil do
    begin
      if (Old = nil) or (Statement.Used < Old.Used) then Old := Statement;
      Statement := Statement.Next;
    end;
  end;
  if Old <> nil then Close(Old);
end;

function MakeDate(Year, Month, Day: Integer): Double;
begin
  { 0000-00-00 and the like become zero, which is "no date" in Pascal }
  if (Year < 1) or (Year > 9999) or (Month < 1) or (Month > 12) or (Day < 1) or (Day > MonthDays[IsLeapYear(Year), Month]) then Exit(0);
  { days since 12/30/1899, with the year starting in March }
  if Month > 2 then Dec(Month, 3)
  else
  begin
    Inc(Month, 9);
    Dec(Year);
  end;
  Result := 365 * Year + Year div 4 - Year div 100 + Year div 400 + (153 * Month + 2) div 5 + Day - 693900;
end;

procedure TMyConn.DecodeRow(Statement: TMyStmt; Cursor: PByte);
var
  I, Size: Integer;
  Bits, Scan: PByte;
  Cell: PDbCell;
  Number: Double;
begin
  Inc(Cursor);
  Bits := Cursor;
  Size := Length(Statement.Cols);
  Inc(Cursor, (Size + 9) shr 3);
  Cell := Pointer(FCells);
  for I := 0 to Size - 1 do
  begin
    if (Bits + (I + 2) shr 3)^ and (1 shl ((I + 2) and 7)) <> 0 then
    begin
      Cell^.Kind := dkNull;
      Cell^.Int := 0;
      Cell^.Len := 0;
      Inc(Cell);
      Continue;
    end;
    Cell^.Kind := Statement.Cols[I].Kind;
    case Statement.Types[I].Kind of
      1: begin
           if Cell^.Kind = dkUInt then Cell^.Int := Cursor^ else Cell^.Int := PShortInt(Cursor)^;
           Inc(Cursor);
         end;
      2, 13:
         begin
           if Cell^.Kind = dkUInt then Cell^.Int := PWord(Cursor)^ else Cell^.Int := PSmallInt(Cursor)^;
           Inc(Cursor, 2);
         end;
      3, 9:
         begin
           if Cell^.Kind = dkUInt then Cell^.Int := PCardinal(Cursor)^ else Cell^.Int := PLongint(Cursor)^;
           Inc(Cursor, 4);
         end;
      8: begin Cell^.Int := PInt64(Cursor)^; Inc(Cursor, 8); end;
      4: begin Cell^.Float := PSingle(Cursor)^; Inc(Cursor, 4); end;
      5: begin Cell^.Float := PDouble(Cursor)^; Inc(Cursor, 8); end;
      7, 10, 12:
         begin
           Cell^.Float := 0;
           Scan := Cursor + 1;
           if Cursor^ >= 4 then Cell^.Float := MakeDate(PWord(Scan)^, (Scan + 2)^, (Scan + 3)^);
           if Cursor^ >= 7 then
           begin
             Number := ((Scan + 4)^ * 3600 + (Scan + 5)^ * 60 + (Scan + 6)^) / 86400;
             if Cursor^ >= 11 then Number := Number + PCardinal(Scan + 7)^ / 86400000000.0;
             if Cell^.Float < 0 then Cell^.Float := Cell^.Float - Number else Cell^.Float := Cell^.Float + Number;
           end;
           Inc(Cursor, Cursor^ + 1);
         end;
      11:
         begin
           Cell^.Float := 0;
           Scan := Cursor + 1;
           if Cursor^ >= 8 then
           begin
             Cell^.Float := PCardinal(Scan + 1)^ + ((Scan + 5)^ * 3600 + (Scan + 6)^ * 60 + (Scan + 7)^) / 86400;
             if Scan^ <> 0 then Cell^.Float := -Cell^.Float;
           end;
           Inc(Cursor, Cursor^ + 1);
         end;
      16:
         begin { BIT: most significant byte first }
           Size := LenInt(Cursor);
           Cell^.Int := 0;
           while Size > 0 do
           begin
             Cell^.Int := (Cell^.Int shl 8) or Cursor^;
             Inc(Cursor);
             Dec(Size);
           end;
           Size := Length(Statement.Cols);
         end;
    else
      Cell^.Len := LenInt(Cursor);
      Cell^.Data := PChar(Cursor);
      Inc(Cursor, Cell^.Len);
    end;
    Inc(Cell);
  end;
end;

procedure TMyConn.ReadResults(Statement: TMyStmt; Sink: TDbSink; out Res: TDbResult);
var
  Cursor: PByte;
  Len: PtrInt;
  I, Cols: Integer;
  Status: Word;
  Dummy: TDbResult;
  First: Boolean;
begin
  Res.Affected := 0;
  Res.LastId := 0;
  First := True;
  repeat
    Cursor := ReadPacket(Len);
    if Cursor^ = $FF then Fail(Cursor, Len);
    if Cursor^ = 0 then
    begin
      if First then Status := ReadOk(Cursor, Len, Res) else Status := ReadOk(Cursor, Len, Dummy);
    end
    else
    begin
      Broken := True; { if anything fails in the middle of the rows, the connection is no longer usable }
      Cols := LenInt(Cursor);
      if Cols <> Length(Statement.Cols) then
      begin
        Statement.ColumnsChanged;
        SetLength(Statement.Cols, Cols);
        SetLength(Statement.Types, Cols);
        for I := 0 to Cols - 1 do ReadColumn(Statement, I, False);
      end
      else
        for I := 0 to Cols - 1 do ReadColumn(Statement, I, True);
      SkipEof;
      if Length(FCells) < Cols then SetLength(FCells, Cols);
      if First and (Sink <> nil) then Sink.Start(Statement);
      repeat
        Cursor := ReadPacket(Len);
        if Cursor^ = $FF then
        begin
          Broken := False;
          Fail(Cursor, Len);
        end;
        if (Cursor^ = $FE) and (Len < MaxPacket) then Break;
        if First and (Sink <> nil) then
        begin
          DecodeRow(Statement, Cursor);
          Sink.Row(Pointer(FCells));
        end;
      until False;
      if FEofStyle then Status := PWord(Cursor + 3)^
      else Status := ReadOk(Cursor, Len, Dummy);
      Broken := False;
    end;
    First := False;
  until Status and SERVER_MORE_RESULTS = 0;
end;

procedure TMyConn.DoRun(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult);
const
  WireType: array[TDbKind] of Word =
    (6, 8, $8008, 1, 5, 246, 253, 253, 252, 12, 12, 253, 253);
var
  St: TMyStmt;
  I, First: Integer;
  Item: ^TDbValue;
  Null: Byte;

  procedure PutDate(Value: TDateTime);
  var
    Year, Month, Day: Word;
    Days, Size: Integer;
    Micros: Int64;
  begin
    SplitDateTime(Value, Days, Micros, True);
    DecodeDate(Days, Year, Month, Day);
    Size := Micros div 1000000;
    Micros := Micros mod 1000000;
    if Micros = 0 then PutByte(7) else PutByte(11);
    PutInt(Year, 2);
    PutByte(Month);
    PutByte(Day);
    PutByte(Size div 3600);
    PutByte(Size div 60 mod 60);
    PutByte(Size mod 60);
    if Micros <> 0 then PutInt(Micros, 4);
  end;

begin
  St := Prepare(Sql);
  if St.Params <> Length(Params) then
    raise EDb.Create(0, '', Format('The SQL expects %d parameters but got %d', [St.Params, Length(Params)]));
  Start;
  PutByte($17);
  PutInt(St.Id, 4);
  PutByte(0);
  PutInt(1, 4);
  if St.Params > 0 then
  begin
    First := 0;
    while First < St.Params do
    begin
      Null := 0;
      for I := 0 to 7 do
        if (First + I < St.Params) and (Params[First + I].Kind = dkNull) then
          Null := Null or (1 shl I);
      PutByte(Null);
      Inc(First, 8);
    end;
    PutByte(1);
    for I := 0 to St.Params - 1 do PutInt(WireType[Params[I].Kind], 2);
    for I := 0 to St.Params - 1 do
    begin
      Item := @Params[I];
      case Item^.Kind of
        dkNull: ;
        dkInt, dkUInt: PutInt(Item^.Int, 8);
        dkBool: PutByte(Item^.Int);
        dkFloat: Put(@Item^.Float, 8);
        dkDate, dkDateTime: PutDate(Item^.Float);
        dkTime: PutLenStr(Item^.AsText);
        dkRaw: raise EDb.Create(0, '', 'Db.Raw cannot be a parameter of handwritten SQL');
      else
        PutLenStr(Item^.Text);
      end;
    end;
  end;
  Send;
  ReadResults(St, Sink, Res);
end;

procedure TMyConn.Run(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult);
begin
  try
    DoRun(Sql, Params, Sink, Res);
  except
    on E: EDb do
      case E.Code of
        1243, 1615: { the server discarded the prepared statement before running it }
          begin
            Close(Prepare(Sql));
            DoRun(Sql, Params, Sink, Res);
          end;
        1295: { statement MySQL cannot prepare }
          if (Sink = nil) and (Length(Params) = 0) then
          begin
            Exec(Sql);
            Res.Affected := 0;
            Res.LastId := 0;
          end
          else
            raise;
      else
        raise;
      end;
  end;
end;

procedure TMyConn.Exec(const Sql: string);
var
  Statement: TMyStmt;
  Res: TDbResult;
begin
  Statement := TMyStmt.Create;
  try
    Start;
    PutByte(3);
    Put(Pointer(Sql), Length(Sql));
    Send;
    ReadResults(Statement, nil, Res);
  finally
    Statement.Free;
  end;
end;

function TMyConn.StillOpen: Boolean;
begin
  { an idle connection has nothing to read: if there is data or an error, the server closed it }
  Result := not Broken and (FPos = FEnd) and (FSock.SockReceivePending(0) = cspNoData);
end;

procedure TMyConn.SetReadTimeout(Ms: Integer);
begin
  FSock.ReceiveTimeout := Ms;
end;

{ ---------- dialect and driver ---------- }

function TMyDialect.Quote(const Name: string): string;
begin
  Result := '`' + Name + '`';
end;

{ ==== database schema: start ==== }

type
  { merges changes into a single ALTER TABLE as long as they do not depend on each other }
  TMyAlter = class
  private
    FDialect: TDbDialect;
    FTable, FParts: string;
    { names created, referenced, modified or dropped in the ALTER being built: 'c:name', 'i:index', 'f:key' }
    FMade, FChanged, FGone: TStringArray;
    FSql: TStringArray;
  public
    procedure Flush;
    { a statement of its own, with ALGORITHM and LOCK }
    procedure Alone(const Part: string; TableCommand: TTableCommand);
    procedure Part(const Text: string; TableCommand: TTableCommand);
    procedure Column(AColumn: TColumnDef; const Definition: string);
    procedure Index(const Name: string; const Cols: TStringArray; const Text: string; TableCommand: TTableCommand);
    procedure Foreign(AForeign: TForeignDef; const Text: string);
    procedure Change(AChange: TChangeDef);
  end;

procedure Push(var Items: TStringArray; const Text: string);
begin
  SetLength(Items, Length(Items) + 1);
  Items[High(Items)] := Text;
end;

function Has(const Items: TStringArray; const Text: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Items) do
    if SameText(Items[I], Text) then Exit(True);
  Result := False;
end;

function HasOptions(TableCommand: TTableCommand): Boolean;
begin
  Result := (TableCommand.LockMode <> '') or (TableCommand.AlterAlgorithm <> '');
end;

{ charset, collation, engine and modes go unquoted: only letters, numbers and _ }
function Word_(const Text: string): string;
var
  Character: Char;
begin
  for Character in Text do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
      raise EDb.Create(0, '', 'Invalid option: ' + Text);
  Result := Text;
end;

function MyColumns(Dialect: TDbDialect; const Cols: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Cols) do
  begin
    if I > 0 then Result := Result + ', ';
    Result := Result + Dialect.Ident(Cols[I]);
  end;
  if Result = '' then raise EDb.Create(0, '', 'Index without columns');
end;

function MyList(Dialect: TDbDialect; const Values: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Values) do
  begin
    if I > 0 then Result := Result + ', ';
    Result := Result + Dialect.QuoteText(Values[I]);
  end;
end;

function MyType(Dialect: TDbDialect; Column: TColumnDef): string;

  function Precision(const Text: string): string;
  begin
    Result := Text;
    if Column.Size > 0 then Result := Result + '(' + IntToStr(Column.Size) + ')';
  end;

begin
  Result := '';
  case Column.Kind of
    ctBigInteger: Result := 'bigint';
    ctInteger: Result := 'int';
    ctMediumInteger: Result := 'mediumint';
    ctSmallInteger: Result := 'smallint';
    ctTinyInteger: Result := 'tinyint';
    ctStr: Result := 'varchar(' + IntToStr(Column.Size) + ')';
    ctChar: Result := 'char(' + IntToStr(Column.Size) + ')';
    ctText: Result := 'text';
    ctTinyText: Result := 'tinytext';
    ctMediumText: Result := 'mediumtext';
    ctLongText: Result := 'longtext';
    ctDecimal: Result := 'decimal(' + IntToStr(Column.Size) + ', ' + IntToStr(Column.Decimals) + ')';
    ctDouble: Result := 'double';
    ctFloat: Result := Precision('float');
    ctBoolean: Result := 'tinyint(1)';
    ctDate: Result := 'date';
    ctDateTime: Result := Precision('datetime');
    ctTimestamp: Result := Precision('timestamp');
    ctTime: Result := Precision('time');
    ctYear: Result := 'year';
    ctJson: Result := 'json';
    ctBinary:
      if Column.Size = 0 then Result := 'blob'
      else if Column.IsFixed then Result := 'binary(' + IntToStr(Column.Size) + ')'
      else Result := 'varbinary(' + IntToStr(Column.Size) + ')';
    ctLongBinary: Result := 'longblob';
    ctEnum: Result := 'enum(' + MyList(Dialect, Column.Values) + ')';
    ctSet: Result := 'set(' + MyList(Dialect, Column.Values) + ')';
    ctUuid: Result := 'char(36)';
    ctUlid: Result := 'char(26)';
    ctIpAddress: Result := 'varchar(45)';
    ctMacAddress: Result := 'varchar(17)';
    ctGeometry:
      begin
        Result := LowerCase(Word_(Column.RawType));
        if Result = '' then Result := 'geometry';
        if Column.Size > 0 then Result := Result + ' srid ' + IntToStr(Column.Size);
      end;
    ctRaw: Result := Column.RawType;
  end;
end;

{ bytes that are not valid text }
function HexText(const Text: string): string;
var
  I: Integer;
begin
  Result := 'X''';
  for I := 1 to Length(Text) do Result := Result + IntToHex(Ord(Text[I]), 2);
  Result := Result + '''';
end;

function MyDefault(Dialect: TDbDialect; Column: TColumnDef): string;
begin
  if Column.CurrentDefault then
    case Column.Kind of
      ctDate: Exit('(CURDATE())');
      ctYear: Exit('(YEAR(CURDATE()))');
      ctDateTime, ctTimestamp:
        begin
          Result := 'CURRENT_TIMESTAMP';
          if Column.Size > 0 then Result := Result + '(' + IntToStr(Column.Size) + ')';
          Exit;
        end;
    else
      raise EDb.Create(0, '', Column.Name + ': UseCurrent only works for date, date and time or year');
    end;
  if Column.DefaultExpr <> '' then Exit(Column.DefaultExpr);
  case Column.DefaultValue.Kind of
    dkNull: Exit('NULL');
    dkInt, dkUInt, dkBool, dkDecimal, dkFloat: Result := Column.DefaultValue.AsText;
    dkBlob: Result := HexText(Column.DefaultValue.Text);
  else
    Result := Dialect.QuoteText(Column.DefaultValue.AsText);
  end;
  { for these types MySQL only accepts the default as an expression }
  if (Column.Kind in [ctText, ctTinyText, ctMediumText, ctLongText, ctJson, ctLongBinary, ctGeometry]) or
    ((Column.Kind = ctBinary) and (Column.Size = 0)) then
    Result := '(' + Result + ')';
end;

function MyColumn(Dialect: TDbDialect; Column: TColumnDef; IsNew: Boolean): string;
var
  Computed: Boolean;
begin
  Result := Dialect.Ident(Column.Name) + ' ' + MyType(Dialect, Column);
  if Column.IsUnsigned then Result := Result + ' unsigned';
  if Column.CharsetName <> '' then Result := Result + ' CHARACTER SET ' + Word_(Column.CharsetName);
  if Column.CollationName <> '' then Result := Result + ' COLLATE ' + Word_(Column.CollationName);
  Computed := (Column.VirtualExpr <> '') or (Column.StoredExpr <> '');
  if Column.VirtualExpr <> '' then Result := Result + ' AS (' + Column.VirtualExpr + ')'
  else if Column.StoredExpr <> '' then Result := Result + ' AS (' + Column.StoredExpr + ') STORED';
  if Column.NullState = tsYes then Result := Result + ' NULL'
  else if not Computed or (Column.NullState = tsNo) then Result := Result + ' NOT NULL';
  if Column.IsInvisible then Result := Result + ' INVISIBLE';
  if Column.HasDefault or Column.CurrentDefault then Result := Result + ' DEFAULT ' + MyDefault(Dialect, Column);
  if Column.CurrentOnUpdate then
  begin
    if not (Column.Kind in [ctDateTime, ctTimestamp]) then
      raise EDb.Create(0, '', Column.Name + ': UseCurrentOnUpdate only works for DateTime and Timestamp');
    Result := Result + ' ON UPDATE CURRENT_TIMESTAMP';
    if Column.Size > 0 then Result := Result + '(' + IntToStr(Column.Size) + ')';
  end;
  if Column.IsAutoIncrement then Result := Result + ' AUTO_INCREMENT';
  if Column.HasComment then Result := Result + ' COMMENT ' + Dialect.QuoteText(Column.CommentText);
  if IsNew then Exit;
  if Column.IsFirst then Result := Result + ' FIRST'
  else if Column.AfterCol <> '' then Result := Result + ' AFTER ' + Dialect.Ident(Column.AfterCol);
end;

function MyIndex(Dialect: TDbDialect; Kind: TIndexKind; const Name, Method: string; const Cols: TStringArray): string;
const
  Words: array[TIndexKind] of string = ('PRIMARY KEY', 'UNIQUE INDEX', 'INDEX', 'FULLTEXT INDEX', 'SPATIAL INDEX');
begin
  Result := Words[Kind];
  if Kind <> ikPrimary then Result := Result + ' ' + Dialect.Ident(Name);
  if Method <> '' then Result := Result + ' USING ' + UpperCase(Word_(Method));
  Result := Result + ' (' + MyColumns(Dialect, Cols) + ')';
end;

function MyForeign(Dialect: TDbDialect; Table: TTableDef; Foreign: TForeignDef): string;
var
  I, K: Integer;
  Column: TColumnDef;
begin
  if (Foreign.RefTable = '') or (Length(Foreign.RefColumns) = 0) then
    raise EDb.Create(0, '', Table.TableName + ': foreign key ' + Foreign.Name + ' without References(...).On(...)');
  if (Foreign.DeleteRule = 'SET NULL') or (Foreign.UpdateRule = 'SET NULL') then
    for I := 0 to Table.Count - 1 do
      if Table.Commands[I] is TColumnDef then
      begin
        Column := TColumnDef(Table.Commands[I]);
        for K := 0 to High(Foreign.Columns) do
          if SameText(Column.Name, Foreign.Columns[K]) and (Column.NullState <> tsYes) then
            raise EDb.Create(0, '', Table.TableName + '.' + Column.Name + ': SET NULL requires Nullable on the column');
      end;
  Result := 'CONSTRAINT ' + Dialect.Ident(Foreign.Name) + ' FOREIGN KEY (' + MyColumns(Dialect, Foreign.Columns) + ') REFERENCES ' +
    Dialect.Ident(Foreign.RefTable) + ' (' + MyColumns(Dialect, Foreign.RefColumns) + ')';
  if Foreign.DeleteRule <> '' then Result := Result + ' ON DELETE ' + Foreign.DeleteRule;
  if Foreign.UpdateRule <> '' then Result := Result + ' ON UPDATE ' + Foreign.UpdateRule;
end;

{ TMyAlter }

procedure TMyAlter.Flush;
begin
  if FParts <> '' then Push(FSql, 'ALTER TABLE ' + FTable + ' ' + FParts);
  FParts := '';
  FMade := nil;
  FChanged := nil;
  FGone := nil;
end;

procedure TMyAlter.Part(const Text: string; TableCommand: TTableCommand);
begin
  if (TableCommand <> nil) and HasOptions(TableCommand) then
  begin
    Alone(Text, TableCommand);
    Exit;
  end;
  if FParts <> '' then FParts := FParts + ', ';
  FParts := FParts + Text;
end;

procedure TMyAlter.Alone(const Part: string; TableCommand: TTableCommand);
var
  Text: string;
begin
  Flush;
  Text := 'ALTER TABLE ' + FTable + ' ' + Part;
  if TableCommand.AlterAlgorithm <> '' then Text := Text + ', ALGORITHM=' + UpperCase(Word_(TableCommand.AlterAlgorithm));
  if TableCommand.LockMode <> '' then Text := Text + ', LOCK=' + UpperCase(Word_(TableCommand.LockMode));
  Push(FSql, Text);
end;

procedure TMyAlter.Column(AColumn: TColumnDef; const Definition: string);
var
  Key: string;
begin
  Key := 'c:' + AColumn.Name;
  { after a drop, the column may depend on what was dropped (expression, position, foreign key) }
  if Has(FMade, Key) or Has(FGone, Key) or
    ((FGone <> nil) and (AColumn.IsChange or (AColumn.AfterCol <> '') or (AColumn.StoredExpr <> '') or (AColumn.VirtualExpr <> ''))) then Flush;
  if AColumn.IsChange then Part('MODIFY COLUMN ' + Definition, AColumn)
  else Part('ADD COLUMN ' + Definition, AColumn);
  if HasOptions(AColumn) then Exit;
  Push(FMade, Key);
  if AColumn.IsChange then Push(FChanged, Key);
  if AColumn.AfterCol <> '' then Push(FMade, 'c:' + AColumn.AfterCol);
end;

procedure TMyAlter.Index(const Name: string; const Cols: TStringArray; const Text: string; TableCommand: TTableCommand);
var
  I: Integer;
  Clash: Boolean;
begin
  Clash := Has(FMade, 'i:' + Name) or Has(FGone, 'i:' + Name);
  for I := 0 to High(Cols) do Clash := Clash or Has(FGone, 'c:' + Cols[I]);
  if Clash then Flush;
  Part('ADD ' + Text, TableCommand);
  if (TableCommand <> nil) and HasOptions(TableCommand) then Exit;
  Push(FMade, 'i:' + Name);
  for I := 0 to High(Cols) do Push(FMade, 'c:' + Cols[I]);
end;

procedure TMyAlter.Foreign(AForeign: TForeignDef; const Text: string);
var
  I: Integer;
  Clash: Boolean;
begin
  Clash := Has(FMade, 'f:' + AForeign.Name) or Has(FGone, 'f:' + AForeign.Name);
  for I := 0 to High(AForeign.Columns) do
    Clash := Clash or Has(FGone, 'c:' + AForeign.Columns[I]) or Has(FChanged, 'c:' + AForeign.Columns[I]);
  if Clash then Flush;
  Part('ADD ' + Text, AForeign);
  if HasOptions(AForeign) then Exit;
  Push(FMade, 'f:' + AForeign.Name);
  for I := 0 to High(AForeign.Columns) do Push(FMade, 'c:' + AForeign.Columns[I]);
end;

procedure TMyAlter.Change(AChange: TChangeDef);
var
  Key, Text: string;
begin
  case AChange.Kind of
    ckRenameColumn:
      begin
        Alone('RENAME COLUMN ' + FDialect.Ident(AChange.Name) + ' TO ' + FDialect.Ident(AChange.NewName), AChange);
        Exit;
      end;
    ckRenameIndex:
      begin
        Alone('RENAME INDEX ' + FDialect.Ident(AChange.Name) + ' TO ' + FDialect.Ident(AChange.NewName), AChange);
        Exit;
      end;
    ckDropColumn:
      begin
        Key := 'c:' + AChange.Name;
        Text := 'DROP COLUMN ' + FDialect.Ident(AChange.Name);
      end;
    ckDropPrimary:
      begin
        Key := 'i:primary';
        Text := 'DROP PRIMARY KEY';
      end;
    ckDropIndex:
      begin
        Key := 'i:' + AChange.Name;
        Text := 'DROP INDEX ' + FDialect.Ident(AChange.Name);
      end;
    ckDropForeign:
      begin
        Key := 'f:' + AChange.Name;
        Text := 'DROP FOREIGN KEY ' + FDialect.Ident(AChange.Name);
      end;
  end;
  if Has(FMade, Key) or Has(FGone, Key) then Flush;
  Part(Text, AChange);
  if not HasOptions(AChange) then Push(FGone, Key);
end;

{ TMyDialect }

{ A new table goes out as a single CREATE TABLE, with indexes and keys: it either exists in full or not at all }
function TMyDialect.CompileTable(Table: TTableDef): TStringArray;
var
  Alter: TMyAlter;
  I: Integer;
  IndexKind: TIndexKind;
  Column: TColumnDef;
  Index: TIndexDef;
  Cmd: TTableCommand;
  One: TStringArray;
  Body, Keys, Primary, Foreign, IndexTitle: string;
  Start: Int64;
  Explicit: Boolean;

  procedure Join(var Target: string; const Item: string);
  begin
    if Target <> '' then Target := Target + ', ';
    Target := Target + Item;
  end;

  function Options: string;
  begin
    Result := '';
    if Table.EngineName <> '' then Result := Result + ' ENGINE=' + Word_(Table.EngineName)
    else if Table.IsNew then Result := ' ENGINE=InnoDB';
    if Table.CharsetName <> '' then Result := Result + ' DEFAULT CHARACTER SET ' + Word_(Table.CharsetName)
    else if Table.IsNew and (Table.CollationName = '') then Result := Result + ' DEFAULT CHARACTER SET utf8mb4';
    if Table.CollationName <> '' then Result := Result + ' COLLATE ' + Word_(Table.CollationName);
    if Table.HasComment then Result := Result + ' COMMENT=' + QuoteText(Table.CommentText);
    if Start > 0 then Result := Result + ' AUTO_INCREMENT=' + IntToStr(Start);
    Result := Trim(Result);
  end;

begin
  Body := '';
  Keys := '';
  Primary := '';
  Start := 0;
  Explicit := False;
  for I := 0 to Table.Count - 1 do
    if (Table.Commands[I] is TIndexDef) and (TIndexDef(Table.Commands[I]).Kind = ikPrimary) then Explicit := True;
  SetLength(One, 1);
  Alter := TMyAlter.Create;
  try
    Alter.FDialect := Self;
    Alter.FTable := Ident(Table.TableName);
    for I := 0 to Table.Count - 1 do
    begin
      Cmd := Table.Commands[I];
      if Cmd is TColumnDef then
      begin
        Column := TColumnDef(Cmd);
        One[0] := Column.Name;
        Foreign := MyColumn(Self, Column, Table.IsNew);
        if Column.IsAutoIncrement and (Column.StartValue > 0) then Start := Column.StartValue;
        if Table.IsNew then
        begin
          if Column.IsChange then
            raise EDb.Create(0, '', Table.TableName + '.' + Column.Name + ': Change only works in Schema.Table');
          Join(Body, Foreign);
          if (Column.IndexState[ikPrimary] = tsYes) or (Column.IsAutoIncrement and not Explicit) then
          begin
            if Primary <> '' then
              raise EDb.Create(0, '', Table.TableName + ': two primary keys; use Primary([''a'', ''b''])');
            Primary := MyIndex(Self, ikPrimary, '', '', One);
          end;
        end
        else
        begin
          { the new autoincrement column must be created as a key }
          if Column.IsAutoIncrement and not Column.IsChange and not Explicit then
          begin
            Foreign := MyColumn(Self, Column, True) + ' PRIMARY KEY';
            if Column.IsFirst then Foreign := Foreign + ' FIRST'
            else if Column.AfterCol <> '' then Foreign := Foreign + ' AFTER ' + Ident(Column.AfterCol);
          end;
          Alter.Column(Column, Foreign);
          if (Column.IndexState[ikPrimary] = tsYes) and (Column.IsChange or not Column.IsAutoIncrement) then
            Alter.Index('primary', One, MyIndex(Self, ikPrimary, '', '', One), nil);
          if Column.IsChange and (Column.IndexState[ikPrimary] = tsNo) then Alter.Part('DROP PRIMARY KEY', nil);
        end;
        for IndexKind := ikUnique to High(TIndexKind) do
        begin
          if Column.IndexState[IndexKind] = tsUnset then Continue;
          IndexTitle := Column.IndexName[IndexKind];
          if IndexTitle = '' then
            case IndexKind of
              ikUnique: IndexTitle := Table.IndexNameFor(One, 'unique');
              ikIndex: IndexTitle := Table.IndexNameFor(One, 'index');
              ikFullText: IndexTitle := Table.IndexNameFor(One, 'fulltext');
              ikSpatial: IndexTitle := Table.IndexNameFor(One, 'spatialindex');
            end;
          if Column.IndexState[IndexKind] = tsNo then
          begin
            if Column.IsChange then Alter.Part('DROP INDEX ' + Ident(IndexTitle), nil);
          end
          else if Table.IsNew then Join(Keys, MyIndex(Self, IndexKind, IndexTitle, '', One))
          else Alter.Index(IndexTitle, One, MyIndex(Self, IndexKind, IndexTitle, '', One), nil);
        end;
      end
      else if Cmd is TIndexDef then
      begin
        Index := TIndexDef(Cmd);
        Foreign := MyIndex(Self, Index.Kind, Index.Name, Index.Method, Index.Columns);
        if not Table.IsNew then
        begin
          if Index.Kind = ikPrimary then Alter.Index('primary', Index.Columns, Foreign, Index) else Alter.Index(Index.Name, Index.Columns, Foreign, Index);
        end
        else if Index.Kind = ikPrimary then
        begin
          if Primary <> '' then raise EDb.Create(0, '', Table.TableName + ': two primary keys');
          Primary := Foreign;
        end
        else Join(Keys, Foreign);
      end
      else if Cmd is TForeignDef then
      begin
        Foreign := MyForeign(Self, Table, TForeignDef(Cmd));
        if Table.IsNew then Join(Keys, Foreign) else Alter.Foreign(TForeignDef(Cmd), Foreign);
      end
      else if Table.IsNew then
        raise EDb.Create(0, '', Table.TableName + ': drop and rename only work in Schema.Table')
      else
        Alter.Change(TChangeDef(Cmd));
    end;
    if Table.IsNew then
    begin
      if Body = '' then raise EDb.Create(0, '', 'Table without columns: ' + Table.TableName);
      if Primary <> '' then Join(Body, Primary);
      if Keys <> '' then Join(Body, Keys);
      Foreign := 'CREATE ';
      if Table.IsTemporary then Foreign := Foreign + 'TEMPORARY ';
      Push(Alter.FSql, Foreign + 'TABLE ' + Alter.FTable + ' (' + Body + ') ' + Options);
    end
    else
    begin
      Foreign := Options;
      if Foreign <> '' then Alter.Part(Foreign, nil);
      Alter.Flush;
    end;
    Result := Alter.FSql;
  finally
    Alter.Free;
  end;
end;

function TMyDialect.QuoteAny(const Name: string): string;
begin
  Result := '`' + StringReplace(Name, '`', '``', [rfReplaceAll]) + '`';
end;

function TMyDialect.QuoteText(const Text: string): string;
begin
  Result := inherited QuoteText(StringReplace(Text, '\', '\\', [rfReplaceAll]));
end;

function TMyDialect.TableExistsSql: string;
begin
  Result := 'SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = ?' +
    ' AND table_type = ''BASE TABLE''';
end;

function TMyDialect.TablesSql: string;
begin
  Result := 'SELECT table_name, COALESCE(data_length + index_length, 0), engine, table_collation, table_comment' +
    ' FROM information_schema.tables WHERE table_schema = DATABASE() AND table_type = ''BASE TABLE'' ORDER BY table_name';
end;

function TMyDialect.ViewsSql: string;
begin
  Result := 'SELECT table_name FROM information_schema.views WHERE table_schema = DATABASE() ORDER BY table_name';
end;

function TMyDialect.ColumnsSql: string;
begin
  Result := 'SELECT column_name, data_type, column_type, collation_name, is_nullable = ''YES'', column_default IS NOT NULL,' +
    ' column_default, column_comment, extra LIKE ''%auto_increment%'', extra LIKE ''%INVISIBLE%'',' +
    ' CASE WHEN extra LIKE ''%STORED GENERATED%'' THEN ''stored'' WHEN extra LIKE ''%VIRTUAL GENERATED%'' THEN ''virtual''' +
    ' ELSE '''' END, generation_expression' +
    ' FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = ? ORDER BY ordinal_position';
end;

function TMyDialect.IndexesSql: string;
begin
  Result := 'SELECT index_name, COALESCE(column_name, ''''), LOWER(index_type), NOT non_unique, index_name = ''PRIMARY''' +
    ' FROM information_schema.statistics WHERE table_schema = DATABASE() AND table_name = ? ORDER BY index_name, seq_in_index';
end;

function TMyDialect.ForeignKeysSql: string;
begin
  Result := 'SELECT kc.constraint_name, kc.column_name, kc.referenced_table_name, kc.referenced_column_name,' +
    ' LOWER(rc.update_rule), LOWER(rc.delete_rule)' +
    ' FROM information_schema.key_column_usage kc JOIN information_schema.referential_constraints rc' +
    ' ON kc.constraint_schema = rc.constraint_schema AND kc.constraint_name = rc.constraint_name AND rc.table_name = kc.table_name' +
    ' WHERE kc.table_schema = DATABASE() AND kc.table_name = ? AND kc.referenced_table_name IS NOT NULL' +
    ' ORDER BY kc.constraint_name, kc.ordinal_position';
end;

function TMyDialect.ServerSql: string;
begin
  Result := 'SELECT IF(VERSION() LIKE ''%MariaDB%'', ''MariaDB'', ''MySQL''), VERSION()';
end;

function TMyDialect.OpenConnectionsSql: string;
begin
  Result := 'SHOW STATUS LIKE ''Threads_connected''';
end;

function TMyDialect.IsUnknownDatabase(E: EDb): Boolean;
begin
  Result := E.Code = 1049;
end;

function TMyDialect.MigrationLockSql(TimeoutSeconds: Integer): string;
begin
  Result := 'SELECT GET_LOCK(CONCAT(''fw_migrate_'', LEFT(DATABASE(), 40)), ' + IntToStr(TimeoutSeconds) + ')';
end;

function TMyDialect.MigrationUnlockSql: string;
begin
  Result := 'SELECT RELEASE_LOCK(CONCAT(''fw_migrate_'', LEFT(DATABASE(), 40)))';
end;

function TMyDialect.DisableForeignSql: string;
begin
  Result := 'SET foreign_key_checks = 0';
end;

function TMyDialect.EnableForeignSql: string;
begin
  Result := 'SET foreign_key_checks = 1';
end;

{ DEFINER=`user`@`host`: the user may not exist where the file is loaded }
function WithoutDefiner(const Text: string): string;
var
  Position, Count, I: Integer;
begin
  Result := Text;
  Position := Pos('DEFINER=`', Text);
  if (Position = 0) or (Position > 60) then Exit;
  Count := Position + 8;
  for I := 1 to 2 do
  begin
    Inc(Count); { opens }
    while (Count <= Length(Text)) and (Text[Count] <> '`') do Inc(Count);
    Inc(Count); { closes }
    if (I = 1) and (Count <= Length(Text)) and (Text[Count] = '@') then Inc(Count);
  end;
  while (Count <= Length(Text)) and (Text[Count] = ' ') do Inc(Count);
  Result := Copy(Text, 1, Position - 1) + Copy(Text, Count, MaxInt);
end;

{ ENGINE=InnoDB AUTO_INCREMENT=57: the counter is data, not schema }
function WithoutCounter(const Text: string): string;
var
  Position, Count: Integer;
begin
  Result := Text;
  Position := Pos(#10') ENGINE=', Text);
  if Position = 0 then Exit;
  Inc(Position, 10);
  while (Position <= Length(Text)) and (Text[Position] <> ' ') do Inc(Position);
  if Copy(Text, Position, 16) <> ' AUTO_INCREMENT=' then Exit;
  Count := Position + 16;
  while (Count <= Length(Text)) and (Text[Count] in ['0'..'9']) do Inc(Count);
  Result := Copy(Text, 1, Position - 1) + Copy(Text, Count, MaxInt);
end;

{ does the view reference this table? Name is an alias or a column if it follows AS, a dot or another name }
function UsesTable(const Sql, Name: string): Boolean;
var
  Position, Start: Integer;
  Character, Before: Char;
begin
  Result := False;
  Position := 1;
  while Position <= Length(Sql) do
  begin
    Character := Sql[Position];
    if not (Character in ['''', '`']) then
    begin
      Inc(Position);
      Continue;
    end;
    Start := Position;
    repeat
      Inc(Position);
      if (Position < Length(Sql)) and (Sql[Position] = '\') and (Character = '''') then Inc(Position, 2);
      { a doubled quote is part of the name }
      while (Position < Length(Sql)) and (Sql[Position] = Character) and (Sql[Position + 1] = Character) do Inc(Position, 2);
    until (Position > Length(Sql)) or (Sql[Position] = Character);
    Inc(Position);
    if (Character <> '`') or (Copy(Sql, Start, Position - Start) <> Name) or (Copy(Sql, Position, 1) = '.') then Continue;
    Before := #0;
    if Start > 1 then Before := Sql[Start - 1];
    if Before = '(' then Exit(True);
    if Before <> ' ' then Continue;
    { from `x`, join `x`, straight_join `x` }
    if SameText(Copy(Sql, Start - 5, 4), 'from') or SameText(Copy(Sql, Start - 5, 4), 'join') then Exit(True);
  end;
end;

{ no DROP: loading it by mistake into a database with tables stops with an error instead of deleting them }
function TMyDialect.DumpSchema(Fetch: TDbFetch): string;
var
  Rows, One: TDbRows;
  Names, Defs: TStringArray;
  Used: array of Boolean;
  I, K, Left: Integer;
  Ready, Moved: Boolean;

  procedure Line(const Text: string);
  begin
    DumpSchema := DumpSchema + Text + #10;
  end;

begin
  Result := '';
  Rows := Fetch(TablesSql);
  for I := 0 to High(Rows) do
  begin
    One := Fetch('SHOW CREATE TABLE ' + QuoteAny(Rows[I][0]));
    Line(WithoutCounter(One[0][1]) + ';');
  end;

  Rows := Fetch('SELECT routine_type, routine_name FROM information_schema.routines' +
    ' WHERE routine_schema = DATABASE() ORDER BY routine_type, routine_name');
  for I := 0 to High(Rows) do
  begin
    One := Fetch('SHOW CREATE ' + Rows[I][0] + ' ' + QuoteAny(Rows[I][1]));
    if One[0][2] = '' then
      raise EDb.Create(0, '', 'No permission to read routine ' + Rows[I][1]);
    Line('DELIMITER ;;');
    Line(WithoutDefiner(One[0][2]) + ' ;;');
    Line('DELIMITER ;');
  end;

  { a view that uses another one comes after it }
  Rows := Fetch(ViewsSql);
  Names := nil;
  Defs := nil;
  Used := nil;
  Left := Length(Rows);
  SetLength(Names, Left);
  SetLength(Defs, Left);
  SetLength(Used, Left);
  for I := 0 to High(Rows) do
  begin
    Names[I] := QuoteAny(Rows[I][0]);
    One := Fetch('SHOW CREATE VIEW ' + Names[I]);
    Defs[I] := WithoutDefiner(One[0][1]);
    Used[I] := False;
  end;
  repeat
    Moved := False;
    for I := 0 to High(Names) do
    begin
      if Used[I] then Continue;
      Ready := True;
      for K := 0 to High(Names) do
        if (K <> I) and not Used[K] and UsesTable(Defs[I], Names[K]) then Ready := False;
      if not Ready then Continue;
      Line(Defs[I] + ';');
      Used[I] := True;
      Moved := True;
      Dec(Left);
    end;
  until not Moved;
  if Left > 0 then raise EDb.Create(0, '', 'Could not sort the views for schema:dump');

  Rows := Fetch('SELECT trigger_name, action_timing, event_manipulation, event_object_table, action_statement' +
    ' FROM information_schema.triggers WHERE trigger_schema = DATABASE() ORDER BY event_object_table, action_timing,' +
    ' event_manipulation, action_order');
  for I := 0 to High(Rows) do
  begin
    Line('DELIMITER ;;');
    Line('CREATE TRIGGER ' + QuoteAny(Rows[I][0]) + ' ' + Rows[I][1] + ' ' + Rows[I][2] + ' ON ' + QuoteAny(Rows[I][3]) +
      ' FOR EACH ROW ' + Rows[I][4] + ' ;;');
    Line('DELIMITER ;');
  end;
end;

{ ==== database schema: end ==== }

{ MySQL 8.0.1 and later; the caller handles the syntax error from older versions }
function TMyDialect.SkipLocked: string;
begin
  Result := ' FOR UPDATE SKIP LOCKED';
end;

function TMyDialect.UpsertTail(const QuotedKeys, QuotedCols: array of string): string;
var
  Item: string;
begin
  { MySQL finds the key on its own, from the unique indexes }
  Result := '';
  for Item in QuotedCols do
  begin
    if Result <> '' then Result := Result + ', ';
    Result := Result + Item + ' = VALUES(' + Item + ')';
  end;
  Result := ' ON DUPLICATE KEY UPDATE ' + Result;
end;

function TMyDialect.MaxParams: Integer;
begin
  Result := 65535;
end;

function TMyDialect.SharedLock: string;
begin
  Result := ' LOCK IN SHARE MODE';
end;

function TMyDialect.JsonValue(const Col, Path: string): string;
begin
  Result := 'json_unquote(json_extract(' + Col + ', ''' + Path + '''))';
end;

function TMyDialect.JsonBool(const Col, Path, Op: string; Value: Boolean): string;
begin
  Result := 'json_extract(' + Col + ', ''' + Path + ''') ' + Op;
  if Value then Result := Result + ' true' else Result := Result + ' false';
end;

function TMyDialect.JsonContains(const Col, Path: string): string;
begin
  Result := 'json_contains(' + Col + ', ?, ''' + Path + ''')';
end;

function TMyDialect.JsonHasKey(const Col, Path: string): string;
begin
  Result := 'ifnull(json_contains_path(' + Col + ', ''one'', ''' + Path + '''), 0)';
end;

function TMyDialect.JsonLength(const Col, Path: string): string;
begin
  Result := 'json_length(' + Col + ', ''' + Path + ''')';
end;

function TMyDialect.JsonSet(const Col, Path: string; AsJson: Boolean): string;
begin
  Result := Col + ' = json_set(' + Col + ', ''' + Path + ''', ';
  if AsJson then Result := Result + 'cast(? as json))' else Result := Result + '?)';
end;

function TMyDialect.DatePart(Part: TDatePart; const Col: string): string;
const
  Fn: array[TDatePart] of string = ('date', 'time', 'day', 'month', 'year');
begin
  Result := Fn[Part] + '(' + Col + ')';
end;

function TMyDialect.Like(const Col: string; Negate, CaseSensitive: Boolean): string;
begin
  Result := Col;
  if Negate then Result := Result + ' NOT';
  Result := Result + ' LIKE';
  { the parameter arrives as connection text; the cast forces a byte-by-byte comparison }
  if CaseSensitive then Result := Result + ' CAST(? AS BINARY)' else Result := Result + ' ?';
end;

function TMyDialect.FullText(const Cols, Mode: string): string;
begin
  Result := 'MATCH (' + Cols + ') AGAINST (? IN ';
  if Mode = 'boolean' then Result := Result + 'BOOLEAN MODE)'
  else if Mode = '' then Result := Result + 'NATURAL LANGUAGE MODE)'
  else raise EDb.Create(0, '', 'Unknown full-text search mode: ' + Mode);
end;

function TMyDialect.NullSafeEquals(const Col: string): string;
begin
  Result := Col + ' <=> ?';
end;

function TMyDialect.RandomOrder(Seed: Int64): string;
begin
  if Seed = 0 then Result := 'RAND()' else Result := 'RAND(' + IntToStr(Seed) + ')';
end;

function TMyDialect.InsertIgnore(const InsertSql: string): string;
begin
  Result := 'INSERT IGNORE' + Copy(InsertSql, 7, MaxInt);
end;

function TMyDialect.EmptyInsert(const QTable: string): string;
begin
  Result := 'INSERT INTO ' + QTable + ' () VALUES ()';
end;

function TMyDialect.UpdateSql(const QTable, QAlias, Joins, Sets, Tail: string): string;
begin
  Result := 'UPDATE ' + WithAlias(QTable, QAlias) + Joins + ' SET ' + Sets + Tail;
end;

function TMyDialect.DeleteSql(const QTable, QAlias, Joins, Tail: string): string;
begin
  Result := ' FROM ' + WithAlias(QTable, QAlias) + Joins + Tail;
  if Joins = '' then Result := 'DELETE' + Result
  else if QAlias <> '' then Result := 'DELETE ' + QAlias + Result
  else Result := 'DELETE ' + QTable + Result;
end;

constructor TMyDriver.Create;
begin
  Dialect := TMyDialect.Create;
end;

function TMyDriver.DefaultPort: Word;
begin
  Result := 3306;
end;

function TMyDriver.Connect(const Config: TDbConfig): TDbConn;
begin
  Result := TMyConn.Create(Config);
end;

initialization
  RegisterDbDriver('mysql', TMyDriver.Create);

end.
