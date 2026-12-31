{ Files: Storage.Put('a.txt', X); Storage.Disk('s3').Get(...)
  This unit has the local disk. S3 lives in Clermont.Storage.S3. }
unit Clermont.Storage;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Support;

type
  EStorage = class(Exception);
  { ../, absolute path, symbolic link or forbidden character: always raises }
  EStoragePath = class(EStorage);

  TDiskConfig = record
    Driver: string;      { local or s3 }
    Root: string;        { local }
    Url: string;         { public base; empty = no Url() on local, bucket address on s3 }
    Visibility: string;  { 'private' (default) or 'public' }
    { True: a write failure raises EStorage instead of returning False }
    Throw: Boolean;
    ReadOnly: Boolean;
    { s3 }
    Key, Secret, Token, Region, Bucket, Endpoint, Prefix: string;
    PathStyle: Boolean;  { MinIO }
    TimeoutMs: Integer;
    CaFile: string;
  end;

  { A disk. Paths are always relative, with /. All methods are thread-safe }
  TDisk = class
  private
    FName: string;
  protected
    FConfig: TDiskConfig;
    { with P already normalized }
    procedure DoPut(const P, Content, Mime, Visibility: string); virtual; abstract;
    function DoGet(const P: string; out Content: string): Boolean; virtual; abstract;
    function DoExists(const P: string): Boolean; virtual; abstract;
    { True if it was deleted or did not exist }
    procedure DoDelete(const P: string); virtual; abstract;
    procedure DoCopy(const A, B: string); virtual; abstract;
    procedure DoMove(const A, B: string); virtual;
    procedure DoAppend(const P, Content: string); virtual;
    procedure DoStat(const P: string; out Bytes, Modified: Int64); virtual; abstract;
    procedure DoList(const P: string; Deep, Dirs: Boolean; L: TStringList); virtual; abstract;
    procedure DoMakeDir(const P: string); virtual; abstract;
    procedure DoDeleteDir(const P: string); virtual; abstract;
    procedure DoSetVisibility(const P, Visibility: string); virtual; abstract;
    procedure Writable;
    function Failed(E: Exception): Boolean;
  public
    constructor Create(const AName: string; const Settings: TDiskConfig); virtual;
    { validates and simplifies: 'a//b/./c' -> 'a/b/c' }
    class function Normalize(const FileName: string; AllowEmpty: Boolean = False): string; static;

    { atomic write: readers see the old file or the new one, never half of it }
    function Put(const FileName, Content: string; const Visibility: string = ''): Boolean;
    { '' if it does not exist; use TryGet or Exists to tell the difference }
    function Get(const FileName: string): string;
    function TryGet(const FileName: string; out Content: string): Boolean;
    { nil if it does not exist or is not JSON }
    function Json(const FileName: string): TJson;
    function Exists(const FileName: string): Boolean;
    function Missing(const FileName: string): Boolean;
    function Delete(const FileName: string): Boolean; overload;
    function Delete(const Paths: array of string): Boolean; overload;
    function Copy(const Source, Target: string): Boolean;
    function Move(const Source, Target: string): Boolean;
    { with a line break between the existing content and the new one }
    function Append(const FileName, Data: string; const Separator: string = LineEnding): Boolean;
    function Prepend(const FileName, Data: string; const Separator: string = LineEnding): Boolean;
    { raise EStorage if it does not exist }
    function Size(const FileName: string): Int64;
    function LastModified(const FileName: string): Int64;
    function MimeType(const FileName: string): string; virtual;
    { md5, sha1 or sha256, in hexadecimal }
    function Checksum(const FileName: string; const Algo: string = 'md5'): string;

    function Files(const Directory: string = ''): TStringArray;
    function AllFiles(const Directory: string = ''): TStringArray;
    function Directories(const Directory: string = ''): TStringArray;
    function AllDirectories(const Directory: string = ''): TStringArray;
    function MakeDirectory(const FileName: string): Boolean;
    function DeleteDirectory(const FileName: string): Boolean;

    { Random name; the extension comes from the CONTENT, never from the name the client sent. Returns the path; '' on failure }
    function PutFile(const Directory: string; Upload: TUploadedFile; const Visibility: string = ''): string;
    function PutFileAs(const Directory: string; Upload: TUploadedFile; const SaveAs: string; const Visibility: string = ''): string;

    function SetVisibility(const FileName, Visibility: string): Boolean;
    function GetVisibility(const FileName: string): string; virtual; abstract;
    function Url(const FileName: string): string; virtual;
    { signed address that expires. Options (s3): ['response-content-disposition', 'attachment'] }
    function TemporaryUrl(const FileName: string; const Expires: Carbon; const Options: array of string): string; virtual; abstract; overload;
    function TemporaryUrl(const FileName: string; const Expires: Carbon): string; overload;
    { local: path on the server; s3: key in the bucket }
    function Path(const FileName: string): string; virtual; abstract;

    function Disk(const DiskName: string): TDisk;
    { at boot; replaces it if it already exists }
    procedure AddDisk(const DiskName: string; const Settings: TDiskConfig);
    procedure SetDefault(const DiskName: string);
    { FILESYSTEM_DISK (local), STORAGE_PATH (storage), APP_URL, AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY, AWS_DEFAULT_REGION,
      AWS_BUCKET, AWS_URL, AWS_ENDPOINT, AWS_USE_PATH_STYLE_ENDPOINT. Disks local, public and s3 }
    procedure ConfigureFromEnv;
    { for tests: replaces the disk with an empty temporary folder, deleted when the program ends }
    function Fake(const DiskName: string = ''): TDisk;
    { restores the disks replaced by Fake and deletes the temporary folders. Do not keep the fake disk after that }
    procedure Unfake;
    procedure AssertExists(const FileName: string);
    procedure AssertMissing(const FileName: string);
    property Name: string read FName;
    property Config: TDiskConfig read FConfig;
  end;
  TDiskClass = class of TDisk;

  TLocalDisk = class(TDisk)
  private
    function Full(const P: string): string;
    procedure WriteNew(const Target, Content: string; const CopyFrom: string; Mode: Integer);
    procedure NeedDir(const Dir: string);
    procedure RemoveTree(const Dir: string);
  protected
    procedure DoPut(const P, Content, Mime, Visibility: string); override;
    function DoGet(const P: string; out Content: string): Boolean; override;
    function DoExists(const P: string): Boolean; override;
    procedure DoDelete(const P: string); override;
    procedure DoCopy(const A, B: string); override;
    procedure DoMove(const A, B: string); override;
    procedure DoAppend(const P, Content: string); override;
    procedure DoStat(const P: string; out Bytes, Modified: Int64); override;
    procedure DoList(const P: string; Deep, Dirs: Boolean; L: TStringList); override;
    procedure DoMakeDir(const P: string); override;
    procedure DoDeleteDir(const P: string); override;
    procedure DoSetVisibility(const P, Visibility: string); override;
  public
    constructor Create(const AName: string; const Settings: TDiskConfig); override;
    function GetVisibility(const FileName: string): string; override;
    { Url + ?expires=...&signature=... with APP_KEY. The route that serves the file checks it with CheckTemporaryUrl }
    function TemporaryUrl(const FileName: string; const Expires: Carbon; const Options: array of string): string; override;
    function CheckTemporaryUrl(const FileName: string; Expires: Int64; const Signature: string): Boolean;
    function Path(const FileName: string): string; override;
  end;

