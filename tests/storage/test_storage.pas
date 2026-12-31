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

function D: TDisk;
begin
  Result := Storage.Disk(Target);
end;

procedure Boot_; begin D.Put('../outside.txt', 'x'); end;
procedure Middle; begin D.Get('a/../../etc/passwd'); end;
procedure Block; begin D.Put('a\..\b', 'x'); end;
procedure Zero; begin D.Get('a'#0'.txt'); end;
procedure Empty; begin D.DeleteDirectory(''); end;
procedure ByLink; begin D.Get('link/secret.txt'); end;
procedure DirectLink; begin D.Put('linkfile', 'x'); end;
procedure NoFile; begin D.Size('does-not-exist'); end;
procedure NameWithSlash;
var
  U: TUploadedFile;
begin
  U := TUploadedFile.Create;
  D.PutFileAs('x', U, 'a/b.txt');
end;
procedure ReadOnly; begin Storage.Disk('reading').Put('a', 'b'); end;
procedure WithException; begin Storage.Disk('strict').Get('nothing'); end;

function List(const A: TStringArray): string;
begin
  Result := string.Join(',', A);
end;

function Delivery(const Name, Content: string): TUploadedFile;
begin
  Result := TUploadedFile.Create;
  Result.ClientName := Name;
  Result.Content := Content;
end;

procedure Suite(const Name: string);
var
  S, P: string;

  procedure T(C: Boolean; const What: string);
  begin
    Ok(C, Name + ': ' + What);
  end;

begin
  Target := Name;
  T(D.Put('a.txt', 'hello'#0'x') and (D.Get('a.txt') = 'hello'#0'x'), 'Put and Get');
  T(D.Put('p1/p2/deep ção+&%.txt', 'f') and (D.Get('p1//./p2/deep ção+&%.txt') = 'f'), 'folders and names with accents and symbols');
  T(D.Exists('a.txt') and D.Missing('b.txt') and not D.TryGet('b.txt', S) and (D.Get('b.txt') = ''), 'Exists and Missing');
  D.Put('a.txt', 'more');
  T((D.Get('a.txt') = 'more') and (D.Size('a.txt') = 4), 'overwrite and Size');
  T(D.Copy('a.txt', 'c/d.txt') and (D.Get('c/d.txt') = 'more') and D.Exists('a.txt'), 'Copy');
  T(D.Move('c/d.txt', 'e/f.txt') and D.Missing('c/d.txt') and (D.Get('e/f.txt') = 'more') and not D.Move('nothing', 'x') and not D.Copy('nothing', 'x'), 'Move');
  T(D.Append('log.txt', '1') and D.Append('log.txt', '2') and D.Prepend('log.txt', '0') and (D.Get('log.txt') = '0'#10'1'#10'2'), 'Append and Prepend');
  D.Put('j.json', '{"a":{"b":5}}');
  T((Arr.GetInt(D.Json('j.json'), 'a.b') = 5) and (D.Json('a.txt') = nil) and (D.Json('nothing') = nil), 'Json');
  Same(D.Checksum('a.txt') + D.Checksum('a.txt', 'sha256'), 'addec426932e71323700afa1911f8f1c' + Sha256Hex('more'), Name + ': Checksum');
  Same(D.MimeType('j.json') + D.MimeType('a.txt'), 'application/jsontext/plain', Name + ': MimeType');
  D.Put('l/1', 'x'); D.Put('l/2', 'x'); D.Put('l/s/3', 'x'); D.Put('l/s/t/4', 'x'); D.Put('l/u/5', 'x'); D.Put('l2/6', 'x');
  Same(List(D.Files('l')) + '|' + List(D.AllFiles('l')) + '|' + List(D.Directories('l')) + '|' + List(D.AllDirectories('l')),
    'l/1,l/2|l/1,l/2,l/s/3,l/s/t/4,l/u/5|l/s,l/u|l/s,l/s/t,l/u', Name + ': listings');
  T(Pos('p1/p2/deep ção+&%.txt', List(D.AllFiles)) > 0, 'listing with an odd name');
  T(D.MakeDirectory('new/folder') and D.DeleteDirectory('l') and (List(D.AllFiles('l')) = '') and D.Exists('l2/6'), 'DeleteDirectory only deletes the given folder');
  T(D.Delete(['a.txt', 'log.txt', 'does-not-exist']) and D.Missing('a.txt'), 'Delete');
  P := D.PutFile('photos', Delivery('../../virus.php', Png));
  T(Str.StartsWith(P, 'photos/') and Str.EndsWith(P, '.png') and (Length(P) = 51) and (D.Get(P) = Png), 'PutFile: random name and extension from the content');
  T(Str.EndsWith(D.PutFile('f', Delivery('x.php', '<?php echo 1;')), '.txt') and Str.EndsWith(D.PutFile('f', Delivery('x.html', '<script>')), '.txt') and
    Str.EndsWith(D.PutFile('f', Delivery('x.svg', '<svg onload=1>')), '.txt') and Str.EndsWith(D.PutFile('f', Delivery('invoice.XML', '<nfe/>')), '.xml') and
    Str.EndsWith(D.PutFile('f', Delivery('p.xlsx', 'PK'#3#4'..')), '.xlsx'), 'PutFile: script becomes txt');
  Same(D.PutFileAs('f', Delivery('x', 'abc'), 'right.txt'), 'f/right.txt', Name + ': PutFileAs');
  Raises(@NameWithSlash, EStoragePath, Name + ': PutFileAs with a slash');
  T(D.GetVisibility('f/right.txt') = 'private', 'private by default');
  T(D.SetVisibility('f/right.txt', 'public') and (D.GetVisibility('f/right.txt') = 'public') and D.Put('pub.txt', 'x', 'public') and (D.GetVisibility('pub.txt') = 'public'), 'visibility');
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
  S: string;
begin
  for I := 1 to 300 do
    if Index < 2 then Storage.Disk('local').Put('swap.txt', StringOfChar(Chr(65 + Index), 100000))
    else
    begin
      S := Storage.Disk('local').Get('swap.txt');
      if (Length(S) <> 100000) or (S[1] <> S[100000]) then raise Exception.Create('partial read: ' + IntToStr(Length(S)));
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
  U, Sig: string;
  Exp: Int64;
  S: TStat;
  L: TStringArray;
  I, Bad: Integer;
begin
  Target := 'local';
  ForceDirectories(Dir + '/outside');
  Capture('/bin/sh', ['-c', 'echo secret > ' + Dir + '/outside/secret.txt; ln -s ' + Dir + '/outside ' + Dir + '/root/link; ln -s ' + Dir + '/outside/secret.txt ' + Dir + '/root/linkfile']);
  Raises(@ByLink, EStoragePath, 'local: folder that is a link');
  Raises(@DirectLink, EStoragePath, 'local: file that is a link');
  D.Put('delete/x', '1');
  Capture('/bin/ln', ['-s', Dir + '/outside', Dir + '/root/delete/l']);
  Ok(D.DeleteDirectory('delete') and FileExists(Dir + '/outside/secret.txt') and not DirectoryExists(Dir + '/root/delete'), 'local: DeleteDirectory does not follow links');
  Ok(Pos('link', List(D.AllFiles)) = 0, 'local: listings ignore links');
  D.Put('perm.txt', 'x');
  fpStat(D.Path('perm.txt'), S);
  Ok(S.st_mode and &777 = &600, 'local: private = 0600');
  Ok(Abs(D.LastModified('perm.txt') - Carbon.Now.Timestamp) < 5, 'local: LastModified');
  Same(D.Path('a/b.txt'), Dir + '/root/a/b.txt', 'local: Path');
  Same(D.Url('photos/a b.png'), 'http://app.test/storage/photos/a%20b.png', 'local: Url');
  Crypt.Configure(TEncrypter.GenerateKey);
  U := D.TemporaryUrl('photos/a b.png', Carbon.Now.AddMinutes(5));
  Exp := StrToInt64(Str.BetweenFirst(U, 'expires=', '&'));
  Sig := Str.After(U, 'signature=');
  Ok(TLocalDisk(D).CheckTemporaryUrl('photos/a b.png', Exp, Sig) and not TLocalDisk(D).CheckTemporaryUrl('photos/other.png', Exp, Sig) and
    not TLocalDisk(D).CheckTemporaryUrl('photos/a b.png', Exp + 1, Sig), 'local: TemporaryUrl');
  Carbon.SetTestNow(Carbon.Now.AddMinutes(6));
  Ok(not TLocalDisk(D).CheckTemporaryUrl('photos/a b.png', Exp, Sig), 'local: TemporaryUrl expires');
  Carbon.SetTestNow;
  D.Put('swap.txt', StringOfChar('A', 100000));
  Ok(InThreads(6, @Swap), 'local: a read never sees a half-written file');
  D.Put('sum.txt', '');
  Ok(InThreads(4, @Sum), 'local: Append in 4 threads');
  Bad := 0;
  L := D.Get('sum.txt').Split([#10]);
  for I := 1 to High(L) do
    if Length(L[I]) <> 51 then Inc(Bad);
  Ok((Length(L) = 2001) and (Bad = 0), 'local: no line lost or mixed up');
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
  K: TAwsKeys;
  Empty_: string;

  function Sig(const S: string): string;
  begin
    Result := Str.After(S, 'Signature=');
  end;

begin
  K.Key := 'AKIAIOSFODNN7EXAMPLE';
  K.Secret := Secret;
  K.Token := '';
  K.Region := 'us-east-1';
  K.Service := 's3';
  Empty_ := Sha256Hex('');
  Same(Sig(AwsAuthorization(K, 'GET', '/test.txt', '', ['host', 'examplebucket.s3.amazonaws.com', 'range', 'bytes=0-9', 'x-amz-content-sha256', Empty_,
    'x-amz-date', '20130524T000000Z'], Empty_, '20130524T000000Z')), 'f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41', 'AWS v4: GET Object');
  Same(Sig(AwsAuthorization(K, 'PUT', '/test%24file.text', '', ['date', 'Fri, 24 May 2013 00:00:00 GMT', 'host', 'examplebucket.s3.amazonaws.com',
    'x-amz-content-sha256', Sha256Hex('Welcome to Amazon S3.'), 'x-amz-date', '20130524T000000Z', 'x-amz-storage-class', 'REDUCED_REDUNDANCY'],
    Sha256Hex('Welcome to Amazon S3.'), '20130524T000000Z')), '98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd', 'AWS v4: PUT Object');
  Same(Sig(AwsAuthorization(K, 'GET', '/', 'lifecycle=', ['host', 'examplebucket.s3.amazonaws.com', 'x-amz-content-sha256', Empty_, 'x-amz-date', '20130524T000000Z'],
    Empty_, '20130524T000000Z')), 'fea454ca298b7da1c68078a5d1bdbfbbe0d65c699e0f91ac7a200a0136783543', 'AWS v4: GET Bucket Lifecycle');
  Same(Sig(AwsAuthorization(K, 'GET', '/', 'max-keys=2&prefix=J', ['host', 'examplebucket.s3.amazonaws.com', 'x-amz-content-sha256', Empty_, 'x-amz-date', '20130524T000000Z'],
    Empty_, '20130524T000000Z')), '34b48302e7b5fa45bde8084f4b7868a86f0a534bc59db6670ed5711ef69dc6f7', 'AWS v4: List Objects');
  Same(AwsPresign(K, 'GET', '/test.txt', 'examplebucket.s3.amazonaws.com', nil, 86400, '20130524T000000Z'),
    'X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1%2Fs3%2Faws4_request&X-Amz-Date=20130524T000000Z' +
    '&X-Amz-Expires=86400&X-Amz-SignedHeaders=host&X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404', 'AWS v4: signed address');
end;

procedure WrongSecret; begin Storage.Disk('s3Wrong').Get('a'); end;
procedure Far; begin Storage.Disk('s3').TemporaryUrl('a', Carbon.Now.AddDays(8)); end;

procedure OnlyS3;
var
  U: string;
  R: TClientResponse;
begin
  Target := 's3';
  Ok(D.Put('unstable.txt', 'x') and (D.Get('unstable.txt') = 'x'), 's3: retries when the server asks to slow down');
  SameInt(D.LastModified('unstable.txt'), Carbon.Parse('2026-10-21T07:28:00Z').Timestamp, 's3: LastModified');
  D.Put('dir/ção.txt', 'content');
  U := D.TemporaryUrl('dir/ção.txt', Carbon.Now.AddMinutes(5), ['response-content-disposition', 'attachment; filename="x y.txt"']);
  R := Http.Get(U);
  Ok(R.Ok and (R.Body = 'content') and (R.Header('Content-Disposition') = 'attachment; filename="x y.txt"'), 's3: TemporaryUrl');
  Ok(Http.Get(U + 'x').Forbidden and Http.Get(Str.Replace('dir/', 'did/', U)).Forbidden, 's3: tampered address');
  U := TS3Disk(D).TemporaryUploadUrl('sent.txt', Carbon.Now.AddMinutes(5));
  Ok(Http.WithBody('direct', 'text/plain').Put(U).Ok and (D.Get('sent.txt') = 'direct'), 's3: TemporaryUploadUrl');
  Raises(@Far, EStorage, 's3: more than 7 days');
  Raises(@WrongSecret, EStorage, 's3: wrong secret', 'SignatureDoesNotMatch');
  Same(D.Url('a b/c.png'), 'http://127.0.0.1:18241/bucket/folder/a%20b/c.png', 's3: Url with PathStyle and prefix');
  Same(Storage.Disk('aws').Url('a.png'), 'https://bucket.s3.us-east-1.amazonaws.com/a.png', 's3: Url on AWS');
end;

procedure Configure;
var
  C: TDiskConfig;
begin
  C := DefaultDiskConfig('local');
  C.Root := Dir + '/root';
  C.Url := 'http://app.test/storage/';
  Storage.AddDisk('local', C);
  C.ReadOnly := True;
  Storage.AddDisk('reading', C);
  C.ReadOnly := False;
  C.Throw := True;
  Storage.AddDisk('strict', C);
  C := DefaultDiskConfig('s3');
  C.Key := 'AKIAIOSFODNN7EXAMPLE';
  C.Secret := Secret;
  C.Bucket := 'bucket';
  Storage.AddDisk('aws', C);
  C.Region := 'sa-east-1';
  C.Endpoint := 'http://127.0.0.1:18241';
  C.PathStyle := True;
  C.Prefix := 'folder';
  Storage.AddDisk('s3', C);
  C.Secret := 'other';
  Storage.AddDisk('s3Wrong', C);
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
