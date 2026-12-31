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
    Types: array of record T: Byte; Flags: Word; end;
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
    procedure Need(N: PtrInt);
    function ReadPacket(out Len: PtrInt): PByte;
    procedure Put(P: Pointer; Len: PtrInt);
    procedure PutByte(B: Byte);
    procedure PutInt(V: QWord; Bytes: Integer);
    procedure PutLenStr(const S: string);
    procedure Start;
    procedure Send;
    procedure Fail(P: PByte; Len: PtrInt);
    procedure Handshake(const C: TDbConfig);
    function ReadOk(P: PByte; Len: PtrInt; var Res: TDbResult): Word;
    procedure ReadColumn(S: TMyStmt; Index: Integer; Compare: Boolean);
    procedure SkipEof;
    function Prepare(const Sql: string): TMyStmt;
    procedure Close(S: TMyStmt);
    procedure Evict;
    procedure DecodeRow(S: TMyStmt; P: PByte);
    procedure DoRun(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult);
    procedure ReadResults(S: TMyStmt; Sink: TDbSink; out Res: TDbResult);
  public
    constructor Create(const C: TDbConfig);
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
    function QuoteText(const S: string): string; override;
    function CompileTable(T: TTableDef): TStringArray; override;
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

function Sha1Of(const S: RawByteString): RawByteString;
var
  H: TSha1;
  D: TSha1Digest;
begin
  H.Full(Pointer(S), Length(S), D);
  SetString(Result, PAnsiChar(@D), SizeOf(D));
end;

function Sha256Of(const S: RawByteString): RawByteString;
var
  H: TSha256;
  D: TSha256Digest;
begin
  H.Full(Pointer(S), Length(S), D);
  SetString(Result, PAnsiChar(@D), SizeOf(D));
end;

function XorStr(const A, B: RawByteString): RawByteString;
var
  I: Integer;
begin
  SetLength(Result, Length(A));
  for I := 1 to Length(A) do
    Result[I] := AnsiChar(Ord(A[I]) xor Ord(B[(I - 1) mod Length(B) + 1]));
end;

function Mgf1(const Seed: RawByteString; Len: Integer): RawByteString;
var
  I: Integer;
begin
  Result := '';
  I := 0;
  while Length(Result) < Len do
  begin
    Result := Result + Sha1Of(Seed + AnsiChar(I shr 24) + AnsiChar(I shr 16 and 255) +
      AnsiChar(I shr 8 and 255) + AnsiChar(I and 255));
    Inc(I);
  end;
  SetLength(Result, Len);
end;

function TOaep.Encrypt(const Msg: RawByteString): RawByteString;
var
  K: Integer;
  Db, Seed, Em: RawByteString;
  Num: PBigInt;