var
  { filled in by Clermont.Storage.S3 }
  S3DiskClass: TDiskClass = nil;

function Storage: TDisk;
function DefaultDiskConfig(const Driver: string): TDiskConfig;
{ type from the content; '' if not recognized }
function SniffMime(const Content: string): string;
{ type from the extension; application/octet-stream if unknown }
function MimeOfName(const FileName: string): string;
{ safe extension for storing an upload, without the dot; '' if unknown }
function SafeExtension(const Content, ClientName: string): string;

implementation

uses
  BaseUnix, mormot.core.base, mormot.crypt.core, Clermont.Encryption, Clermont.HttpClient;

const
  O_CLOEXEC = &2000000;
  O_NOFOLLOW = &400000;
  TmpSuffix = '.fwtmp';

type
  TDiskEntry = record
    Name: string;
    Disk: TDisk;
    Fake: Boolean;
    { what Fake hid; nil = name that only exists in the test }
    Real: TDisk;
  end;

var
  Disks: array of TDiskEntry;
  Retired: array of TDiskEntry;
  Default_: TDisk;

function Storage: TDisk;
begin
  Result := Default_;
end;

function DefaultDiskConfig(const Driver: string): TDiskConfig;
begin
  Result := Default(TDiskConfig);
  Result.Driver := Driver;
  Result.Visibility := 'private';
  Result.Region := 'us-east-1';
  Result.TimeoutMs := 60000;
end;

{ ---------- types ---------- }

type
  TMimePair = record E, M: string; end;

