{ Files: Storage.Put('a.txt', Text); Storage.Disk('s3').Get(...)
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
    { with Piece already normalized }
    procedure DoPut(const Piece, Content, Mime, Visibility: string); virtual; abstract;
    function DoGet(const Piece: string; out Content: string): Boolean; virtual; abstract;
    function DoExists(const Piece: string): Boolean; virtual; abstract;
    { True if it was deleted or did not exist }
    procedure DoDelete(const Piece: string); virtual; abstract;
    procedure DoCopy(const Source, Target: string); virtual; abstract;
    procedure DoMove(const Source, Target: string); virtual;
    procedure DoAppend(const Piece, Content: string); virtual;
    procedure DoStat(const Piece: string; out Bytes, Modified: Int64); virtual; abstract;
    procedure DoList(const Piece: string; Deep, Dirs: Boolean; Lines: TStringList); virtual; abstract;
    procedure DoMakeDir(const Piece: string); virtual; abstract;
    procedure DoDeleteDir(const Piece: string); virtual; abstract;
    procedure DoSetVisibility(const Piece, Visibility: string); virtual; abstract;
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
    function Full(const Piece: string): string;
    procedure WriteNew(const Target, Content: string; const CopyFrom: string; Mode: Integer);
    procedure NeedDir(const Dir: string);
    procedure RemoveTree(const Dir: string);
  protected
    procedure DoPut(const Piece, Content, Mime, Visibility: string); override;
    function DoGet(const Piece: string; out Content: string): Boolean; override;
    function DoExists(const Piece: string): Boolean; override;
    procedure DoDelete(const Piece: string); override;
    procedure DoCopy(const Source, Target: string); override;
    procedure DoMove(const Source, Target: string); override;
    procedure DoAppend(const Piece, Content: string); override;
    procedure DoStat(const Piece: string; out Bytes, Modified: Int64); override;
    procedure DoList(const Piece: string; Deep, Dirs: Boolean; Lines: TStringList); override;
    procedure DoMakeDir(const Piece: string); override;
    procedure DoDeleteDir(const Piece: string); override;
    procedure DoSetVisibility(const Piece, Visibility: string); override;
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
  TMimePair = record Extension, MimeType: string; end;

const
  Mimes: array[0..44] of TMimePair = (
    (Extension: 'jpg'; MimeType: 'image/jpeg'), (Extension: 'jpeg'; MimeType: 'image/jpeg'), (Extension: 'png'; MimeType: 'image/png'), (Extension: 'gif'; MimeType: 'image/gif'),
    (Extension: 'webp'; MimeType: 'image/webp'), (Extension: 'avif'; MimeType: 'image/avif'), (Extension: 'heic'; MimeType: 'image/heic'), (Extension: 'bmp'; MimeType: 'image/bmp'),
    (Extension: 'tiff'; MimeType: 'image/tiff'), (Extension: 'ico'; MimeType: 'image/x-icon'), (Extension: 'svg'; MimeType: 'image/svg+xml'), (Extension: 'pdf'; MimeType: 'application/pdf'),
    (Extension: 'zip'; MimeType: 'application/zip'), (Extension: 'gz'; MimeType: 'application/gzip'), (Extension: 'rar'; MimeType: 'application/vnd.rar'),
    (Extension: '7z'; MimeType: 'application/x-7z-compressed'), (Extension: 'tar'; MimeType: 'application/x-tar'), (Extension: 'json'; MimeType: 'application/json'),
    (Extension: 'xml'; MimeType: 'application/xml'), (Extension: 'txt'; MimeType: 'text/plain'), (Extension: 'log'; MimeType: 'text/plain'), (Extension: 'md'; MimeType: 'text/markdown'),
    (Extension: 'csv'; MimeType: 'text/csv'), (Extension: 'html'; MimeType: 'text/html'), (Extension: 'htm'; MimeType: 'text/html'), (Extension: 'css'; MimeType: 'text/css'),
    (Extension: 'js'; MimeType: 'text/javascript'), (Extension: 'mp3'; MimeType: 'audio/mpeg'), (Extension: 'ogg'; MimeType: 'audio/ogg'), (Extension: 'wav'; MimeType: 'audio/wav'),
    (Extension: 'm4a'; MimeType: 'audio/mp4'), (Extension: 'mp4'; MimeType: 'video/mp4'), (Extension: 'webm'; MimeType: 'video/webm'), (Extension: 'mov'; MimeType: 'video/quicktime'),
    (Extension: 'avi'; MimeType: 'video/x-msvideo'), (Extension: 'doc'; MimeType: 'application/msword'), (Extension: 'xls'; MimeType: 'application/vnd.ms-excel'),
    (Extension: 'docx'; MimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
    (Extension: 'xlsx'; MimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
    (Extension: 'pptx'; MimeType: 'application/vnd.openxmlformats-officedocument.presentationml.presentation'),
    (Extension: 'odt'; MimeType: 'application/vnd.oasis.opendocument.text'), (Extension: 'ods'; MimeType: 'application/vnd.oasis.opendocument.spreadsheet'),
    (Extension: 'pfx'; MimeType: 'application/x-pkcs12'), (Extension: 'p12'; MimeType: 'application/x-pkcs12'), (Extension: 'ofx'; MimeType: 'application/x-ofx'));

function MimeOfName(const FileName: string): string;
var
  Text: string;
  I: Integer;
begin
  Text := LowerCase(System.Copy(ExtractFileExt(FileName), 2, MaxInt));
  for I := 0 to High(Mimes) do
    if Mimes[I].Extension = Text then Exit(Mimes[I].MimeType);
  Result := 'application/octet-stream';
end;

function SniffMime(const Content: string): string;

  function At(Position: Integer; const Sig: string): Boolean;
  begin
    Result := (Length(Content) >= Position + Length(Sig) - 1) and CompareMem(@Content[Position], @Sig[1], Length(Sig));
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
  Text, Other, ZipKind: string;
  I: Integer;
begin
  Other := LowerCase(System.Copy(ExtractFileExt(ClientName), 2, MaxInt));
  Text := SniffMime(Content);
  if Text = 'application/zip' then
  begin
    for ZipKind in ZipKinds do
      if ZipKind = Other then Exit(Other);
    Exit('zip');
  end;
  if (Text = 'application/msword') and (Other = 'xls') then Exit('xls');
  if Text <> '' then
  begin
    for I := 0 to High(Mimes) do
      if Mimes[I].MimeType = Text then Exit(Mimes[I].Extension);
    Exit('');
  end;
  if Pos(#0, Content) > 0 then Exit('');
  for ZipKind in TextKinds do
    if ZipKind = Other then Exit(Other);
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

procedure CheckVisibility(const Value: string);
begin
  if (Value <> '') and (Value <> 'public') and (Value <> 'private') then raise EStorage.Create('Invalid visibility: use public or private');
end;

function TDisk.Put(const FileName, Content, Visibility: string): Boolean;
var
  Value, Text: string;
begin
  CheckVisibility(Visibility);
  Value := Visibility;
  try
    Writable;
    Text := MimeOfName(FileName);
    if Text = 'application/octet-stream' then
    begin
      Text := SniffMime(Content);
      if Text = '' then Text := 'application/octet-stream';
    end;
    DoPut(Normalize(FileName), Content, Text, Value);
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
  Text: string;
begin
  Result := nil;
  if TryGet(FileName, Text) then
    try
      Result := ParseJson(Text);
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

procedure TDisk.DoMove(const Source, Target: string);
begin
  if Source = Target then Exit;
  DoCopy(Source, Target);
  DoDelete(Source);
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

procedure TDisk.DoAppend(const Piece, Content: string);
var
  Old: string;
begin
  DoGet(Piece, Old);
  DoPut(Piece, Old + Content, MimeOfName(Piece), '');
end;

function TDisk.Append(const FileName, Data, Separator: string): Boolean;
var
  Piece: string;
begin
  try
    Writable;
    Piece := Normalize(FileName);
    if DoExists(Piece) then DoAppend(Piece, Separator + Data) else DoPut(Piece, Data, MimeOfName(Piece), '');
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
  Number: Int64;
begin
  DoStat(Normalize(FileName), Result, Number);
end;

function TDisk.LastModified(const FileName: string): Int64;
var
  Seconds: Int64;
begin
  DoStat(Normalize(FileName), Seconds, Result);
end;

function TDisk.MimeType(const FileName: string): string;
var
  Text: string;
begin
  if not TryGet(FileName, Text) then raise EStorage.Create('File not found: ' + FileName);
  Result := SniffMime(Text);
  { a zip may be docx, xlsx...: the name breaks the tie }
  if (Result = '') or (Result = 'application/zip') or (Result = 'application/msword') then
    if (Result = '') or (MimeOfName(FileName) <> 'application/octet-stream') then Result := MimeOfName(FileName);
end;

function TDisk.Checksum(const FileName, Algo: string): string;
var
  Text: string;
begin
  if not TryGet(FileName, Text) then raise EStorage.Create('File not found: ' + FileName);
  case LowerCase(Algo) of
    'md5': Result := Md5(Text);
    'sha1': Result := Sha1(Text);
    'sha256': Result := Sha256(Text);
  else
    raise EStorage.Create('Unsupported checksum: ' + Algo);
  end;
end;

function ListOf(Disk: TDisk; const Directory: string; Deep, Dirs: Boolean): TStringArray;
var
  Lines: TStringList;
  I: Integer;
begin
  Lines := TStringList.Create;
  try
    Disk.DoList(TDisk.Normalize(Directory, True), Deep, Dirs, Lines);
    Lines.Sort;
    Result := nil;
    SetLength(Result, Lines.Count);
    for I := 0 to Lines.Count - 1 do Result[I] := Lines[I];
  finally
    Lines.Free;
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

function EncodePath(const Path: string): string;
var
  Part: string;
begin
  Result := '';
  for Part in Path.Split(['/']) do Result := Result + '/' + UrlEncode(Part);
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

procedure Replace(const Name: string; Disk: TDisk; IsFake: Boolean);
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
      if Default_ = Disks[I].Disk then Default_ := Disk;
      Disks[I].Disk := Disk;
      Disks[I].Fake := IsFake;
      Exit;
    end;
  SetLength(Disks, Length(Disks) + 1);
  Disks[High(Disks)].Name := Name;
  Disks[High(Disks)].Disk := Disk;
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
  DiskConfig: TDiskConfig;
  Base, App: string;
begin
  Base := EnvStr('STORAGE_PATH', 'storage');
  App := EnvStr('APP_URL', 'http://localhost');
  while (App <> '') and (App[Length(App)] = '/') do SetLength(App, Length(App) - 1);
  DiskConfig := DefaultDiskConfig('local');
  DiskConfig.Root := Base + '/app/private';
  DiskConfig.Url := App + '/storage';
  AddDisk('local', DiskConfig);
  DiskConfig := DefaultDiskConfig('local');
  DiskConfig.Root := Base + '/app/public';
  DiskConfig.Url := App + '/storage';
  DiskConfig.Visibility := 'public';
  AddDisk('public', DiskConfig);
  if EnvStr('AWS_BUCKET') <> '' then
  begin
    DiskConfig := DefaultDiskConfig('s3');
    DiskConfig.Key := EnvStr('AWS_ACCESS_KEY_ID');
    DiskConfig.Secret := EnvStr('AWS_SECRET_ACCESS_KEY');
    DiskConfig.Token := EnvStr('AWS_SESSION_TOKEN');
    DiskConfig.Region := EnvStr('AWS_DEFAULT_REGION', 'us-east-1');
    DiskConfig.Bucket := EnvStr('AWS_BUCKET');
    DiskConfig.Url := EnvStr('AWS_URL');
    DiskConfig.Endpoint := EnvStr('AWS_ENDPOINT');
    DiskConfig.PathStyle := EnvBool('AWS_USE_PATH_STYLE_ENDPOINT', False);
    AddDisk('s3', DiskConfig);
  end;
  SetDefault(EnvStr('FILESYSTEM_DISK', 'local'));
end;

function TDisk.Fake(const DiskName: string): TDisk;
var
  DiskConfig: TDiskConfig;
  Title: string;
begin
  Title := DiskName;
  if Title = '' then Title := Default_.FName;
  DiskConfig := DefaultDiskConfig('local');
  DiskConfig.Root := GetTempDir + 'fw-storage-fake-' + Str.Random(16);
  DiskConfig.Url := 'http://localhost/storage';
  Result := TLocalDisk.Create(Title, DiskConfig);
  Replace(Title, Result, True);
end;

procedure DropDisk(var DiskEntry: TDiskEntry);
begin
  if DiskEntry.Fake then TLocalDisk(DiskEntry.Disk).RemoveTree(TLocalDisk(DiskEntry.Disk).FConfig.Root);
  DiskEntry.Disk.Free;
  DiskEntry.Real.Free;
end;

procedure TDisk.Unfake;
var
  I: Integer;
  DiskEntry: TDiskEntry;
begin
  { nothing here uses Self, which may be one of the fakes }
  for I := High(Disks) downto 0 do
  begin
    if not Disks[I].Fake then Continue;
    DiskEntry := Disks[I];
    DiskEntry.Real := nil;
    if Default_ = DiskEntry.Disk then Default_ := Disks[I].Real;
    Disks[I].Disk := Disks[I].Real;
    Disks[I].Real := nil;
    Disks[I].Fake := False;
    if Disks[I].Disk = nil then System.Delete(Disks, I, 1);
    DropDisk(DiskEntry);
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

procedure IoError(const What, Path: string);
begin
  raise EStorage.Create(What + ' ' + Path + ' (error ' + IntToStr(fpGetErrno) + ': ' + SysErrorMessage(fpGetErrno) + ')');
end;

{ full path, rejecting links at any level }
function TLocalDisk.Full(const Piece: string): string;
var
  I: Integer;
  Info: TStat;
  Part: string;
begin
  Result := FConfig.Root;
  if Piece = '' then Exit;
  Result := Result + '/' + Piece;
  for I := Length(FConfig.Root) + 2 to Length(Result) + 1 do
    if (I > Length(Result)) or (Result[I] = '/') then
    begin
      Part := System.Copy(Result, 1, I - 1);
      if fpLStat(Part, Info) <> 0 then Exit; { nothing exists from here on }
      if fpS_ISLNK(Info.st_mode) then raise EStoragePath.Create('The path goes through a link: ' + Piece);
    end;
end;

procedure TLocalDisk.NeedDir(const Dir: string);
var
  I, Mode: Integer;
  Info: TStat;
  Part: string;
begin
  if fpStat(Dir, Info) = 0 then
  begin
    if not fpS_ISDIR(Info.st_mode) then raise EStorage.Create('Not a folder: ' + Dir);
    Exit;
  end;
  if FConfig.Visibility = 'public' then Mode := &755 else Mode := &700;
  for I := 2 to Length(Dir) + 1 do
    if (I > Length(Dir)) or (Dir[I] = '/') then
    begin
      Part := System.Copy(Dir, 1, I - 1);
      if fpStat(Part, Info) = 0 then Continue;
      if (fpMkDir(Part, Mode) <> 0) and (fpGetErrno <> ESysEEXIST) then IoError('Could not create the folder', Part);
    end;
end;

procedure WriteAll(Handle: THandle; Cursor: PChar; Len: SizeInt; const Name: string);
var
  Written: TSSize;
begin
  while Len > 0 do
  begin
    Written := fpWrite(Handle, Cursor^, Len);
    if Written < 0 then
    begin
      if fpGetErrno = ESysEINTR then Continue;
      IoError('Failed to write', Name);
    end;
    Inc(Cursor, Written);
    Dec(Len, Written);
  end;
end;

{ writes to a temporary file in the same folder and renames it to the final name }
procedure TLocalDisk.WriteNew(const Target, Content, CopyFrom: string; Mode: Integer);
var
  Tmp, Dir: string;
  Handle, Src: THandle;
  Buf: array of Byte;
  Written: TSSize;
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
  Handle := fpOpen(Tmp, O_WRONLY or O_CREAT or O_EXCL or O_CLOEXEC or O_NOFOLLOW, Mode);
  try
    if Handle < 0 then IoError('Failed to create a file in', Dir);
    try
      if Src >= 0 then
      begin
        SetLength(Buf, 256 * 1024);
        repeat
          Written := fpRead(Src, Buf[0], Length(Buf));
          if (Written < 0) and (fpGetErrno = ESysEINTR) then Continue;
          if Written < 0 then IoError('Failed to read', CopyFrom);
          WriteAll(Handle, @Buf[0], Written, Target);
        until Written = 0;
      end
      else
        WriteAll(Handle, PChar(Content), Length(Content), Target);
      { the umask may have removed permissions }
      fpChmod(Tmp, Mode);
    finally
      if fpClose(Handle) <> 0 then IoError('Failed to write', Target);
    end;
    if fpRename(Tmp, Target) <> 0 then IoError('Failed to write', Target);
    Good := True;
  finally
    if Src >= 0 then fpClose(Src);
    if not Good and (Handle >= 0) then fpUnlink(Tmp);
  end;
end;

function ModeOf(const Visibility: string): Integer;
begin
  if Visibility = 'public' then Result := &644 else Result := &600;
end;

procedure TLocalDisk.DoPut(const Piece, Content, Mime, Visibility: string);
var
  FileName: string;
  Info: TStat;
  Mode: Integer;
begin
  FileName := Full(Piece);
  Mode := ModeOf(FConfig.Visibility);
  if Visibility <> '' then Mode := ModeOf(Visibility)
  else if fpStat(FileName, Info) = 0 then Mode := Info.st_mode and &777; { overwriting does not change the visibility }
  WriteNew(FileName, Content, '', Mode);
end;

function TLocalDisk.DoGet(const Piece: string; out Content: string): Boolean;
var
  Handle: THandle;
  Info: TStat;
  Got, Count: Int64;
begin
  Content := '';
  Handle := fpOpen(Full(Piece), O_RDONLY or O_CLOEXEC or O_NOFOLLOW);
  if Handle < 0 then
  begin
    if (fpGetErrno = ESysENOENT) or (fpGetErrno = ESysENOTDIR) then Exit(False);
    IoError('Failed to open', Piece);
  end;
  try
    if (fpFStat(Handle, Info) <> 0) or not fpS_ISREG(Info.st_mode) then Exit(False);
    SetLength(Content, Info.st_size);
    Got := 0;
    while Got < Info.st_size do
    begin
      Count := fpRead(Handle, Content[Got + 1], Info.st_size - Got);
      if (Count < 0) and (fpGetErrno = ESysEINTR) then Continue;
      if Count < 0 then IoError('Failed to read', Piece);
      if Count = 0 then Break;
      Inc(Got, Count);
    end;
    SetLength(Content, Got);
  finally
    fpClose(Handle);
  end;
  Result := True;
end;

function TLocalDisk.DoExists(const Piece: string): Boolean;
var
  Info: TStat;
begin
  Result := fpStat(Full(Piece), Info) = 0;
end;

procedure TLocalDisk.DoDelete(const Piece: string);
var
  FileName: string;
begin
  FileName := Full(Piece);
  if (fpUnlink(FileName) <> 0) and (fpGetErrno <> ESysENOENT) then IoError('Failed to delete', Piece);
end;

procedure TLocalDisk.DoCopy(const Source, Target: string);
var
  Info: TStat;
begin
  if (fpStat(Full(Source), Info) <> 0) or not fpS_ISREG(Info.st_mode) then raise EStorage.Create('File not found: ' + Source);
  WriteNew(Full(Target), '', Full(Source), Info.st_mode and &777);
end;

procedure TLocalDisk.DoMove(const Source, Target: string);
var
  Info: TStat;
  FileName: string;
begin
  FileName := Full(Target);
  if fpStat(Full(Source), Info) <> 0 then raise EStorage.Create('File not found: ' + Source);
  NeedDir(ExtractFileDir(FileName));
  if fpRename(Full(Source), FileName) <> 0 then IoError('Failed to move', Source);
end;

procedure TLocalDisk.DoAppend(const Piece, Content: string);
var
  Handle: THandle;
begin
  { O_APPEND with a single write: several threads append without mixing their data }
  Handle := fpOpen(Full(Piece), O_WRONLY or O_APPEND or O_CLOEXEC or O_NOFOLLOW);
  if Handle < 0 then IoError('Failed to open', Piece);
  try
    WriteAll(Handle, PChar(Content), Length(Content), Piece);
  finally
    fpClose(Handle);
  end;
end;

procedure TLocalDisk.DoStat(const Piece: string; out Bytes, Modified: Int64);
var
  Info: TStat;
begin
  if fpStat(Full(Piece), Info) <> 0 then raise EStorage.Create('File not found: ' + Piece);
  Bytes := Info.st_size;
  Modified := Info.st_mtime;
end;

procedure TLocalDisk.DoList(const Piece: string; Deep, Dirs: Boolean; Lines: TStringList);
var
  Value: pDir;
  Source: pDirent;
  Base, Item, Rel: string;
  Info: TStat;
begin
  Base := Full(Piece);
  Value := fpOpenDir(Base);
  if Value = nil then Exit;
  try
    repeat
      Source := fpReadDir(Value^);
      if Source = nil then Break;
      Item := PChar(@Source^.d_name);
      if (Item = '.') or (Item = '..') or Str.EndsWith(Item, TmpSuffix) then Continue;
      if fpLStat(Base + '/' + Item, Info) <> 0 then Continue;
      if Piece = '' then Rel := Item else Rel := Piece + '/' + Item;
      if fpS_ISDIR(Info.st_mode) then
      begin
        if Dirs then Lines.Add(Rel);
        if Deep then DoList(Rel, True, Dirs, Lines);
      end
      else if fpS_ISREG(Info.st_mode) and not Dirs then Lines.Add(Rel);
    until False;
  finally
    fpCloseDir(Value^);
  end;
end;

procedure TLocalDisk.DoMakeDir(const Piece: string);
begin
  NeedDir(Full(Piece));
end;

{ links are deleted, never followed }
procedure TLocalDisk.RemoveTree(const Dir: string);
var
  Value: pDir;
  Source: pDirent;
  Item: string;
  Info: TStat;
begin
  Value := fpOpenDir(Dir);
  if Value = nil then Exit;
  try
    repeat
      Source := fpReadDir(Value^);
      if Source = nil then Break;
      Item := PChar(@Source^.d_name);
      if (Item = '.') or (Item = '..') then Continue;
      if fpLStat(Dir + '/' + Item, Info) <> 0 then Continue;
      if fpS_ISDIR(Info.st_mode) then RemoveTree(Dir + '/' + Item)
      else fpUnlink(Dir + '/' + Item);
    until False;
  finally
    fpCloseDir(Value^);
  end;
  fpRmDir(Dir);
end;

procedure TLocalDisk.DoDeleteDir(const Piece: string);
var
  FileName: string;
  Info: TStat;
begin
  FileName := Full(Piece);
  if fpLStat(FileName, Info) <> 0 then raise EStorage.Create('Folder not found: ' + Piece);
  if not fpS_ISDIR(Info.st_mode) then raise EStorage.Create('Not a folder: ' + Piece);
  RemoveTree(FileName);
  if fpLStat(FileName, Info) = 0 then raise EStorage.Create('Could not delete the whole folder ' + Piece);
end;

procedure TLocalDisk.DoSetVisibility(const Piece, Visibility: string);
begin
  if fpChmod(Full(Piece), ModeOf(Visibility)) <> 0 then IoError('Failed to change the permissions of', Piece);
end;

function TLocalDisk.GetVisibility(const FileName: string): string;
var
  Info: TStat;
begin
  if fpStat(Full(Normalize(FileName)), Info) <> 0 then raise EStorage.Create('File not found: ' + FileName);
  if Info.st_mode and &004 <> 0 then Result := 'public' else Result := 'private';
end;

function TLocalDisk.Path(const FileName: string): string;
begin
  Result := Full(Normalize(FileName, True));
end;

function SignData(const Disk, Path: string; Expires: Int64): string;
begin
  Result := 'storage'#10 + Disk + #10 + Path + #10 + IntToStr(Expires);
end;

function TLocalDisk.TemporaryUrl(const FileName: string; const Expires: Carbon; const Options: array of string): string;
var
  Timestamp: Int64;
begin
  Timestamp := Expires.Timestamp;
  Result := Url(FileName) + '?expires=' + IntToStr(Timestamp) + '&signature=' + Crypt.Sign(SignData(FName, Normalize(FileName), Timestamp));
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
  DiskConfig: TDiskConfig;
begin
  DiskConfig := DefaultDiskConfig('local');
  DiskConfig.Root := 'storage/app/private';
  DiskConfig.Url := 'http://localhost/storage';
  Default_ := TLocalDisk.Create('local', DiskConfig);
  Replace('local', Default_, False);
end;

initialization
  Boot;

finalization
  FreeDisks;

end.