begin
  K := fModulusLen;
  if Length(Msg) > K - 42 then
    raise EDb.Create(0, '', 'Password too long for the server key');
  Db := Sha1Of('') + StringOfChar(AnsiChar(#0), K - Length(Msg) - 42) + #1 + Msg;
  SetLength(Seed, 20);
  RandomBytes(PByte(Seed), 20);
  Db := XorStr(Db, Mgf1(Seed, Length(Db)));
  Seed := XorStr(Seed, Mgf1(Db, 20));
  Em := #0 + Seed + Db;
  Num := Load(Pointer(Em), K);
  CurrentModulo := rmM;
  Num := ModPower(Num, fE, nil);
  Result := Num^.Save(True);
  while Length(Result) < K do Result := #0 + Result;
end;

function Scramble(const Plugin, Password, Salt: RawByteString; Tls: Boolean): RawByteString;
var
  H: RawByteString;
begin
  if Plugin = 'mysql_native_password' then
  begin
    if Password = '' then Exit('');
    H := Sha1Of(Password);
    Result := XorStr(H, Sha1Of(Salt + Sha1Of(H)));
  end
  else if Plugin = 'caching_sha2_password' then
  begin
    if Password = '' then Exit('');
    H := Sha256Of(Password);
    Result := XorStr(H, Sha256Of(Sha256Of(H) + Salt));
  end
  else if (Plugin = 'mysql_clear_password') and Tls then
    Result := Password + #0
  else
    { for a user that does not exist, the server picks a random login method, often sha256_password }
    raise EDb.Create(0, '', 'Unsupported MySQL login method: ' + Plugin + '. MySQL also answers this way when the user does not exist: ' +
      'check DB_USERNAME and DB_PASSWORD');
end;

{ ---------- reading fields ---------- }

function LenInt(var P: PByte): Int64; inline;
begin
  case P^ of
    0..250: begin Result := P^; Inc(P); end;
    252: begin Result := PWord(P + 1)^; Inc(P, 3); end;
    253: begin Result := PWord(P + 1)^ or (Cardinal((P + 3)^) shl 16); Inc(P, 4); end;
    254: begin Result := PInt64(P + 1)^; Inc(P, 9); end;
  else
    Result := 0;
    Inc(P);
  end;
end;

function ZStr(var P: PByte; Stop: PByte): RawByteString;
var
  S: PByte;
begin
  S := P;
  while (P < Stop) and (P^ <> 0) do Inc(P);
  SetString(Result, PAnsiChar(S), P - S);
  if P < Stop then Inc(P);
end;

{ ---------- TMyConn ---------- }

constructor TMyConn.Create(const C: TDbConfig);
begin
  FMaxStmts := C.MaxStatements;
  FCap := 32 * 1024;
  FBuf := GetMem(FCap);
  SetLength(FOut, 4096);
  try
    FSock := TCrtSocket.Open(C.Host, IntToStr(C.Port), nlTcp, C.TimeoutMs);
  except
    on E: Exception do
      raise EDbLost.Create(2002, 'HY000', Format('Cannot connect to the database at %s:%d (%s)', [C.Host, C.Port, E.Message]));
  end;
  FSock.TcpNoDelay := True;
  Handshake(C);
  { innodb_parallel_read_threads: without this, each COUNT(*) with no WHERE opens 4 InnoDB threads, and under concurrent
    access a paginated list gets about 25 times slower. The versioned comment spares old MySQL and MariaDB }
  Exec('SET NAMES utf8mb4, sql_mode=CONCAT(@@sql_mode,'',STRICT_TRANS_TABLES'')' +
    ' /*!80014 , SESSION innodb_parallel_read_threads=1 */');
end;

destructor TMyConn.Destroy;
var
  I: Integer;
  S: TMyStmt;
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
      S := FStmts[I];
      FStmts[I] := S.Next;
      S.Free;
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

{ makes sure there are N bytes from FPos on }
procedure TMyConn.Need(N: PtrInt);
var
  Got: Integer;
begin
  if FEnd - FPos >= N then Exit;
  if FCap - FPos < N then
  begin
    Move((FBuf + FPos)^, FBuf^, FEnd - FPos);
    Dec(FEnd, FPos);
    FPos := 0;
    if FCap < N then
    begin
      FCap := N + N div 2;
      ReallocMem(FBuf, FCap);
    end;
  end;
  while FEnd - FPos < N do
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

procedure TMyConn.Put(P: Pointer; Len: PtrInt);
begin
  if FOutLen + Len > Length(FOut) then
    SetLength(FOut, (FOutLen + Len) * 2);
  if Len > 0 then Move(P^, (PByte(Pointer(FOut)) + FOutLen)^, Len);
  Inc(FOutLen, Len);
end;

procedure TMyConn.PutByte(B: Byte);
begin
  Put(@B, 1);
end;

procedure TMyConn.PutInt(V: QWord; Bytes: Integer);
begin
  Put(@V, Bytes);
end;

procedure TMyConn.PutLenStr(const S: string);
begin
  if Length(S) < 251 then PutByte(Length(S))
  else if Length(S) < $10000 then begin PutByte(252); PutInt(Length(S), 2); end
  else if Length(S) < $1000000 then begin PutByte(253); PutInt(Length(S), 3); end
  else begin PutByte(254); PutInt(Length(S), 8); end;
  Put(Pointer(S), Length(S));
end;

procedure TMyConn.Send;
var
  P: PByte;
  Left, Part: PtrInt;
begin
  P := Pointer(FOut);
  Left := FOutLen - 4;
  repeat
    { the header of each piece takes the 4 bytes before it, already sent or reserved }
    Part := Left;
    if Part > MaxPacket then Part := MaxPacket;
    PCardinal(P)^ := Part or (Cardinal(FSeq) shl 24);
    Inc(FSeq);
    if not FSock.TrySndLow(P, Part + 4) then Lost('send failed');
    Inc(P, Part);
    Dec(Left, Part);
  until (Left <= 0) and (Part < MaxPacket);
end;

procedure TMyConn.Fail(P: PByte; Len: PtrInt);
var
  Code: Word;
  State, Msg: string;
begin
  Code := PWord(P + 1)^;
  Inc(P, 3);
  Dec(Len, 3);
  State := '';
  if (Len >= 6) and (P^ = Ord('#')) then
  begin
    SetString(State, PChar(P + 1), 5);
    Inc(P, 6);
    Dec(Len, 6);
  end;
  SetString(Msg, PChar(P), Len);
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

procedure TMyConn.Handshake(const C: TDbConfig);
var
  P, Stop: PByte;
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
  P := ReadPacket(Len);
  Stop := P + Len;
  if P^ = $FF then Fail(P, Len);
  if P^ <> 10 then raise EDb.Create(0, '', 'Unsupported MySQL protocol');
  Inc(P);
  ZStr(P, Stop);
  Inc(P, 4);
  SetString(Salt, PAnsiChar(P), 8);
  Inc(P, 9);
  Caps := PWord(P)^;
  Inc(P, 5);
  Caps := Caps or (Cardinal(PWord(P)^) shl 16);
  Inc(P, 13);
  Salt := Salt + ZStr(P, Stop);
  SetLength(Salt, 20);
  Plugin := ZStr(P, Stop);
  if Plugin = '' then Plugin := 'mysql_native_password';

  Mine := CLIENT_BASE or CLIENT_AUTH_LENENC or (Caps and CLIENT_DEPRECATE_EOF);
  FEofStyle := Caps and CLIENT_DEPRECATE_EOF = 0;
  if C.Database <> '' then Mine := Mine or CLIENT_CONNECT_WITH_DB;
  Tls := C.Tls <> '';
  if Tls then
  begin
    if (C.Tls <> 'require') and (C.Tls <> 'insecure') then
      raise EDb.Create(0, '', 'Invalid TLS option: ' + C.Tls);
    if Caps and CLIENT_SSL = 0 then
      raise EDb.Create(0, '', 'The MySQL server does not offer TLS');
    Mine := Mine or CLIENT_SSL;
    FOutLen := 4;
    PutHead;
    Send;
    FSock.TLS.IgnoreCertificateErrors := C.Tls = 'insecure';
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
  Put(PChar(C.User), Length(C.User) + 1);
  PutLenStr(Scramble(Plugin, C.Password, Salt, Tls));
  if C.Database <> '' then Put(PChar(C.Database), Length(C.Database) + 1);
  Put(PAnsiChar(Plugin), Length(Plugin) + 1);
  Send;

  repeat
    P := ReadPacket(Len);
    Stop := P + Len;
    case P^ of
      $00: Break;
      $FF: Fail(P, Len);
      $FE:
        begin
          Inc(P);
          Plugin := ZStr(P, Stop);
          SetString(Salt, PAnsiChar(P), Stop - P);
          if Length(Salt) > 20 then SetLength(Salt, 20);
          FOutLen := 4;
          Auth := Scramble(Plugin, C.Password, Salt, Tls);
          Put(Pointer(Auth), Length(Auth));
          Send;
        end;
      $01:
        if (P + 1)^ = 4 then
        begin
          { the server does not have the password cached: it needs the full password, protected }
          if not Tls then
          begin
            FOutLen := 4;
            PutByte(2);
            Send;
            P := ReadPacket(Len);
            if P^ = $FF then Fail(P, Len);
            SetString(Pem, PAnsiChar(P + 1), Len - 1);
            Rsa := TOaep.Create;
            try
              if not Rsa.LoadFromPublicKeyPem(Pem) then
                raise EDb.Create(0, '', 'Invalid MySQL public key');
              Auth := Rsa.Encrypt(XorStr(RawByteString(C.Password) + #0, Salt));
            finally
              Rsa.Free;
            end;
          end
          else
            Auth := RawByteString(C.Password) + #0;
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
function TMyConn.ReadOk(P: PByte; Len: PtrInt; var Res: TDbResult): Word;
begin
  Inc(P);
  Res.Affected := LenInt(P);
  Res.LastId := LenInt(P);
  Result := PWord(P)^;
end;

procedure TMyConn.SkipEof;
var
  Len: PtrInt;
begin
  if FEofStyle then ReadPacket(Len);
end;

function KindOf(T: Byte; Flags, Charset: Word): TDbKind;
begin
  case T of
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

procedure TMyConn.ReadColumn(S: TMyStmt; Index: Integer; Compare: Boolean);
var
  P, Tail: PByte;
  Len: PtrInt;
  I, N: Integer;
  K: TDbKind;
begin
  P := ReadPacket(Len);
  if P^ = $FF then Fail(P, Len);
  Tail := P + Len - 12;
  for I := 1 to 4 do
  begin { catalog, schema, table, original table }
    N := LenInt(P);
    Inc(P, N);
  end;
  N := LenInt(P);
  K := KindOf((Tail + 6)^, PWord(Tail + 7)^, PWord(Tail)^);
  if not Compare or (Length(S.Cols[Index].Name) <> N) or
     (CompareByte(Pointer(S.Cols[Index].Name)^, P^, N) <> 0) or (S.Cols[Index].Kind <> K) then
  begin
    if Compare then S.ColumnsChanged;
    SetString(S.Cols[Index].Name, PChar(P), N);
    S.Cols[Index].Kind := K;
  end;
  S.Types[Index].T := (Tail + 6)^;
  S.Types[Index].Flags := PWord(Tail + 7)^;
end;

function TMyConn.Prepare(const Sql: string): TMyStmt;
var
  P: PByte;
  Len: PtrInt;
  H: Cardinal;
  I, Cols: Integer;
begin
  H := crc32c(0, Pointer(Sql), Length(Sql));
  Inc(FTick);
  Result := FStmts[H and High(FStmts)];
  while Result <> nil do
  begin
    if (Result.Hash = H) and (Result.Sql = Sql) then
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
  P := ReadPacket(Len);
  if P^ = $FF then Fail(P, Len);
  Result := TMyStmt.Create;
  try
    Result.Id := PCardinal(P + 1)^;
    Cols := PWord(P + 5)^;
    Result.Params := PWord(P + 7)^;
    Result.Sql := Sql;
    Result.Hash := H;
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
  Result.Next := FStmts[H and High(FStmts)];
  FStmts[H and High(FStmts)] := Result;
  Inc(FStmtCount);
end;

{ removes it from the cache and closes it on the server }
procedure TMyConn.Close(S: TMyStmt);
var
  L: ^TMyStmt;
begin
  L := @FStmts[S.Hash and High(FStmts)];
  while L^ <> S do L := @L^.Next;
  L^ := S.Next;
  Dec(FStmtCount);
  Start;
  PutByte($19);
  PutInt(S.Id, 4);
  S.Free;
  Send;
end;

{ closes the least recently used }
procedure TMyConn.Evict;
var
  I: Integer;
  S, Old: TMyStmt;
begin
  Old := nil;
  for I := 0 to High(FStmts) do
  begin
    S := FStmts[I];
    while S <> nil do
    begin
      if (Old = nil) or (S.Used < Old.Used) then Old := S;
      S := S.Next;
    end;
  end;
  if Old <> nil then Close(Old);
end;

function MakeDate(Y, M, D: Integer): Double;
begin
  { 0000-00-00 and the like become zero, which is "no date" in Pascal }
  if (Y < 1) or (Y > 9999) or (M < 1) or (M > 12) or (D < 1) or (D > MonthDays[IsLeapYear(Y), M]) then Exit(0);
  { days since 12/30/1899, with the year starting in March }
  if M > 2 then Dec(M, 3)
  else
  begin
    Inc(M, 9);
    Dec(Y);
  end;
  Result := 365 * Y + Y div 4 - Y div 100 + Y div 400 + (153 * M + 2) div 5 + D - 693900;
end;

procedure TMyConn.DecodeRow(S: TMyStmt; P: PByte);
var
  I, N: Integer;
  Bits, B: PByte;
  C: PDbCell;
  T: Double;
begin
  Inc(P);
  Bits := P;
  N := Length(S.Cols);
  Inc(P, (N + 9) shr 3);
  C := Pointer(FCells);
  for I := 0 to N - 1 do
  begin
    if (Bits + (I + 2) shr 3)^ and (1 shl ((I + 2) and 7)) <> 0 then
    begin
      C^.Kind := dkNull;
      C^.I := 0;
      C^.Len := 0;
      Inc(C);
      Continue;
    end;
    C^.Kind := S.Cols[I].Kind;
    case S.Types[I].T of
      1: begin
           if C^.Kind = dkUInt then C^.I := P^ else C^.I := PShortInt(P)^;
           Inc(P);
         end;
      2, 13:
         begin
           if C^.Kind = dkUInt then C^.I := PWord(P)^ else C^.I := PSmallInt(P)^;
           Inc(P, 2);
         end;
      3, 9:
         begin
           if C^.Kind = dkUInt then C^.I := PCardinal(P)^ else C^.I := PLongint(P)^;
           Inc(P, 4);
         end;
      8: begin C^.I := PInt64(P)^; Inc(P, 8); end;
      4: begin C^.D := PSingle(P)^; Inc(P, 4); end;
      5: begin C^.D := PDouble(P)^; Inc(P, 8); end;
      7, 10, 12:
         begin
           C^.D := 0;
           B := P + 1;
           if P^ >= 4 then C^.D := MakeDate(PWord(B)^, (B + 2)^, (B + 3)^);
           if P^ >= 7 then
           begin
             T := ((B + 4)^ * 3600 + (B + 5)^ * 60 + (B + 6)^) / 86400;
             if P^ >= 11 then T := T + PCardinal(B + 7)^ / 86400000000.0;
             if C^.D < 0 then C^.D := C^.D - T else C^.D := C^.D + T;
           end;
           Inc(P, P^ + 1);
         end;
      11:
         begin
           C^.D := 0;
           B := P + 1;
           if P^ >= 8 then
           begin
             C^.D := PCardinal(B + 1)^ + ((B + 5)^ * 3600 + (B + 6)^ * 60 + (B + 7)^) / 86400;
             if B^ <> 0 then C^.D := -C^.D;
           end;
           Inc(P, P^ + 1);
         end;
      16:
         begin { BIT: most significant byte first }
           N := LenInt(P);
           C^.I := 0;
           while N > 0 do
           begin
             C^.I := (C^.I shl 8) or P^;
             Inc(P);
             Dec(N);
           end;
           N := Length(S.Cols);
         end;
    else
      C^.Len := LenInt(P);
      C^.P := PChar(P);
      Inc(P, C^.Len);
    end;
    Inc(C);
  end;
end;

procedure TMyConn.ReadResults(S: TMyStmt; Sink: TDbSink; out Res: TDbResult);
var
  P: PByte;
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
    P := ReadPacket(Len);
    if P^ = $FF then Fail(P, Len);
    if P^ = 0 then
    begin
      if First then Status := ReadOk(P, Len, Res) else Status := ReadOk(P, Len, Dummy);
    end
    else
    begin
      Broken := True; { if anything fails in the middle of the rows, the connection is no longer usable }
      Cols := LenInt(P);
      if Cols <> Length(S.Cols) then
      begin
        S.ColumnsChanged;
        SetLength(S.Cols, Cols);
        SetLength(S.Types, Cols);
        for I := 0 to Cols - 1 do ReadColumn(S, I, False);
      end
      else
        for I := 0 to Cols - 1 do ReadColumn(S, I, True);
      SkipEof;
      if Length(FCells) < Cols then SetLength(FCells, Cols);
      if First and (Sink <> nil) then Sink.Start(S);
      repeat
        P := ReadPacket(Len);
        if P^ = $FF then
        begin
          Broken := False;
          Fail(P, Len);
        end;
        if (P^ = $FE) and (Len < MaxPacket) then Break;
        if First and (Sink <> nil) then
        begin
          DecodeRow(S, P);
          Sink.Row(Pointer(FCells));
        end;
      until False;
      if FEofStyle then Status := PWord(P + 3)^
      else Status := ReadOk(P, Len, Dummy);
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
  V: ^TDbValue;
  Null: Byte;

  procedure PutDate(Value: TDateTime);
  var
    Y, M, D: Word;
    Days, S: Integer;
    Micros: Int64;
  begin
    SplitDateTime(Value, Days, Micros, True);
    DecodeDate(Days, Y, M, D);
    S := Micros div 1000000;
    Micros := Micros mod 1000000;
    if Micros = 0 then PutByte(7) else PutByte(11);
    PutInt(Y, 2);
    PutByte(M);
    PutByte(D);
    PutByte(S div 3600);
    PutByte(S div 60 mod 60);
    PutByte(S mod 60);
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
      V := @Params[I];
      case V^.Kind of
        dkNull: ;
        dkInt, dkUInt: PutInt(V^.I, 8);
        dkBool: PutByte(V^.I);
        dkFloat: Put(@V^.D, 8);
        dkDate, dkDateTime: PutDate(V^.D);
        dkTime: PutLenStr(V^.AsText);
        dkRaw: raise EDb.Create(0, '', 'Db.Raw cannot be a parameter of handwritten SQL');
      else
        PutLenStr(V^.S);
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
  S: TMyStmt;
  Res: TDbResult;
begin
  S := TMyStmt.Create;
  try
    Start;
    PutByte(3);
    Put(Pointer(Sql), Length(Sql));
    Send;
    ReadResults(S, nil, Res);
  finally
    S.Free;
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
    procedure Alone(const Part: string; C: TTableCommand);
    procedure Part(const S: string; C: TTableCommand);
    procedure Column(C: TColumnDef; const Definition: string);
    procedure Index(const Name: string; const Cols: TStringArray; const S: string; C: TTableCommand);
    procedure Foreign(F: TForeignDef; const S: string);
    procedure Change(C: TChangeDef);
  end;

procedure Push(var A: TStringArray; const S: string);
begin
  SetLength(A, Length(A) + 1);
  A[High(A)] := S;
end;

function Has(const A: TStringArray; const S: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(A) do
    if SameText(A[I], S) then Exit(True);
  Result := False;
end;

function HasOptions(C: TTableCommand): Boolean;
begin
  Result := (C.LockMode <> '') or (C.AlterAlgorithm <> '');
end;

{ charset, collation, engine and modes go unquoted: only letters, numbers and _ }
function Word_(const S: string): string;
var
  C: Char;
begin
  for C in S do
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
      raise EDb.Create(0, '', 'Invalid option: ' + S);
  Result := S;
end;

function MyColumns(D: TDbDialect; const Cols: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Cols) do
  begin
    if I > 0 then Result := Result + ', ';
    Result := Result + D.Ident(Cols[I]);
  end;
  if Result = '' then raise EDb.Create(0, '', 'Index without columns');
end;

function MyList(D: TDbDialect; const Values: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Values) do
  begin
    if I > 0 then Result := Result + ', ';
    Result := Result + D.QuoteText(Values[I]);
  end;
end;

function MyType(D: TDbDialect; C: TColumnDef): string;

  function Precision(const S: string): string;
  begin
    Result := S;
    if C.Size > 0 then Result := Result + '(' + IntToStr(C.Size) + ')';
  end;

begin
  Result := '';
  case C.Kind of
    ctBigInteger: Result := 'bigint';
    ctInteger: Result := 'int';
    ctMediumInteger: Result := 'mediumint';
    ctSmallInteger: Result := 'smallint';
    ctTinyInteger: Result := 'tinyint';
    ctStr: Result := 'varchar(' + IntToStr(C.Size) + ')';
    ctChar: Result := 'char(' + IntToStr(C.Size) + ')';
    ctText: Result := 'text';
    ctTinyText: Result := 'tinytext';
    ctMediumText: Result := 'mediumtext';
    ctLongText: Result := 'longtext';
    ctDecimal: Result := 'decimal(' + IntToStr(C.Size) + ', ' + IntToStr(C.Decimals) + ')';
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
      if C.Size = 0 then Result := 'blob'
      else if C.IsFixed then Result := 'binary(' + IntToStr(C.Size) + ')'
      else Result := 'varbinary(' + IntToStr(C.Size) + ')';
    ctLongBinary: Result := 'longblob';
    ctEnum: Result := 'enum(' + MyList(D, C.Values) + ')';
    ctSet: Result := 'set(' + MyList(D, C.Values) + ')';
    ctUuid: Result := 'char(36)';
    ctUlid: Result := 'char(26)';
    ctIpAddress: Result := 'varchar(45)';
    ctMacAddress: Result := 'varchar(17)';
    ctGeometry:
      begin
        Result := LowerCase(Word_(C.RawType));
        if Result = '' then Result := 'geometry';
        if C.Size > 0 then Result := Result + ' srid ' + IntToStr(C.Size);
      end;
    ctRaw: Result := C.RawType;
  end;
end;

{ bytes that are not valid text }
function HexText(const S: string): string;
var
  I: Integer;
begin
  Result := 'X''';
  for I := 1 to Length(S) do Result := Result + IntToHex(Ord(S[I]), 2);
  Result := Result + '''';
end;

function MyDefault(D: TDbDialect; C: TColumnDef): string;
begin
  if C.CurrentDefault then
    case C.Kind of
      ctDate: Exit('(CURDATE())');
      ctYear: Exit('(YEAR(CURDATE()))');
      ctDateTime, ctTimestamp:
        begin
          Result := 'CURRENT_TIMESTAMP';
          if C.Size > 0 then Result := Result + '(' + IntToStr(C.Size) + ')';
          Exit;
        end;
    else
      raise EDb.Create(0, '', C.Name + ': UseCurrent only works for date, date and time or year');
    end;
  if C.DefaultExpr <> '' then Exit(C.DefaultExpr);
  case C.DefaultValue.Kind of
    dkNull: Exit('NULL');
    dkInt, dkUInt, dkBool, dkDecimal, dkFloat: Result := C.DefaultValue.AsText;
    dkBlob: Result := HexText(C.DefaultValue.S);
  else
    Result := D.QuoteText(C.DefaultValue.AsText);
  end;
  { for these types MySQL only accepts the default as an expression }
  if (C.Kind in [ctText, ctTinyText, ctMediumText, ctLongText, ctJson, ctLongBinary, ctGeometry]) or
    ((C.Kind = ctBinary) and (C.Size = 0)) then
    Result := '(' + Result + ')';
end;

function MyColumn(D: TDbDialect; C: TColumnDef; IsNew: Boolean): string;
var
  Computed: Boolean;
begin
  Result := D.Ident(C.Name) + ' ' + MyType(D, C);
  if C.IsUnsigned then Result := Result + ' unsigned';
  if C.CharsetName <> '' then Result := Result + ' CHARACTER SET ' + Word_(C.CharsetName);
  if C.CollationName <> '' then Result := Result + ' COLLATE ' + Word_(C.CollationName);
  Computed := (C.VirtualExpr <> '') or (C.StoredExpr <> '');
  if C.VirtualExpr <> '' then Result := Result + ' AS (' + C.VirtualExpr + ')'
  else if C.StoredExpr <> '' then Result := Result + ' AS (' + C.StoredExpr + ') STORED';
  if C.NullState = tsYes then Result := Result + ' NULL'
  else if not Computed or (C.NullState = tsNo) then Result := Result + ' NOT NULL';
  if C.IsInvisible then Result := Result + ' INVISIBLE';
  if C.HasDefault or C.CurrentDefault then Result := Result + ' DEFAULT ' + MyDefault(D, C);
  if C.CurrentOnUpdate then
  begin
    if not (C.Kind in [ctDateTime, ctTimestamp]) then
      raise EDb.Create(0, '', C.Name + ': UseCurrentOnUpdate only works for DateTime and Timestamp');
    Result := Result + ' ON UPDATE CURRENT_TIMESTAMP';
    if C.Size > 0 then Result := Result + '(' + IntToStr(C.Size) + ')';
  end;
  if C.IsAutoIncrement then Result := Result + ' AUTO_INCREMENT';
  if C.HasComment then Result := Result + ' COMMENT ' + D.QuoteText(C.CommentText);
  if IsNew then Exit;
  if C.IsFirst then Result := Result + ' FIRST'
  else if C.AfterCol <> '' then Result := Result + ' AFTER ' + D.Ident(C.AfterCol);
end;

function MyIndex(D: TDbDialect; Kind: TIndexKind; const Name, Method: string; const Cols: TStringArray): string;
const
  Words: array[TIndexKind] of string = ('PRIMARY KEY', 'UNIQUE INDEX', 'INDEX', 'FULLTEXT INDEX', 'SPATIAL INDEX');
begin
  Result := Words[Kind];
  if Kind <> ikPrimary then Result := Result + ' ' + D.Ident(Name);
  if Method <> '' then Result := Result + ' USING ' + UpperCase(Word_(Method));
  Result := Result + ' (' + MyColumns(D, Cols) + ')';
end;

function MyForeign(D: TDbDialect; T: TTableDef; F: TForeignDef): string;
var
  I, K: Integer;
  C: TColumnDef;
begin
  if (F.RefTable = '') or (Length(F.RefColumns) = 0) then
    raise EDb.Create(0, '', T.TableName + ': foreign key ' + F.Name + ' without References(...).On(...)');
  if (F.DeleteRule = 'SET NULL') or (F.UpdateRule = 'SET NULL') then
    for I := 0 to T.Count - 1 do
      if T.Commands[I] is TColumnDef then
      begin
        C := TColumnDef(T.Commands[I]);
        for K := 0 to High(F.Columns) do
          if SameText(C.Name, F.Columns[K]) and (C.NullState <> tsYes) then
            raise EDb.Create(0, '', T.TableName + '.' + C.Name + ': SET NULL requires Nullable on the column');
      end;
  Result := 'CONSTRAINT ' + D.Ident(F.Name) + ' FOREIGN KEY (' + MyColumns(D, F.Columns) + ') REFERENCES ' +
    D.Ident(F.RefTable) + ' (' + MyColumns(D, F.RefColumns) + ')';
  if F.DeleteRule <> '' then Result := Result + ' ON DELETE ' + F.DeleteRule;
  if F.UpdateRule <> '' then Result := Result + ' ON UPDATE ' + F.UpdateRule;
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

procedure TMyAlter.Part(const S: string; C: TTableCommand);
begin
  if (C <> nil) and HasOptions(C) then
  begin
    Alone(S, C);
    Exit;
  end;
  if FParts <> '' then FParts := FParts + ', ';
  FParts := FParts + S;
end;

procedure TMyAlter.Alone(const Part: string; C: TTableCommand);
var
  S: string;
begin
  Flush;
  S := 'ALTER TABLE ' + FTable + ' ' + Part;
  if C.AlterAlgorithm <> '' then S := S + ', ALGORITHM=' + UpperCase(Word_(C.AlterAlgorithm));
  if C.LockMode <> '' then S := S + ', LOCK=' + UpperCase(Word_(C.LockMode));
  Push(FSql, S);
end;

procedure TMyAlter.Column(C: TColumnDef; const Definition: string);
var
  Key: string;
begin
  Key := 'c:' + C.Name;
  { after a drop, the column may depend on what was dropped (expression, position, foreign key) }
  if Has(FMade, Key) or Has(FGone, Key) or
    ((FGone <> nil) and (C.IsChange or (C.AfterCol <> '') or (C.StoredExpr <> '') or (C.VirtualExpr <> ''))) then Flush;
  if C.IsChange then Part('MODIFY COLUMN ' + Definition, C)
  else Part('ADD COLUMN ' + Definition, C);
  if HasOptions(C) then Exit;
  Push(FMade, Key);
  if C.IsChange then Push(FChanged, Key);
  if C.AfterCol <> '' then Push(FMade, 'c:' + C.AfterCol);
end;

procedure TMyAlter.Index(const Name: string; const Cols: TStringArray; const S: string; C: TTableCommand);
var
  I: Integer;
  Clash: Boolean;
begin
  Clash := Has(FMade, 'i:' + Name) or Has(FGone, 'i:' + Name);
  for I := 0 to High(Cols) do Clash := Clash or Has(FGone, 'c:' + Cols[I]);
  if Clash then Flush;
  Part('ADD ' + S, C);
  if (C <> nil) and HasOptions(C) then Exit;
  Push(FMade, 'i:' + Name);
  for I := 0 to High(Cols) do Push(FMade, 'c:' + Cols[I]);
end;

procedure TMyAlter.Foreign(F: TForeignDef; const S: string);
var
  I: Integer;
  Clash: Boolean;
begin
  Clash := Has(FMade, 'f:' + F.Name) or Has(FGone, 'f:' + F.Name);
  for I := 0 to High(F.Columns) do
    Clash := Clash or Has(FGone, 'c:' + F.Columns[I]) or Has(FChanged, 'c:' + F.Columns[I]);
  if Clash then Flush;
  Part('ADD ' + S, F);
  if HasOptions(F) then Exit;
  Push(FMade, 'f:' + F.Name);
  for I := 0 to High(F.Columns) do Push(FMade, 'c:' + F.Columns[I]);
end;

procedure TMyAlter.Change(C: TChangeDef);
var
  Key, S: string;
begin
  case C.Kind of
    ckRenameColumn:
      begin
        Alone('RENAME COLUMN ' + FDialect.Ident(C.Name) + ' TO ' + FDialect.Ident(C.NewName), C);
        Exit;
      end;
    ckRenameIndex:
      begin
        Alone('RENAME INDEX ' + FDialect.Ident(C.Name) + ' TO ' + FDialect.Ident(C.NewName), C);
        Exit;
      end;
    ckDropColumn:
      begin
        Key := 'c:' + C.Name;
        S := 'DROP COLUMN ' + FDialect.Ident(C.Name);
      end;
    ckDropPrimary:
      begin
        Key := 'i:primary';
        S := 'DROP PRIMARY KEY';
      end;
    ckDropIndex:
      begin
        Key := 'i:' + C.Name;
        S := 'DROP INDEX ' + FDialect.Ident(C.Name);
      end;
    ckDropForeign:
      begin
        Key := 'f:' + C.Name;
        S := 'DROP FOREIGN KEY ' + FDialect.Ident(C.Name);
      end;
  end;
  if Has(FMade, Key) or Has(FGone, Key) then Flush;
  Part(S, C);
  if not HasOptions(C) then Push(FGone, Key);
end;

{ TMyDialect }

{ A new table goes out as a single CREATE TABLE, with indexes and keys: it either exists in full or not at all }
function TMyDialect.CompileTable(T: TTableDef): TStringArray;
var
  A: TMyAlter;
  I: Integer;
  K: TIndexKind;
  C: TColumnDef;
  X: TIndexDef;
  Cmd: TTableCommand;
  One: TStringArray;
  Body, Keys, Primary, S, IndexTitle: string;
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
    if T.EngineName <> '' then Result := Result + ' ENGINE=' + Word_(T.EngineName)
    else if T.IsNew then Result := ' ENGINE=InnoDB';
    if T.CharsetName <> '' then Result := Result + ' DEFAULT CHARACTER SET ' + Word_(T.CharsetName)
    else if T.IsNew and (T.CollationName = '') then Result := Result + ' DEFAULT CHARACTER SET utf8mb4';
    if T.CollationName <> '' then Result := Result + ' COLLATE ' + Word_(T.CollationName);
    if T.HasComment then Result := Result + ' COMMENT=' + QuoteText(T.CommentText);
    if Start > 0 then Result := Result + ' AUTO_INCREMENT=' + IntToStr(Start);
    Result := Trim(Result);
  end;

begin
  Body := '';
  Keys := '';
  Primary := '';
  Start := 0;
  Explicit := False;
  for I := 0 to T.Count - 1 do
    if (T.Commands[I] is TIndexDef) and (TIndexDef(T.Commands[I]).Kind = ikPrimary) then Explicit := True;
  SetLength(One, 1);
  A := TMyAlter.Create;
  try
    A.FDialect := Self;
    A.FTable := Ident(T.TableName);
    for I := 0 to T.Count - 1 do
    begin
      Cmd := T.Commands[I];
      if Cmd is TColumnDef then
      begin
        C := TColumnDef(Cmd);
        One[0] := C.Name;
        S := MyColumn(Self, C, T.IsNew);
        if C.IsAutoIncrement and (C.StartValue > 0) then Start := C.StartValue;
        if T.IsNew then
        begin
          if C.IsChange then
            raise EDb.Create(0, '', T.TableName + '.' + C.Name + ': Change only works in Schema.Table');
          Join(Body, S);
          if (C.IndexState[ikPrimary] = tsYes) or (C.IsAutoIncrement and not Explicit) then
          begin
            if Primary <> '' then
              raise EDb.Create(0, '', T.TableName + ': two primary keys; use Primary([''a'', ''b''])');
            Primary := MyIndex(Self, ikPrimary, '', '', One);
          end;
        end
        else
        begin
          { the new autoincrement column must be created as a key }
          if C.IsAutoIncrement and not C.IsChange and not Explicit then
          begin
            S := MyColumn(Self, C, True) + ' PRIMARY KEY';
            if C.IsFirst then S := S + ' FIRST'
            else if C.AfterCol <> '' then S := S + ' AFTER ' + Ident(C.AfterCol);
          end;
          A.Column(C, S);
          if (C.IndexState[ikPrimary] = tsYes) and (C.IsChange or not C.IsAutoIncrement) then
            A.Index('primary', One, MyIndex(Self, ikPrimary, '', '', One), nil);
          if C.IsChange and (C.IndexState[ikPrimary] = tsNo) then A.Part('DROP PRIMARY KEY', nil);
        end;
        for K := ikUnique to High(TIndexKind) do
        begin
          if C.IndexState[K] = tsUnset then Continue;
          IndexTitle := C.IndexName[K];
          if IndexTitle = '' then
            case K of
              ikUnique: IndexTitle := T.IndexNameFor(One, 'unique');
              ikIndex: IndexTitle := T.IndexNameFor(One, 'index');
              ikFullText: IndexTitle := T.IndexNameFor(One, 'fulltext');
              ikSpatial: IndexTitle := T.IndexNameFor(One, 'spatialindex');
            end;
          if C.IndexState[K] = tsNo then
          begin
            if C.IsChange then A.Part('DROP INDEX ' + Ident(IndexTitle), nil);
          end
          else if T.IsNew then Join(Keys, MyIndex(Self, K, IndexTitle, '', One))
          else A.Index(IndexTitle, One, MyIndex(Self, K, IndexTitle, '', One), nil);
        end;
      end
      else if Cmd is TIndexDef then
      begin
        X := TIndexDef(Cmd);
        S := MyIndex(Self, X.Kind, X.Name, X.Method, X.Columns);
        if not T.IsNew then
        begin
          if X.Kind = ikPrimary then A.Index('primary', X.Columns, S, X) else A.Index(X.Name, X.Columns, S, X);
        end
        else if X.Kind = ikPrimary then
        begin
          if Primary <> '' then raise EDb.Create(0, '', T.TableName + ': two primary keys');
          Primary := S;
        end
        else Join(Keys, S);
      end
      else if Cmd is TForeignDef then
      begin
        S := MyForeign(Self, T, TForeignDef(Cmd));
        if T.IsNew then Join(Keys, S) else A.Foreign(TForeignDef(Cmd), S);
      end
      else if T.IsNew then
        raise EDb.Create(0, '', T.TableName + ': drop and rename only work in Schema.Table')
      else
        A.Change(TChangeDef(Cmd));
    end;
    if T.IsNew then
    begin
      if Body = '' then raise EDb.Create(0, '', 'Table without columns: ' + T.TableName);
      if Primary <> '' then Join(Body, Primary);
      if Keys <> '' then Join(Body, Keys);
      S := 'CREATE ';
      if T.IsTemporary then S := S + 'TEMPORARY ';
      Push(A.FSql, S + 'TABLE ' + A.FTable + ' (' + Body + ') ' + Options);
    end
    else
    begin
      S := Options;
      if S <> '' then A.Part(S, nil);
      A.Flush;
    end;
    Result := A.FSql;
  finally
    A.Free;
  end;
end;

function TMyDialect.QuoteAny(const Name: string): string;
begin
  Result := '`' + StringReplace(Name, '`', '``', [rfReplaceAll]) + '`';
end;

function TMyDialect.QuoteText(const S: string): string;
begin
  Result := inherited QuoteText(StringReplace(S, '\', '\\', [rfReplaceAll]));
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
function WithoutDefiner(const S: string): string;
var
  P, Q, I: Integer;
begin
  Result := S;
  P := Pos('DEFINER=`', S);
  if (P = 0) or (P > 60) then Exit;
  Q := P + 8;
  for I := 1 to 2 do
  begin
    Inc(Q); { opens }
    while (Q <= Length(S)) and (S[Q] <> '`') do Inc(Q);
    Inc(Q); { closes }
    if (I = 1) and (Q <= Length(S)) and (S[Q] = '@') then Inc(Q);
  end;
  while (Q <= Length(S)) and (S[Q] = ' ') do Inc(Q);
  Result := Copy(S, 1, P - 1) + Copy(S, Q, MaxInt);
end;

{ ENGINE=InnoDB AUTO_INCREMENT=57: the counter is data, not schema }
function WithoutCounter(const S: string): string;
var
  P, Q: Integer;
begin
  Result := S;
  P := Pos(#10') ENGINE=', S);
  if P = 0 then Exit;
  Inc(P, 10);
  while (P <= Length(S)) and (S[P] <> ' ') do Inc(P);
  if Copy(S, P, 16) <> ' AUTO_INCREMENT=' then Exit;
  Q := P + 16;
  while (Q <= Length(S)) and (S[Q] in ['0'..'9']) do Inc(Q);
  Result := Copy(S, 1, P - 1) + Copy(S, Q, MaxInt);
end;

{ does the view reference this table? Name is an alias or a column if it follows AS, a dot or another name }
function UsesTable(const Sql, Name: string): Boolean;
var
  P, Start: Integer;
  Q, Before: Char;
begin
  Result := False;
  P := 1;
  while P <= Length(Sql) do
  begin
    Q := Sql[P];
    if not (Q in ['''', '`']) then
    begin
      Inc(P);
      Continue;
    end;
    Start := P;
    repeat
      Inc(P);
      if (P < Length(Sql)) and (Sql[P] = '\') and (Q = '''') then Inc(P, 2);
      { a doubled quote is part of the name }
      while (P < Length(Sql)) and (Sql[P] = Q) and (Sql[P + 1] = Q) do Inc(P, 2);
    until (P > Length(Sql)) or (Sql[P] = Q);
    Inc(P);
    if (Q <> '`') or (Copy(Sql, Start, P - Start) <> Name) or (Copy(Sql, P, 1) = '.') then Continue;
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

  procedure Line(const S: string);
  begin
    DumpSchema := DumpSchema + S + #10;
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
  C: string;
begin
  { MySQL finds the key on its own, from the unique indexes }
  Result := '';
  for C in QuotedCols do
  begin
    if Result <> '' then Result := Result + ', ';
    Result := Result + C + ' = VALUES(' + C + ')';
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