const
  Mimes: array[0..44] of TMimePair = (
    (E: 'jpg'; M: 'image/jpeg'), (E: 'jpeg'; M: 'image/jpeg'), (E: 'png'; M: 'image/png'), (E: 'gif'; M: 'image/gif'),
    (E: 'webp'; M: 'image/webp'), (E: 'avif'; M: 'image/avif'), (E: 'heic'; M: 'image/heic'), (E: 'bmp'; M: 'image/bmp'),
    (E: 'tiff'; M: 'image/tiff'), (E: 'ico'; M: 'image/x-icon'), (E: 'svg'; M: 'image/svg+xml'), (E: 'pdf'; M: 'application/pdf'),
    (E: 'zip'; M: 'application/zip'), (E: 'gz'; M: 'application/gzip'), (E: 'rar'; M: 'application/vnd.rar'),
    (E: '7z'; M: 'application/x-7z-compressed'), (E: 'tar'; M: 'application/x-tar'), (E: 'json'; M: 'application/json'),
    (E: 'xml'; M: 'application/xml'), (E: 'txt'; M: 'text/plain'), (E: 'log'; M: 'text/plain'), (E: 'md'; M: 'text/markdown'),
    (E: 'csv'; M: 'text/csv'), (E: 'html'; M: 'text/html'), (E: 'htm'; M: 'text/html'), (E: 'css'; M: 'text/css'),
    (E: 'js'; M: 'text/javascript'), (E: 'mp3'; M: 'audio/mpeg'), (E: 'ogg'; M: 'audio/ogg'), (E: 'wav'; M: 'audio/wav'),
    (E: 'm4a'; M: 'audio/mp4'), (E: 'mp4'; M: 'video/mp4'), (E: 'webm'; M: 'video/webm'), (E: 'mov'; M: 'video/quicktime'),
    (E: 'avi'; M: 'video/x-msvideo'), (E: 'doc'; M: 'application/msword'), (E: 'xls'; M: 'application/vnd.ms-excel'),
    (E: 'docx'; M: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
    (E: 'xlsx'; M: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
    (E: 'pptx'; M: 'application/vnd.openxmlformats-officedocument.presentationml.presentation'),
    (E: 'odt'; M: 'application/vnd.oasis.opendocument.text'), (E: 'ods'; M: 'application/vnd.oasis.opendocument.spreadsheet'),
    (E: 'pfx'; M: 'application/x-pkcs12'), (E: 'p12'; M: 'application/x-pkcs12'), (E: 'ofx'; M: 'application/x-ofx'));

function MimeOfName(const FileName: string): string;
var
  E: string;
  I: Integer;
begin
  E := LowerCase(System.Copy(ExtractFileExt(FileName), 2, MaxInt));
  for I := 0 to High(Mimes) do
    if Mimes[I].E = E then Exit(Mimes[I].M);
  Result := 'application/octet-stream';
end;

function SniffMime(const Content: string): string;

  function At(P: Integer; const Sig: string): Boolean;
  begin
    Result := (Length(Content) >= P + Length(Sig) - 1) and CompareMem(@Content[P], @Sig[1], Length(Sig));
  end;

begin
  Result := '';
  if Length(Content) < 4 then Exit;
  if At(1, #$FF#$D8#$FF) then Result := 'image/jpeg'
  else if At(1, #$89'PNG'#13#10#26#10) then Result := 'image/png'
  else if At(1, 'GIF87a') or At(1, 'GIF89a') then Result := 'image/gif'
  else if At(1, 'RIFF') and At(9, 'WEBP') then Result := 'image/webp'
  else if At(1, 'RIFF') and At(9, 'WAVE') then Result := 'audio/wav'
  else if At(1, 'RIFF') and At(9, 'AVI ') then Result := 'video/x-msvideo'
  else if At(5, 'ftypavif') then Result := 'image/avif'
  else if At(5, 'ftyphei') or At(5, 'ftypmif1') then Result := 'image/heic'
  else if At(5, 'ftypqt') then Result := 'video/quicktime'
  else if At(5, 'ftypM4A') then Result := 'audio/mp4'
  else if At(5, 'ftyp') then Result := 'video/mp4'
  else if At(1, #$1A#$45#$DF#$A3) then Result := 'video/webm'
  else if At(1, 'BM') and (Length(Content) > 26) and At(7, #0#0#0#0) then Result := 'image/bmp'
  else if At(1, 'II*'#0) or At(1, 'MM'#0'*') then Result := 'image/tiff'
  else if At(1, #0#0#1#0) then Result := 'image/x-icon'
  else if At(1, '%PDF-') then Result := 'application/pdf'
  else if At(1, 'PK'#3#4) or At(1, 'PK'#5#6) then Result := 'application/zip'
  else if At(1, #$1F#$8B) then Result := 'application/gzip'
  else if At(1, 'Rar!'#26#7) then Result := 'application/vnd.rar'
  else if At(1, '7z'#$BC#$AF#$27#$1C) then Result := 'application/x-7z-compressed'
  else if At(1, 'ID3') or At(1, #$FF#$FB) or At(1, #$FF#$F3) then Result := 'audio/mpeg'
  else if At(1, 'OggS') then Result := 'audio/ogg'
  else if At(1, #$D0#$CF#$11#$E0#$A1#$B1#$1A#$E1) then Result := 'application/msword';
end;

function SafeExtension(const Content, ClientName: string): string;
const
  { inside a valid zip }
  ZipKinds: array[0..4] of string = ('docx', 'xlsx', 'pptx', 'odt', 'ods');
  { harmless text: html, svg, js, scripts and the like become txt }
  TextKinds: array[0..6] of string = ('txt', 'csv', 'json', 'xml', 'md', 'log', 'ofx');
var
  M, E, S: string;
  I: Integer;
begin
  E := LowerCase(System.Copy(ExtractFileExt(ClientName), 2, MaxInt));
  M := SniffMime(Content);
  if M = 'application/zip' then
  begin
    for S in ZipKinds do
      if S = E then Exit(E);
    Exit('zip');
  end;
  if (M = 'application/msword') and (E = 'xls') then Exit('xls');
  if M <> '' then
  begin
    for I := 0 to High(Mimes) do
      if Mimes[I].M = M then Exit(Mimes[I].E);
    Exit('');
  end;
  if Pos(#0, Content) > 0 then Exit('');
  for S in TextKinds do
    if S = E then Exit(E);
  Result := 'txt';
end;

{ ---------- TDisk ---------- }

constructor TDisk.Create(const AName: string; const Settings: TDiskConfig);
begin
  FName := AName;
  FConfig := Settings;
  if FConfig.Visibility = '' then FConfig.Visibility := 'private';
  if (FConfig.Visibility <> 'private') and (FConfig.Visibility <> 'public') then
    raise EStorage.Create('Invalid visibility on disk ' + AName);
  while (FConfig.Url <> '') and (FConfig.Url[Length(FConfig.Url)] = '/') do SetLength(FConfig.Url, Length(FConfig.Url) - 1);
end;

class function TDisk.Normalize(const FileName: string; AllowEmpty: Boolean): string;
var
  I, Start: Integer;
  Part: string;
begin
  Result := '';
  if Length(FileName) > 1024 then raise EStoragePath.Create('Path too long');
  for I := 1 to Length(FileName) do
    if FileName[I] in [#0..#31, #127, '\'] then raise EStoragePath.Create('Forbidden character in the path');
  Start := 1;
  for I := 1 to Length(FileName) + 1 do
    if (I > Length(FileName)) or (FileName[I] = '/') then
    begin
      Part := System.Copy(FileName, Start, I - Start);
      Start := I + 1;
      if (Part = '') or (Part = '.') then Continue;
      if Part = '..' then raise EStoragePath.Create('Path outside the disk');
      if Length(Part) > 255 then raise EStoragePath.Create('Name too long');
      if Str.EndsWith(Part, TmpSuffix) then raise EStoragePath.Create('Reserved name');
      if Result <> '' then Result := Result + '/';
      Result := Result + Part;
    end;
  if (Result = '') and not AllowEmpty then raise EStoragePath.Create('Empty path');
end;

procedure TDisk.Writable;
begin
  if FConfig.ReadOnly then raise EStorage.Create('Disk ' + FName + ' is read-only');
end;

{ False for the caller, or an exception if the disk is configured that way. An invalid path always raises }
function TDisk.Failed(E: Exception): Boolean;
begin
  if (E is EStoragePath) or FConfig.ReadOnly then Exit(True);
  Result := FConfig.Throw;
end;

procedure CheckVisibility(const V: string);
begin
  if (V <> '') and (V <> 'public') and (V <> 'private') then raise EStorage.Create('Invalid visibility: use public or private');
end;

function TDisk.Put(const FileName, Content, Visibility: string): Boolean;
var
  V, M: string;
begin
  CheckVisibility(Visibility);
  V := Visibility;
  try
    Writable;
    M := MimeOfName(FileName);
    if M = 'application/octet-stream' then
    begin
      M := SniffMime(Content);
      if M = '' then M := 'application/octet-stream';
    end;
    DoPut(Normalize(FileName), Content, M, V);
    Result := True;
  except
    on E: EStorage do
    begin
      if Failed(E) then raise;
      Result := False;
    end;
  end;
end;

function TDisk.TryGet(const FileName: string; out Content: string): Boolean;
begin
  Content := '';
  Result := DoGet(Normalize(FileName), Content);
end;

function TDisk.Get(const FileName: string): string;
begin
  if not TryGet(FileName, Result) and FConfig.Throw then raise EStorage.Create('File not found: ' + FileName);
end;

function TDisk.Json(const FileName: string): TJson;
var
  S: string;
begin
  Result := nil;
  if TryGet(FileName, S) then
    try
      Result := ParseJson(S);
    except
      on EJson do Result := nil;
    end;
end;

function TDisk.Exists(const FileName: string): Boolean;
begin
  Result := DoExists(Normalize(FileName));
end;

function TDisk.Missing(const FileName: string): Boolean;
begin
  Result := not Exists(FileName);
end;

function TDisk.Delete(const FileName: string): Boolean;
begin
  try
    Writable;
    DoDelete(Normalize(FileName));
    Result := True;
  except
    on E: EStorage do
    begin
      if Failed(E) then raise;
      Result := False;
    end;
  end;
end;

function TDisk.Delete(const Paths: array of string): Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to High(Paths) do
    if not Delete(Paths[I]) then Result := False;
end;

function TDisk.Copy(const Source, Target: string): Boolean;
begin
  try
    Writable;
    DoCopy(Normalize(Source), Normalize(Target));
    Result := True;
  except
    on E: EStorage do
    begin
      if Failed(E) then raise;
      Result := False;
    end;
  end;
end;

procedure TDisk.DoMove(const A, B: string);
begin
  if A = B then Exit;
  DoCopy(A, B);
  DoDelete(A);
end;

function TDisk.Move(const Source, Target: string): Boolean;
begin
  try
    Writable;
    DoMove(Normalize(Source), Normalize(Target));
    Result := True;
  except
    on E: EStorage do
    begin
      if Failed(E) then raise;
      Result := False;
    end;
  end;
end;

procedure TDisk.DoAppend(const P, Content: string);
var
  Old: string;
begin
  DoGet(P, Old);
  DoPut(P, Old + Content, MimeOfName(P), '');
end;

function TDisk.Append(const FileName, Data, Separator: string): Boolean;
var
  P: string;
begin
  try
    Writable;
    P := Normalize(FileName);
    if DoExists(P) then DoAppend(P, Separator + Data) else DoPut(P, Data, MimeOfName(P), '');
    Result := True;
  except
    on E: EStorage do
    begin
      if Failed(E) then raise;
      Result := False;
    end;
  end;
end;

function TDisk.Prepend(const FileName, Data, Separator: string): Boolean;
var
  Old: string;
begin
  if TryGet(FileName, Old) then Result := Put(FileName, Data + Separator + Old) else Result := Put(FileName, Data);
end;

function TDisk.Size(const FileName: string): Int64;
var
  M: Int64;
begin
  DoStat(Normalize(FileName), Result, M);
end;

function TDisk.LastModified(const FileName: string): Int64;
var
  S: Int64;
begin
  DoStat(Normalize(FileName), S, Result);
end;

function TDisk.MimeType(const FileName: string): string;
var
  S: string;
begin
  if not TryGet(FileName, S) then raise EStorage.Create('File not found: ' + FileName);
  Result := SniffMime(S);
  { a zip may be docx, xlsx...: the name breaks the tie }
  if (Result = '') or (Result = 'application/zip') or (Result = 'application/msword') then
    if (Result = '') or (MimeOfName(FileName) <> 'application/octet-stream') then Result := MimeOfName(FileName);
end;

function TDisk.Checksum(const FileName, Algo: string): string;
var
  S: string;
begin
  if not TryGet(FileName, S) then raise EStorage.Create('File not found: ' + FileName);
  case LowerCase(Algo) of
    'md5': Result := Md5(S);
    'sha1': Result := Sha1(S);
    'sha256': Result := Sha256(S);
  else
    raise EStorage.Create('Unsupported checksum: ' + Algo);
  end;
end;

function ListOf(D: TDisk; const Directory: string; Deep, Dirs: Boolean): TStringArray;
var
  L: TStringList;
  I: Integer;
begin
  L := TStringList.Create;
  try
    D.DoList(TDisk.Normalize(Directory, True), Deep, Dirs, L);
    L.Sort;
    Result := nil;
    SetLength(Result, L.Count);
    for I := 0 to L.Count - 1 do Result[I] := L[I];
  finally
    L.Free;
  end;
end;

function TDisk.Files(const Directory: string): TStringArray;
begin
  Result := ListOf(Self, Directory, False, False);
end;

function TDisk.AllFiles(const Directory: string): TStringArray;
begin
  Result := ListOf(Self, Directory, True, False);
end;

function TDisk.Directories(const Directory: string): TStringArray;
begin
  Result := ListOf(Self, Directory, False, True);
end;

function TDisk.AllDirectories(const Directory: string): TStringArray;
begin
  Result := ListOf(Self, Directory, True, True);
end;

function TDisk.MakeDirectory(const FileName: string): Boolean;
begin
  try
    Writable;
    DoMakeDir(Normalize(FileName));
    Result := True;
  except
    on E: EStorage do
    begin
      if Failed(E) then raise;
      Result := False;
    end;
  end;
end;

function TDisk.DeleteDirectory(const FileName: string): Boolean;
begin
  try
    Writable;
    { empty would delete the whole disk: Normalize rejects it }
    DoDeleteDir(Normalize(FileName));
    Result := True;
  except
    on E: EStorage do
    begin
      if Failed(E) then raise;
      Result := False;
    end;
  end;
end;

function TDisk.PutFileAs(const Directory: string; Upload: TUploadedFile; const SaveAs, Visibility: string): string;
begin
  if Pos('/', SaveAs) > 0 then raise EStoragePath.Create('The file name cannot contain /');
  Result := Normalize(Directory + '/' + SaveAs);
  if not Put(Result, Upload.Content, Visibility) then Result := '';
end;

function TDisk.PutFile(const Directory: string; Upload: TUploadedFile; const Visibility: string): string;
var
  Ext: string;
begin
  Ext := SafeExtension(Upload.Content, Upload.ClientName);
  if Ext <> '' then Ext := '.' + Ext;
  Result := PutFileAs(Directory, Upload, Str.Random(40) + Ext, Visibility);
end;

function TDisk.SetVisibility(const FileName, Visibility: string): Boolean;
begin
  if Visibility = '' then raise EStorage.Create('Provide public or private');
  CheckVisibility(Visibility);
  try
    Writable;
    DoSetVisibility(Normalize(FileName), Visibility);
    Result := True;
  except
    on E: EStorage do
    begin
      if Failed(E) then raise;
      Result := False;
    end;
  end;
end;

function EncodePath(const P: string): string;
var
  Part: string;
begin
  Result := '';
  for Part in P.Split(['/']) do Result := Result + '/' + UrlEncode(Part);
end;

function TDisk.Url(const FileName: string): string;
begin
  if FConfig.Url = '' then raise EStorage.Create('Disk ' + FName + ' has no public URL');
  Result := FConfig.Url + EncodePath(Normalize(FileName));
end;

function TDisk.TemporaryUrl(const FileName: string; const Expires: Carbon): string;
begin
  Result := TemporaryUrl(FileName, Expires, []);
end;

function TDisk.Disk(const DiskName: string): TDisk;
var
  I: Integer;
begin
  for I := 0 to High(Disks) do
    if Disks[I].Name = DiskName then Exit(Disks[I].Disk);
  raise EStorage.Create('Disk not configured: ' + DiskName);
end;

procedure Replace(const Name: string; D: TDisk; IsFake: Boolean);
var
  I: Integer;
begin
  for I := 0 to High(Disks) do
    if Disks[I].Name = Name then
    begin
      { the caller may be the replaced disk itself: only frees at the end (or in Unfake) }
      if IsFake and not Disks[I].Fake then Disks[I].Real := Disks[I].Disk
      else
      begin
        SetLength(Retired, Length(Retired) + 1);
        Retired[High(Retired)] := Disks[I];
        if IsFake then Retired[High(Retired)].Real := nil else Disks[I].Real := nil;
      end;
      if Default_ = Disks[I].Disk then Default_ := D;
      Disks[I].Disk := D;
      Disks[I].Fake := IsFake;
      Exit;
    end;
  SetLength(Disks, Length(Disks) + 1);
  Disks[High(Disks)].Name := Name;
  Disks[High(Disks)].Disk := D;
  Disks[High(Disks)].Fake := IsFake;
end;

procedure TDisk.AddDisk(const DiskName: string; const Settings: TDiskConfig);
begin
  case Settings.Driver of
    'local': Replace(DiskName, TLocalDisk.Create(DiskName, Settings), False);
    's3':
      begin
        if S3DiskClass = nil then raise EStorage.Create('s3 disk: add Clermont.Storage.S3 to the uses clause of the program');
        Replace(DiskName, S3DiskClass.Create(DiskName, Settings), False);
      end;
  else
    raise EStorage.Create('Unknown disk driver: ' + Settings.Driver);
  end;
end;

procedure TDisk.SetDefault(const DiskName: string);
begin
  Default_ := Disk(DiskName);
end;

procedure TDisk.ConfigureFromEnv;
var
  C: TDiskConfig;
  Base, App: string;
begin
  Base := EnvStr('STORAGE_PATH', 'storage');
  App := EnvStr('APP_URL', 'http://localhost');
  while (App <> '') and (App[Length(App)] = '/') do SetLength(App, Length(App) - 1);
  C := DefaultDiskConfig('local');
  C.Root := Base + '/app/private';
  C.Url := App + '/storage';
  AddDisk('local', C);
  C := DefaultDiskConfig('local');
  C.Root := Base + '/app/public';
  C.Url := App + '/storage';
  C.Visibility := 'public';
  AddDisk('public', C);
  if EnvStr('AWS_BUCKET') <> '' then
  begin
    C := DefaultDiskConfig('s3');
    C.Key := EnvStr('AWS_ACCESS_KEY_ID');
    C.Secret := EnvStr('AWS_SECRET_ACCESS_KEY');
    C.Token := EnvStr('AWS_SESSION_TOKEN');
    C.Region := EnvStr('AWS_DEFAULT_REGION', 'us-east-1');
    C.Bucket := EnvStr('AWS_BUCKET');
    C.Url := EnvStr('AWS_URL');
    C.Endpoint := EnvStr('AWS_ENDPOINT');
    C.PathStyle := EnvBool('AWS_USE_PATH_STYLE_ENDPOINT', False);
    AddDisk('s3', C);
  end;
  SetDefault(EnvStr('FILESYSTEM_DISK', 'local'));
end;

function TDisk.Fake(const DiskName: string): TDisk;
var
  C: TDiskConfig;
  N: string;
begin
  N := DiskName;
  if N = '' then N := Default_.FName;
  C := DefaultDiskConfig('local');
  C.Root := GetTempDir + 'fw-storage-fake-' + Str.Random(16);
  C.Url := 'http://localhost/storage';
  Result := TLocalDisk.Create(N, C);
  Replace(N, Result, True);
end;

procedure DropDisk(var E: TDiskEntry);
begin
  if E.Fake then TLocalDisk(E.Disk).RemoveTree(TLocalDisk(E.Disk).FConfig.Root);
  E.Disk.Free;
  E.Real.Free;
end;

procedure TDisk.Unfake;
var
  I: Integer;
  E: TDiskEntry;
begin
  { nothing here uses Self, which may be one of the fakes }
  for I := High(Disks) downto 0 do
  begin
    if not Disks[I].Fake then Continue;
    E := Disks[I];
    E.Real := nil;
    if Default_ = E.Disk then Default_ := Disks[I].Real;
    Disks[I].Disk := Disks[I].Real;
    Disks[I].Real := nil;
    Disks[I].Fake := False;
    if Disks[I].Disk = nil then System.Delete(Disks, I, 1);
    DropDisk(E);
  end;
  for I := High(Retired) downto 0 do
    if Retired[I].Fake and (Retired[I].Real = nil) then
    begin
      DropDisk(Retired[I]);
      System.Delete(Retired, I, 1);
    end;
end;

procedure TDisk.AssertExists(const FileName: string);
begin
  if Missing(FileName) then raise EAssertionFailed.Create('The file should exist: ' + FileName);
end;

procedure TDisk.AssertMissing(const FileName: string);
begin
  if Exists(FileName) then raise EAssertionFailed.Create('The file should not exist: ' + FileName);
end;

{ ---------- TLocalDisk ---------- }

constructor TLocalDisk.Create(const AName: string; const Settings: TDiskConfig);
begin
  inherited Create(AName, Settings);
  if Settings.Root = '' then raise EStorage.Create('Disk without a root folder: ' + AName);
  { the root may be a link (deploys with releases); below it, no }
  FConfig.Root := ExcludeTrailingPathDelimiter(ExpandFileName(Settings.Root));
end;

procedure IoError(const What, P: string);
begin
  raise EStorage.Create(What + ' ' + P + ' (error ' + IntToStr(fpGetErrno) + ': ' + SysErrorMessage(fpGetErrno) + ')');
end;

{ full path, rejecting links at any level }
function TLocalDisk.Full(const P: string): string;
var
  I: Integer;
  S: TStat;
  Part: string;
begin
  Result := FConfig.Root;
  if P = '' then Exit;
  Result := Result + '/' + P;
  for I := Length(FConfig.Root) + 2 to Length(Result) + 1 do
    if (I > Length(Result)) or (Result[I] = '/') then
    begin
      Part := System.Copy(Result, 1, I - 1);
      if fpLStat(Part, S) <> 0 then Exit; { nothing exists from here on }
      if fpS_ISLNK(S.st_mode) then raise EStoragePath.Create('The path goes through a link: ' + P);
    end;
end;

procedure TLocalDisk.NeedDir(const Dir: string);
var
  I, Mode: Integer;
  S: TStat;
  Part: string;
begin
  if fpStat(Dir, S) = 0 then
  begin
    if not fpS_ISDIR(S.st_mode) then raise EStorage.Create('Not a folder: ' + Dir);
    Exit;
  end;
  if FConfig.Visibility = 'public' then Mode := &755 else Mode := &700;
  for I := 2 to Length(Dir) + 1 do
    if (I > Length(Dir)) or (Dir[I] = '/') then
    begin
      Part := System.Copy(Dir, 1, I - 1);
      if fpStat(Part, S) = 0 then Continue;
      if (fpMkDir(Part, Mode) <> 0) and (fpGetErrno <> ESysEEXIST) then IoError('Could not create the folder', Part);
    end;
end;

procedure WriteAll(H: THandle; P: PChar; Len: SizeInt; const Name: string);
var
  N: TSSize;
begin
  while Len > 0 do
  begin
    N := fpWrite(H, P^, Len);
    if N < 0 then
    begin
      if fpGetErrno = ESysEINTR then Continue;
      IoError('Failed to write', Name);
    end;
    Inc(P, N);
    Dec(Len, N);
  end;
end;

{ writes to a temporary file in the same folder and renames it to the final name }
procedure TLocalDisk.WriteNew(const Target, Content, CopyFrom: string; Mode: Integer);
var
  Tmp, Dir: string;
  H, Src: THandle;
  Buf: array of Byte;
  N: TSSize;
  Good: Boolean;
begin
  Dir := ExtractFileDir(Target);
  NeedDir(Dir);
  Tmp := Dir + '/.' + Str.Random(20) + TmpSuffix;
  Src := THandle(-1);
  if CopyFrom <> '' then
  begin
    Src := fpOpen(CopyFrom, O_RDONLY or O_CLOEXEC or O_NOFOLLOW);
    if Src < 0 then IoError('Failed to open', CopyFrom);
  end;
  Good := False;
  H := fpOpen(Tmp, O_WRONLY or O_CREAT or O_EXCL or O_CLOEXEC or O_NOFOLLOW, Mode);
  try
    if H < 0 then IoError('Failed to create a file in', Dir);
    try
      if Src >= 0 then
      begin
        SetLength(Buf, 256 * 1024);
        repeat
          N := fpRead(Src, Buf[0], Length(Buf));
          if (N < 0) and (fpGetErrno = ESysEINTR) then Continue;
          if N < 0 then IoError('Failed to read', CopyFrom);
          WriteAll(H, @Buf[0], N, Target);
        until N = 0;
      end
      else
        WriteAll(H, PChar(Content), Length(Content), Target);
      { the umask may have removed permissions }
      fpChmod(Tmp, Mode);
    finally
      if fpClose(H) <> 0 then IoError('Failed to write', Target);
    end;
    if fpRename(Tmp, Target) <> 0 then IoError('Failed to write', Target);
    Good := True;
  finally
    if Src >= 0 then fpClose(Src);
    if not Good and (H >= 0) then fpUnlink(Tmp);
  end;
end;

function ModeOf(const Visibility: string): Integer;
begin
  if Visibility = 'public' then Result := &644 else Result := &600;
end;

procedure TLocalDisk.DoPut(const P, Content, Mime, Visibility: string);
var
  F: string;
  S: TStat;
  Mode: Integer;
begin
  F := Full(P);
  Mode := ModeOf(FConfig.Visibility);
  if Visibility <> '' then Mode := ModeOf(Visibility)
  else if fpStat(F, S) = 0 then Mode := S.st_mode and &777; { overwriting does not change the visibility }
  WriteNew(F, Content, '', Mode);
end;

function TLocalDisk.DoGet(const P: string; out Content: string): Boolean;
var
  H: THandle;
  S: TStat;
  Got, N: Int64;
begin
  Content := '';
  H := fpOpen(Full(P), O_RDONLY or O_CLOEXEC or O_NOFOLLOW);
  if H < 0 then
  begin
    if (fpGetErrno = ESysENOENT) or (fpGetErrno = ESysENOTDIR) then Exit(False);
    IoError('Failed to open', P);
  end;
  try
    if (fpFStat(H, S) <> 0) or not fpS_ISREG(S.st_mode) then Exit(False);
    SetLength(Content, S.st_size);
    Got := 0;
    while Got < S.st_size do
    begin
      N := fpRead(H, Content[Got + 1], S.st_size - Got);
      if (N < 0) and (fpGetErrno = ESysEINTR) then Continue;
      if N < 0 then IoError('Failed to read', P);
      if N = 0 then Break;
      Inc(Got, N);
    end;
    SetLength(Content, Got);
  finally
    fpClose(H);
  end;
  Result := True;
end;

function TLocalDisk.DoExists(const P: string): Boolean;
var
  S: TStat;
begin
  Result := fpStat(Full(P), S) = 0;
end;

procedure TLocalDisk.DoDelete(const P: string);
var
  F: string;
begin
  F := Full(P);
  if (fpUnlink(F) <> 0) and (fpGetErrno <> ESysENOENT) then IoError('Failed to delete', P);
end;

procedure TLocalDisk.DoCopy(const A, B: string);
var
  S: TStat;
begin
  if (fpStat(Full(A), S) <> 0) or not fpS_ISREG(S.st_mode) then raise EStorage.Create('File not found: ' + A);
  WriteNew(Full(B), '', Full(A), S.st_mode and &777);
end;

procedure TLocalDisk.DoMove(const A, B: string);
var
  S: TStat;
  F: string;
begin
  F := Full(B);
  if fpStat(Full(A), S) <> 0 then raise EStorage.Create('File not found: ' + A);
  NeedDir(ExtractFileDir(F));
  if fpRename(Full(A), F) <> 0 then IoError('Failed to move', A);
end;

procedure TLocalDisk.DoAppend(const P, Content: string);
var
  H: THandle;
begin
  { O_APPEND with a single write: several threads append without mixing their data }
  H := fpOpen(Full(P), O_WRONLY or O_APPEND or O_CLOEXEC or O_NOFOLLOW);
  if H < 0 then IoError('Failed to open', P);
  try
    WriteAll(H, PChar(Content), Length(Content), P);
  finally
    fpClose(H);
  end;
end;

procedure TLocalDisk.DoStat(const P: string; out Bytes, Modified: Int64);
var
  S: TStat;
begin
  if fpStat(Full(P), S) <> 0 then raise EStorage.Create('File not found: ' + P);
  Bytes := S.st_size;
  Modified := S.st_mtime;
end;

procedure TLocalDisk.DoList(const P: string; Deep, Dirs: Boolean; L: TStringList);
var
  D: pDir;
  E: pDirent;
  Base, Item, Rel: string;
  S: TStat;
begin
  Base := Full(P);
  D := fpOpenDir(Base);
  if D = nil then Exit;
  try
    repeat
      E := fpReadDir(D^);
      if E = nil then Break;
      Item := PChar(@E^.d_name);
      if (Item = '.') or (Item = '..') or Str.EndsWith(Item, TmpSuffix) then Continue;
      if fpLStat(Base + '/' + Item, S) <> 0 then Continue;
      if P = '' then Rel := Item else Rel := P + '/' + Item;
      if fpS_ISDIR(S.st_mode) then
      begin
        if Dirs then L.Add(Rel);
        if Deep then DoList(Rel, True, Dirs, L);
      end
      else if fpS_ISREG(S.st_mode) and not Dirs then L.Add(Rel);
    until False;
  finally
    fpCloseDir(D^);
  end;
end;

procedure TLocalDisk.DoMakeDir(const P: string);
begin
  NeedDir(Full(P));
end;

{ links are deleted, never followed }
procedure TLocalDisk.RemoveTree(const Dir: string);
var
  D: pDir;
  E: pDirent;
  Item: string;
  S: TStat;
begin
  D := fpOpenDir(Dir);
  if D = nil then Exit;
  try
    repeat
      E := fpReadDir(D^);
      if E = nil then Break;
      Item := PChar(@E^.d_name);
      if (Item = '.') or (Item = '..') then Continue;
      if fpLStat(Dir + '/' + Item, S) <> 0 then Continue;
      if fpS_ISDIR(S.st_mode) then RemoveTree(Dir + '/' + Item)
      else fpUnlink(Dir + '/' + Item);
    until False;
  finally
    fpCloseDir(D^);
  end;
  fpRmDir(Dir);
end;

procedure TLocalDisk.DoDeleteDir(const P: string);
var
  F: string;
  S: TStat;
begin
  F := Full(P);
  if fpLStat(F, S) <> 0 then raise EStorage.Create('Folder not found: ' + P);
  if not fpS_ISDIR(S.st_mode) then raise EStorage.Create('Not a folder: ' + P);
  RemoveTree(F);
  if fpLStat(F, S) = 0 then raise EStorage.Create('Could not delete the whole folder ' + P);
end;

procedure TLocalDisk.DoSetVisibility(const P, Visibility: string);
begin
  if fpChmod(Full(P), ModeOf(Visibility)) <> 0 then IoError('Failed to change the permissions of', P);
end;

function TLocalDisk.GetVisibility(const FileName: string): string;
var
  S: TStat;
begin
  if fpStat(Full(Normalize(FileName)), S) <> 0 then raise EStorage.Create('File not found: ' + FileName);
  if S.st_mode and &004 <> 0 then Result := 'public' else Result := 'private';
end;

function TLocalDisk.Path(const FileName: string): string;
begin
  Result := Full(Normalize(FileName, True));
end;

function SignData(const Disk, P: string; Expires: Int64): string;
begin
  Result := 'storage'#10 + Disk + #10 + P + #10 + IntToStr(Expires);
end;

function TLocalDisk.TemporaryUrl(const FileName: string; const Expires: Carbon; const Options: array of string): string;
var
  T: Int64;
begin
  T := Expires.Timestamp;
  Result := Url(FileName) + '?expires=' + IntToStr(T) + '&signature=' + Crypt.Sign(SignData(FName, Normalize(FileName), T));
end;

function TLocalDisk.CheckTemporaryUrl(const FileName: string; Expires: Int64; const Signature: string): Boolean;
begin
  Result := Crypt.CheckSignature(SignData(FName, Normalize(FileName), Expires), Signature) and (Expires > ClockMs div 1000);
end;

procedure FreeDisks;
var
  I: Integer;
begin
  for I := 0 to High(Disks) do DropDisk(Disks[I]);
  for I := 0 to High(Retired) do DropDisk(Retired[I]);
  Disks := nil;
  Retired := nil;
  Default_ := nil;
end;

procedure Boot;
var
  C: TDiskConfig;
begin
  C := DefaultDiskConfig('local');
  C.Root := 'storage/app/private';
  C.Url := 'http://localhost/storage';
  Default_ := TLocalDisk.Create('local', C);
  Replace('local', Default_, False);
end;

initialization
  Boot;

finalization
  FreeDisks;

end.
