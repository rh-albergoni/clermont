{ Clermont.Storage: local disk (atomic, links, ../) and S3 (official AWS examples and a local server on 18241) }
program test_storage;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif} BaseUnix, SysUtils, Classes, Process, Clermont.Scope, Clermont.Contracts, Clermont.Support, Clermont.Encryption,
  Clermont.HttpClient, Clermont.Storage, Clermont.Storage.S3, InfraKit;

const
  Secret = 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY';
  Png = #$89'PNG'#13#10#26#10'rest';

var
  Dir: string;
  Fds: Integer;
  Server: TProcess;
  Target: string;

function Disk: TDisk;
begin
  Result := Storage.Disk(Target);
end;

procedure Boot_; begin Disk.Put('../outside.txt', 'x'); end;
procedure Middle; begin Disk.Get('a/../../etc/passwd'); end;
procedure Block; begin Disk.Put('a\..\b', 'x'); end;
procedure Zero; begin Disk.Get('a'#0'.txt'); end;
procedure Empty; begin Disk.DeleteDirectory(''); end;
procedure ByLink; begin Disk.Get('link/secret.txt'); end;
procedure DirectLink; begin Disk.Put('linkfile', 'x'); end;
procedure NoFile; begin Disk.Size('does-not-exist'); end;
procedure NameWithSlash;
var
  UploadedFile: TUploadedFile;
begin
  UploadedFile := TUploadedFile.Create;
  Disk.PutFileAs('x', UploadedFile, 'a/b.txt');
end;
procedure ReadOnly; begin Storage.Disk('reading').Put('a', 'b'); end;
procedure WithException; begin Storage.Disk('strict').Get('nothing'); end;

function List(const Items: TStringArray): string;
begin
  Result := string.Join(',', Items);
end;

function Delivery(const Name, Content: string): TUploadedFile;
begin
  Result := TUploadedFile.Create;
  Result.ClientName := Name;
  Result.Content := Content;
end;

procedure Suite(const Name: string);
var
  Text, Path: string;

  procedure Check(Condition: Boolean; const What: string);
  begin
    Ok(Condition, Name + ': ' + What);
  end;

begin
  Target := Name;
  Check(Disk.Put('a.txt', 'hello'#0'x') and (Disk.Get('a.txt') = 'hello'#0'x'), 'Put and Get');
  Check(Disk.Put('p1/p2/deep ção+&%.txt', 'f') and (Disk.Get('p1//./p2/deep ção+&%.txt') = 'f'), 'folders and names with accents and symbols');
  Check(Disk.Exists('a.txt') and Disk.Missing('b.txt') and not Disk.TryGet('b.txt', Text) and (Disk.Get('b.txt') = ''), 'Exists and Missing');
  Disk.Put('a.txt', 'more');
  Check((Disk.Get('a.txt') = 'more') and (Disk.Size('a.txt') = 4), 'overwrite and Size');
  Check(Disk.Copy('a.txt', 'c/d.txt') and (Disk.Get('c/d.txt') = 'more') and Disk.Exists('a.txt'), 'Copy');
  Check(Disk.Move('c/d.txt', 'e/f.txt') and Disk.Missing('c/d.txt') and (Disk.Get('e/f.txt') = 'more') and not Disk.Move('nothing', 'x') and not Disk.Copy('nothing', 'x'), 'Move');
  Check(Disk.Append('log.txt', '1') and Disk.Append('log.txt', '2') and Disk.Prepend('log.txt', '0') and (Disk.Get('log.txt') = '0'#10'1'#10'2'), 'Append and Prepend');
  Disk.Put('j.json', '{"a":{"b":5}}');
  Check((Arr.GetInt(Disk.Json('j.json'), 'a.b') = 5) and (Disk.Json('a.txt') = nil) and (Disk.Json('nothing') = nil), 'Json');
  Same(Disk.Checksum('a.txt') + Disk.Checksum('a.txt', 'sha256'), 'addec426932e71323700afa1911f8f1c' + Sha256Hex('more'), Name + ': Checksum');
  Same(Disk.MimeType('j.json') + Disk.MimeType('a.txt'), 'application/jsontext/plain', Name + ': MimeType');
  Disk.Put('l/1', 'x'); Disk.Put('l/2', 'x'); Disk.Put('l/s/3', 'x'); Disk.Put('l/s/t/4', 'x'); Disk.Put('l/u/5', 'x'); Disk.Put('l2/6', 'x');
  Same(List(Disk.Files('l')) + '|' + List(Disk.AllFiles('l')) + '|' + List(Disk.Directories('l')) + '|' + List(Disk.AllDirectories('l')),
    'l/1,l/2|l/1,l/2,l/s/3,l/s/t/4,l/u/5|l/s,l/u|l/s,l/s/t,l/u', Name + ': listings');
  Check(Pos('p1/p2/deep ção+&%.txt', List(Disk.AllFiles)) > 0, 'listing with an odd name');
  Check(Disk.MakeDirectory('new/folder') and Disk.DeleteDirectory('l') and (List(Disk.AllFiles('l')) = '') and Disk.Exists('l2/6'), 'DeleteDirectory only deletes the given folder');
  Check(Disk.Delete(['a.txt', 'log.txt', 'does-not-exist']) and Disk.Missing('a.txt'), 'Delete');
  Path := Disk.PutFile('photos', Delivery('../../virus.php', Png));
  Check(Str.StartsWith(Path, 'photos/') and Str.EndsWith(Path, '.png') and (Length(Path) = 51) and (Disk.Get(Path) = Png), 'PutFile: random name and extension from the content');
  Check(Str.EndsWith(Disk.PutFile('f', Delivery('x.php', '<?php echo 1;')), '.txt') and Str.EndsWith(Disk.PutFile('f', Delivery('x.html', '<script>')), '.txt') and
    Str.EndsWith(Disk.PutFile('f', Delivery('x.svg', '<svg onload=1>')), '.txt') and Str.EndsWith(Disk.PutFile('f', Delivery('invoice.XML', '<nfe/>')), '.xml') and
    Str.EndsWith(Disk.PutFile('f', Delivery('p.xlsx', 'PK'#3#4'..')), '.xlsx'), 'PutFile: script becomes txt');
  Same(Disk.PutFileAs('f', Delivery('x', 'abc'), 'right.txt'), 'f/right.txt', Name + ': PutFileAs');
  Raises(@NameWithSlash, EStoragePath, Name + ': PutFileAs with a slash');
  Check(Disk.GetVisibility('f/right.txt') = 'private', 'private by default');
  Check(Disk.SetVisibility('f/right.txt', 'public') and (Disk.GetVisibility('f/right.txt') = 'public') and Disk.Put('pub.txt', 'x', 'public') and (Disk.GetVisibility('pub.txt') = 'public'), 'visibility');
  Raises(@Boot_, EStoragePath, Name + ': ../ on write');
  Raises(@Middle, EStoragePath, Name + ': ../ in the middle');
  Raises(@Block, EStoragePath, Name + ': backslash');
  Raises(@Zero, EStoragePath, Name + ': byte zero');
  Raises(@Empty, EStoragePath, Name + ': deleting the root');
  Raises(@NoFile, EStorage, Name + ': Size of a missing file');
end;

procedure Swap(Index: Integer);
var
  I: Integer;
  Local: string;
begin
  for I := 1 to 300 do
    if Index < 2 then Storage.Disk('local').Put('swap.txt', StringOfChar(Chr(65 + Index), 100000))
    else
    begin
      Local := Storage.Disk('local').Get('swap.txt');
      if (Length(Local) <> 100000) or (Local[1] <> Local[100000]) then raise Exception.Create('partial read: ' + IntToStr(Length(Local)));
    end;
end;

procedure Sum(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 500 do Storage.Disk('local').Append('sum.txt', IntToStr(Index) + StringOfChar('x', 50));
end;

procedure OnlyLocal;
var
  Url, Sig: string;
  Exp: Int64;
  Info: TStat;
  Items: TStringArray;
  I, Bad: Integer;
begin
  Target := 'local';
  ForceDirectories(Dir + '/outside');
  Capture('/bin/sh', ['-c', 'echo secret > ' + Dir + '/outside/secret.txt; ln -s ' + Dir + '/outside ' + Dir + '/root/link; ln -s ' + Dir + '/outside/secret.txt ' + Dir + '/root/linkfile']);
  Raises(@ByLink, EStoragePath, 'local: folder that is a link');
  Raises(@DirectLink, EStoragePath, 'local: file that is a link');
  Disk.Put('delete/x', '1');
  Capture('/bin/ln', ['-s', Dir + '/outside', Dir + '/root/delete/l']);
  Ok(Disk.DeleteDirectory('delete') and FileExists(Dir + '/outside/secret.txt') and not DirectoryExists(Dir + '/root/delete'), 'local: DeleteDirectory does not follow links');
  Ok(Pos('link', List(Disk.AllFiles)) = 0, 'local: listings ignore links');
  Disk.Put('perm.txt', 'x');
  fpStat(Disk.Path('perm.txt'), Info);
  Ok(Info.st_mode and &777 = &600, 'local: private = 0600');
  Ok(Abs(Disk.LastModified('perm.txt') - Carbon.Now.Timestamp) < 5, 'local: LastModified');
  Same(Disk.Path('a/b.txt'), Dir + '/root/a/b.txt', 'local: Path');
  Same(Disk.Url('photos/a b.png'), 'http://app.test/storage/photos/a%20b.png', 'local: Url');
  Crypt.Configure(TEncrypter.GenerateKey);
  Url := Disk.TemporaryUrl('photos/a b.png', Carbon.Now.AddMinutes(5));
  Exp := StrToInt64(Str.BetweenFirst(Url, 'expires=', '&'));
  Sig := Str.After(Url, 'signature=');
  Ok(TLocalDisk(Disk).CheckTemporaryUrl('photos/a b.png', Exp, Sig) and not TLocalDisk(Disk).CheckTemporaryUrl('photos/other.png', Exp, Sig) and
    not TLocalDisk(Disk).CheckTemporaryUrl('photos/a b.png', Exp + 1, Sig), 'local: TemporaryUrl');
  Carbon.SetTestNow(Carbon.Now.AddMinutes(6));
  Ok(not TLocalDisk(Disk).CheckTemporaryUrl('photos/a b.png', Exp, Sig), 'local: TemporaryUrl expires');
  Carbon.SetTestNow;
  Disk.Put('swap.txt', StringOfChar('A', 100000));
  Ok(InThreads(6, @Swap), 'local: a read never sees a half-written file');
  Disk.Put('sum.txt', '');
  Ok(InThreads(4, @Sum), 'local: Append in 4 threads');
  Bad := 0;
  Items := Disk.Get('sum.txt').Split([#10]);
  for I := 1 to High(Items) do
    if Length(Items[I]) <> 51 then Inc(Bad);
  Ok((Length(Items) = 2001) and (Bad = 0), 'local: no line lost or mixed up');
  Same(Capture('/usr/bin/find', [Dir + '/root', '-name', '*.fwtmp']), '', 'local: no temporary file left behind');
  Raises(@ReadOnly, EStorage, 'ReadOnly');
  Raises(@WithException, EStorage, 'Throw');
  Storage.Fake('local').Put('x', '1');
  Storage.Disk('local').AssertExists('x');
  Storage.Disk('local').AssertMissing('swap.txt');
  Ok(FileExists(Dir + '/root/swap.txt'), 'Fake does not touch the real disk');
end;

{ https://docs.aws.amazon.com/AmazonS3/latest/API/sig-v4-header-based-auth.html }
procedure Official;
var
  Keys: TAwsKeys;
  Empty_: string;

  function Sig(const Text: string): string;
  begin
    Result := Str.After(Text, 'Signature=');
  end;

begin
  Keys.Key := 'AKIAIOSFODNN7EXAMPLE';
  Keys.Secret := Secret;
  Keys.Token := '';
  Keys.Region := 'us-east-1';
  Keys.Service := 's3';
  Empty_ := Sha256Hex('');
  Same(Sig(AwsAuthorization(Keys, 'GET', '/test.txt', '', ['host', 'examplebucket.s3.amazonaws.com', 'range', 'bytes=0-9', 'x-amz-content-sha256', Empty_,
    'x-amz-date', '20130524T000000Z'], Empty_, '20130524T000000Z')), 'f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41', 'AWS v4: GET Object');
  Same(Sig(AwsAuthorization(Keys, 'PUT', '/test%24file.text', '', ['date', 'Fri, 24 May 2013 00:00:00 GMT', 'host', 'examplebucket.s3.amazonaws.com',
    'x-amz-content-sha256', Sha256Hex('Welcome to Amazon S3.'), 'x-amz-date', '20130524T000000Z', 'x-amz-storage-class', 'REDUCED_REDUNDANCY'],
    Sha256Hex('Welcome to Amazon S3.'), '20130524T000000Z')), '98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd', 'AWS v4: PUT Object');
  Same(Sig(AwsAuthorization(Keys, 'GET', '/', 'lifecycle=', ['host', 'examplebucket.s3.amazonaws.com', 'x-amz-content-sha256', Empty_, 'x-amz-date', '20130524T000000Z'],
    Empty_, '20130524T000000Z')), 'fea454ca298b7da1c68078a5d1bdbfbbe0d65c699e0f91ac7a200a0136783543', 'AWS v4: GET Bucket Lifecycle');
  Same(Sig(AwsAuthorization(Keys, 'GET', '/', 'max-keys=2&prefix=J', ['host', 'examplebucket.s3.amazonaws.com', 'x-amz-content-sha256', Empty_, 'x-amz-date', '20130524T000000Z'],
    Empty_, '20130524T000000Z')), '34b48302e7b5fa45bde8084f4b7868a86f0a534bc59db6670ed5711ef69dc6f7', 'AWS v4: List Objects');
  Same(AwsPresign(Keys, 'GET', '/test.txt', 'examplebucket.s3.amazonaws.com', nil, 86400, '20130524T000000Z'),
    'X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1%2Fs3%2Faws4_request&X-Amz-Date=20130524T000000Z' +
    '&X-Amz-Expires=86400&X-Amz-SignedHeaders=host&X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404', 'AWS v4: signed address');
end;

procedure WrongSecret; begin Storage.Disk('s3Wrong').Get('a'); end;
procedure Far; begin Storage.Disk('s3').TemporaryUrl('a', Carbon.Now.AddDays(8)); end;

procedure OnlyS3;
var
  Url: string;
  Response: TClientResponse;
begin
  Target := 's3';
  Ok(Disk.Put('unstable.txt', 'x') and (Disk.Get('unstable.txt') = 'x'), 's3: retries when the server asks to slow down');
  SameInt(Disk.LastModified('unstable.txt'), Carbon.Parse('2026-10-21T07:28:00Z').Timestamp, 's3: LastModified');
  Disk.Put('dir/ção.txt', 'content');
  Url := Disk.TemporaryUrl('dir/ção.txt', Carbon.Now.AddMinutes(5), ['response-content-disposition', 'attachment; filename="x y.txt"']);
  Response := Http.Get(Url);
  Ok(Response.Ok and (Response.Body = 'content') and (Response.Header('Content-Disposition') = 'attachment; filename="x y.txt"'), 's3: TemporaryUrl');
  Ok(Http.Get(Url + 'x').Forbidden and Http.Get(Str.Replace('dir/', 'did/', Url)).Forbidden, 's3: tampered address');
  Url := TS3Disk(Disk).TemporaryUploadUrl('sent.txt', Carbon.Now.AddMinutes(5));
  Ok(Http.WithBody('direct', 'text/plain').Put(Url).Ok and (Disk.Get('sent.txt') = 'direct'), 's3: TemporaryUploadUrl');
  Raises(@Far, EStorage, 's3: more than 7 days');
  Raises(@WrongSecret, EStorage, 's3: wrong secret', 'SignatureDoesNotMatch');
  Same(Disk.Url('a b/c.png'), 'http://127.0.0.1:18241/bucket/folder/a%20b/c.png', 's3: Url with PathStyle and prefix');
  Same(Storage.Disk('aws').Url('a.png'), 'https://bucket.s3.us-east-1.amazonaws.com/a.png', 's3: Url on AWS');
end;

procedure Configure;
var
  DiskConfig: TDiskConfig;
begin
  DiskConfig := DefaultDiskConfig('local');
  DiskConfig.Root := Dir + '/root';
  DiskConfig.Url := 'http://app.test/storage/';
  Storage.AddDisk('local', DiskConfig);
  DiskConfig.ReadOnly := True;
  Storage.AddDisk('reading', DiskConfig);
  DiskConfig.ReadOnly := False;
  DiskConfig.Throw := True;
  Storage.AddDisk('strict', DiskConfig);
  DiskConfig := DefaultDiskConfig('s3');
  DiskConfig.Key := 'AKIAIOSFODNN7EXAMPLE';
  DiskConfig.Secret := Secret;
  DiskConfig.Bucket := 'bucket';
  Storage.AddDisk('aws', DiskConfig);
  DiskConfig.Region := 'sa-east-1';
  DiskConfig.Endpoint := 'http://127.0.0.1:18241';
  DiskConfig.PathStyle := True;
  DiskConfig.Prefix := 'folder';
  Storage.AddDisk('s3', DiskConfig);
  DiskConfig.Secret := 'other';
  Storage.AddDisk('s3Wrong', DiskConfig);
end;

begin
  Dir := TempDir('storage');
  Server := Spawn('/usr/bin/env', ['python3', '-I', FixturesDir + 's3.py', '18241']);
  try
    BeginScope;
    if not WaitPort(18241) then raise Exception.Create('s3.py did not start');
    Configure;
    Official;
    Fds := OpenFiles;
    Suite('local');
    Suite('s3');
    OnlyS3;
    OnlyLocal;
    Ok(OpenFiles <= Fds + 2, 'no file left open (' + IntToStr(Fds) + ' -> ' + IntToStr(OpenFiles) + ')');
    EndScope;
  finally
    Stop(Server);
  end;
  Finish;
end.
