{ S3 disk (AWS, MinIO, R2, Spaces) with AWS v4 signatures. Adding this unit to the program enables the 's3' driver. }
unit Clermont.Storage.S3;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Clermont.Contracts, Clermont.Support, Clermont.HttpClient, Clermont.Storage;

type
  TAwsKeys = record
    Key, Secret, Token, Region, Service: string;
  end;

  TS3Disk = class(TDisk)
  private
    FBase, FHost, FPathPrefix: string;
    function Keys: TAwsKeys;
    function KeyOf(const P: string): string;
    function PathOfKey(const Key: string): string;
    { Extra: headers in pairs, lowercase names }
    function Call(const Method, Key, Query, Body: string; const Extra: array of string; out A: TRawResponse): Boolean;
    procedure Need(const Method, Key, Query, Body: string; const Extra: array of string; out A: TRawResponse);
  protected
    procedure DoPut(const P, Content, Mime, Visibility: string); override;
    function DoGet(const P: string; out Content: string): Boolean; override;
    function DoExists(const P: string): Boolean; override;
    procedure DoDelete(const P: string); override;
    procedure DoCopy(const A, B: string); override;
    procedure DoStat(const P: string; out Bytes, Modified: Int64); override;
    procedure DoList(const P: string; Deep, Dirs: Boolean; L: TStringList); override;
    procedure DoMakeDir(const P: string); override;
    procedure DoDeleteDir(const P: string); override;
    procedure DoSetVisibility(const P, Visibility: string); override;
  public
    constructor Create(const AName: string; const Settings: TDiskConfig); override;
    function MimeType(const FileName: string): string; override;
    function GetVisibility(const FileName: string): string; override;
    function Url(const FileName: string): string; override;
    function TemporaryUrl(const FileName: string; const Expires: Carbon; const Options: array of string): string; override;
    { lets the client upload directly with PUT }
    function TemporaryUploadUrl(const FileName: string; const Expires: Carbon): string;
    function Path(const FileName: string): string; override;
  end;

{ Pure v4 signature (tested against the AWS examples).
  CanonicalUri already encoded; Query already encoded and sorted; Headers in pairs, lowercase names in alphabetical order;
  AmzDate = 20130524T000000Z. Returns the Authorization value }
function AwsAuthorization(const K: TAwsKeys; const Method, CanonicalUri, Query: string; const Headers: array of string;
  const PayloadHash, AmzDate: string): string;
{ full query, with X-Amz-Signature, for a signed address. Query = extra parameters (response-content-type...) }
function AwsPresign(const K: TAwsKeys; const Method, CanonicalUri, Host: string; const Query: TStringArray;
  Seconds: Int64; const AmzDate: string): string;

implementation

uses
  Clermont.Encryption;

function Hex(const S: string): string;
const
  H: array[0..15] of Char = '0123456789abcdef';
var
  I: Integer;
begin
  Result := '';
  SetLength(Result, Length(S) * 2);
  for I := 1 to Length(S) do
  begin
    Result[I * 2 - 1] := H[Ord(S[I]) shr 4];
    Result[I * 2] := H[Ord(S[I]) and 15];
  end;
end;

function Sign(const K: TAwsKeys; const Canonical, AmzDate: string): string;
var
  Day, S: string;
begin
  Day := Copy(AmzDate, 1, 8);
  S := HashHmacBytes(Day, 'AWS4' + K.Secret);
  S := HashHmacBytes(K.Region, S);
  S := HashHmacBytes(K.Service, S);
  S := HashHmacBytes('aws4_request', S);
  Result := Hex(HashHmacBytes('AWS4-HMAC-SHA256'#10 + AmzDate + #10 + Day + '/' + K.Region + '/' + K.Service + '/aws4_request'#10 +
    Sha256Hex(Canonical), S));
end;

function AwsAuthorization(const K: TAwsKeys; const Method, CanonicalUri, Query: string; const Headers: array of string;
  const PayloadHash, AmzDate: string): string;
var
  Lines, Names: string;
  I: Integer;
begin
  Lines := '';
  Names := '';
  I := 0;
  while I < High(Headers) do
  begin
    Lines := Lines + Headers[I] + ':' + Str.Squish(Headers[I + 1]) + #10;
    if Names <> '' then Names := Names + ';';
    Names := Names + Headers[I];
    Inc(I, 2);
  end;
  Result := 'AWS4-HMAC-SHA256 Credential=' + K.Key + '/' + Copy(AmzDate, 1, 8) + '/' + K.Region + '/' + K.Service +
    '/aws4_request,SignedHeaders=' + Names + ',Signature=' +
    Sign(K, Method + #10 + CanonicalUri + #10 + Query + #10 + Lines + #10 + Names + #10 + PayloadHash, AmzDate);
end;

function SortedQuery(const Pairs: TStringArray): string;
var
  L: TStringList;
  I: Integer;
begin
  Result := '';
  L := TStringList.Create;
  try
    L.CaseSensitive := True;
    L.UseLocale := False;
    I := 0;
    while I < High(Pairs) do
    begin
      { #1 in place of = to sort by name and only then by value }
      L.Add(UrlEncode(Pairs[I]) + #1 + UrlEncode(Pairs[I + 1]));
      Inc(I, 2);
    end;
    L.Sort;
    for I := 0 to L.Count - 1 do
    begin
      if I > 0 then Result := Result + '&';
      Result := Result + StringReplace(L[I], #1, '=', []);
    end;
  finally
    L.Free;
  end;
end;

procedure Push(var A: TStringArray; const Name, Value: string);
begin
  SetLength(A, Length(A) + 2);
  A[High(A) - 1] := Name;
  A[High(A)] := Value;
end;

function AwsPresign(const K: TAwsKeys; const Method, CanonicalUri, Host: string; const Query: TStringArray;
  Seconds: Int64; const AmzDate: string): string;
var
  Q: TStringArray;
begin
  if (Seconds < 1) or (Seconds > 604800) then raise EStorage.Create('A signed address is valid from 1 second to 7 days');
  Q := Copy(Query);
  Push(Q, 'X-Amz-Algorithm', 'AWS4-HMAC-SHA256');
  Push(Q, 'X-Amz-Credential', K.Key + '/' + Copy(AmzDate, 1, 8) + '/' + K.Region + '/' + K.Service + '/aws4_request');
  Push(Q, 'X-Amz-Date', AmzDate);
  Push(Q, 'X-Amz-Expires', IntToStr(Seconds));
  if K.Token <> '' then Push(Q, 'X-Amz-Security-Token', K.Token);
  Push(Q, 'X-Amz-SignedHeaders', 'host');
  Result := SortedQuery(Q);
  Result := Result + '&X-Amz-Signature=' +
    Sign(K, Method + #10 + CanonicalUri + #10 + Result + #10'host:' + Host + #10#10'host'#10'UNSIGNED-PAYLOAD', AmzDate);
end;

function HttpDate(const S: string; out D: Carbon): Boolean;
begin
  { 'Wed, 21 Oct 2026 07:28:00 GMT' }
  Result := False;
  if Length(S) < 29 then Exit;
  Result := Carbon.TryParse(Copy(S, 13, 4) + '-' +
    Format('%.2d', [(Pos(Copy(S, 9, 3), 'JanFebMarAprMayJunJulAugSepOctNovDec') + 2) div 3]) + '-' + Copy(S, 6, 2) + ' ' + Copy(S, 18, 8), D, 'UTC');
end;

{ ---------- listing XML ---------- }

function XmlText(const S: string): string;
begin
  Result := StringReplace(S, '&lt;', '<', [rfReplaceAll]);
  Result := StringReplace(Result, '&gt;', '>', [rfReplaceAll]);
  Result := StringReplace(Result, '&quot;', '"', [rfReplaceAll]);
  Result := StringReplace(Result, '&apos;', '''', [rfReplaceAll]);
  Result := StringReplace(Result, '&amp;', '&', [rfReplaceAll]);
end;

{ next <Tag>text</Tag> starting at P }
function NextTag(const Xml, Tag: string; var P: Integer; out Text: string): Boolean;
var
  A, B: Integer;
begin
  A := Pos('<' + Tag + '>', Xml, P);
  if A = 0 then Exit(False);
  Inc(A, Length(Tag) + 2);
  B := Pos('</' + Tag + '>', Xml, A);
  if B = 0 then Exit(False);
  Text := Copy(Xml, A, B - A);
  P := B + Length(Tag) + 3;
  Result := True;
end;

{ ---------- TS3Disk ---------- }

constructor TS3Disk.Create(const AName: string; const Settings: TDiskConfig);
var
  E, Scheme: string;
  C: Char;
begin
  inherited Create(AName, Settings);
  if (Settings.Bucket = '') or (Settings.Key = '') or (Settings.Secret = '') then
    raise EStorage.Create('Disk ' + AName + ': provide bucket, key and secret');
  for C in Settings.Bucket do
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '.', '-', '_']) then raise EStorage.Create('Invalid bucket name');
  E := Settings.Endpoint;
  if E = '' then E := 'https://s3.' + Settings.Region + '.amazonaws.com';
  while (E <> '') and (E[Length(E)] = '/') do SetLength(E, Length(E) - 1);
  Scheme := Str.Before(E, '://');
  FHost := Str.After(E, '://');
  if ((Scheme <> 'http') and (Scheme <> 'https')) or (Pos('/', FHost) > 0) then
    raise EStorage.Create('Disk ' + AName + ': invalid endpoint');
  if Settings.PathStyle then FPathPrefix := '/' + Settings.Bucket
  else FHost := Settings.Bucket + '.' + FHost;
  FBase := Scheme + '://' + FHost;
  { the default port is left out of the Host header }
  if (Scheme = 'https') then FHost := Str.ChopEnd(FHost, ':443') else FHost := Str.ChopEnd(FHost, ':80');
end;

function TS3Disk.Keys: TAwsKeys;
begin
  Result.Key := FConfig.Key;
  Result.Secret := FConfig.Secret;
  Result.Token := FConfig.Token;
  Result.Region := FConfig.Region;
  Result.Service := 's3';
end;

function TS3Disk.KeyOf(const P: string): string;
begin
  if FConfig.Prefix = '' then Result := P
  else Result := Normalize(FConfig.Prefix) + '/' + P;
end;

function TS3Disk.PathOfKey(const Key: string): string;
begin
  if FConfig.Prefix = '' then Result := Key
  else Result := System.Copy(Key, Length(Normalize(FConfig.Prefix)) + 2, MaxInt);
end;

function EncodeKey(const Key: string): string;
var
  Part: string;
  First: Boolean;
begin
  Result := '';
  First := True;
  for Part in Key.Split(['/']) do
  begin
    if not First then Result := Result + '/';
    First := False;
    Result := Result + UrlEncode(Part);
  end;
end;

function AmzNow: string;
begin
  Result := Carbon.Now.Utc.Format('Ymd\THis\Z');
end;

function TS3Disk.Call(const Method, Key, Query, Body: string; const Extra: array of string; out A: TRawResponse): Boolean;
var
  R: TRawRequest;
  L: TStringList;
  H: TStringArray;
  Uri, Hash, Date: string;
  I, Attempt: Integer;
begin
  Uri := FPathPrefix + '/' + EncodeKey(Key);
  Hash := Sha256Hex(Body);
  for Attempt := 1 to 3 do
  begin
    Date := AmzNow;
    L := TStringList.Create;
    try
      L.CaseSensitive := True;
      L.UseLocale := False;
      L.Add('host'#1 + FHost);
      L.Add('x-amz-content-sha256'#1 + Hash);
      L.Add('x-amz-date'#1 + Date);
      if FConfig.Token <> '' then L.Add('x-amz-security-token'#1 + FConfig.Token);
      I := 0;
      while I < High(Extra) do
      begin
        L.Add(Extra[I] + #1 + Extra[I + 1]);
        Inc(I, 2);
      end;
      L.Sort;
      H := nil;
      R := NewRawRequest(Method, FBase + Uri);
      if Query <> '' then R.Url := R.Url + '?' + Query;
      for I := 0 to L.Count - 1 do
      begin
        Push(H, Str.Before(L[I], #1), Str.After(L[I], #1));
        if H[High(H) - 1] = 'host' then Continue;
        R.Headers := R.Headers + H[High(H) - 1] + ': ' + H[High(H)] + #13#10;
      end;
    finally
      L.Free;
    end;
    R.Headers := R.Headers + 'Authorization: ' + AwsAuthorization(Keys, Method, Uri, Query, H, Hash, Date);
    R.Body := Body;
    R.TimeoutMs := FConfig.TimeoutMs;
    R.MaxRedirects := 0;
    R.CaFile := FConfig.CaFile;
    Result := SendRaw(R, A);
    { every operation here can be repeated safely }
    if Result and (A.Status < 500) and (A.Status <> 429) then Exit;
    if Attempt < 3 then Sleep(100 * Attempt * Attempt + Random(100));
  end;
end;

procedure Fail(const What: string; const A: TRawResponse);
var
  P: Integer;
  Code: string;
begin
  if A.Status = 0 then raise EStorage.Create('S3: ' + What + ': ' + A.Error);
  P := 1;
  if not NextTag(A.Body, 'Code', P, Code) then Code := '';
  raise EStorage.Create('S3: ' + What + ': response ' + IntToStr(A.Status) + ' ' + EscapeControls(System.Copy(Code, 1, 80)));
end;

procedure TS3Disk.Need(const Method, Key, Query, Body: string; const Extra: array of string; out A: TRawResponse);
begin
  if not Call(Method, Key, Query, Body, Extra, A) or (A.Status < 200) or (A.Status > 299) then Fail(Method + ' ' + Key, A);
end;

function AclOf(const V: string): string;
begin
  if V = 'public' then Result := 'public-read' else Result := 'private';
end;

procedure TS3Disk.DoPut(const P, Content, Mime, Visibility: string);
var
  A: TRawResponse;
  V: string;
begin
  V := Visibility;
  if (V = '') and (FConfig.Visibility = 'public') then V := 'public';
  { no ACL when private: several services (R2, new buckets) do not even accept the header }
  if V = '' then Need('PUT', KeyOf(P), '', Content, ['content-type', Mime], A)
  else Need('PUT', KeyOf(P), '', Content, ['content-type', Mime, 'x-amz-acl', AclOf(V)], A);
end;

function TS3Disk.DoGet(const P: string; out Content: string): Boolean;
var
  A: TRawResponse;
begin
  Content := '';
  Result := Call('GET', KeyOf(P), '', '', [], A);
  if Result and (A.Status = 404) then Exit(False);
  if not Result or (A.Status <> 200) then Fail('GET ' + P, A);
  Content := A.Body;
end;

function TS3Disk.DoExists(const P: string): Boolean;
var
  A: TRawResponse;
begin
  if Call('HEAD', KeyOf(P), '', '', [], A) then
  begin
    if A.Status = 200 then Exit(True);
    if A.Status = 404 then Exit(False);
  end;
  Fail('HEAD ' + P, A);
  Result := False;
end;

procedure TS3Disk.DoDelete(const P: string);
var
  A: TRawResponse;
begin
  Need('DELETE', KeyOf(P), '', '', [], A);
end;

procedure TS3Disk.DoCopy(const A, B: string);
var
  R: TRawResponse;
begin
  Need('PUT', KeyOf(B), '', '', ['x-amz-copy-source', '/' + FConfig.Bucket + '/' + EncodeKey(KeyOf(A))], R);
  { AWS may answer 200 with the error in the body }
  if Pos('<Error>', R.Body) > 0 then
  begin
    R.Status := 500;
    Fail('COPY ' + A, R);
  end;
end;

procedure TS3Disk.DoStat(const P: string; out Bytes, Modified: Int64);
var
  A: TRawResponse;
  D: Carbon;
begin
  Need('HEAD', KeyOf(P), '', '', [], A);
  Bytes := StrToInt64Def(FindHeader(A.Headers, 'Content-Length'), 0);
  Modified := 0;
  { Wed, 21 Oct 2026 07:28:00 GMT }
  if HttpDate(FindHeader(A.Headers, 'Last-Modified'), D) then Modified := D.Timestamp;
end;

procedure TS3Disk.DoList(const P: string; Deep, Dirs: Boolean; L: TStringList);
var
  Q: TStringArray;
  A: TRawResponse;
  Token, Prefix, Item, Text, Key, Dir: string;
  Pos_, Inner, I: Integer;
begin
  Prefix := KeyOf(P);
  if Prefix <> '' then Prefix := Str.Finish(Prefix, '/');
  Token := '';
  repeat
    Q := nil;
    Push(Q, 'list-type', '2');
    Push(Q, 'encoding-type', 'url');
    if Prefix <> '' then Push(Q, 'prefix', Prefix);
    if not Deep then Push(Q, 'delimiter', '/');
    if Token <> '' then Push(Q, 'continuation-token', Token);
    Need('GET', '', SortedQuery(Q), '', [], A);
    Pos_ := 1;
    while NextTag(A.Body, 'Contents', Pos_, Item) do
    begin
      Inner := 1;
      if not NextTag(Item, 'Key', Inner, Text) then Continue;
      Key := UrlDecode(XmlText(Text));
      if not Dirs then
      begin
        if Key[Length(Key)] <> '/' then L.Add(PathOfKey(Key));
        Continue;
      end;
      { folders do not exist in S3: they are derived from the names }
      for I := Length(Prefix) + 1 to Length(Key) do
        if Key[I] = '/' then
        begin
          Dir := PathOfKey(System.Copy(Key, 1, I - 1));
          if L.IndexOf(Dir) < 0 then L.Add(Dir);
        end;
    end;
    if Dirs and not Deep then
    begin
      Pos_ := 1;
      while NextTag(A.Body, 'CommonPrefixes', Pos_, Item) do
      begin
        Inner := 1;
        if not NextTag(Item, 'Prefix', Inner, Text) then Continue;
        Dir := PathOfKey(Str.ChopEnd(UrlDecode(XmlText(Text)), '/'));
        if L.IndexOf(Dir) < 0 then L.Add(Dir);
      end;
    end;
    Token := '';
    Pos_ := 1;
    if NextTag(A.Body, 'IsTruncated', Pos_, Text) and (Text = 'true') then
    begin
      Pos_ := 1;
      if not NextTag(A.Body, 'NextContinuationToken', Pos_, Token) then Token := '';
      Token := XmlText(Token);
    end;
  until Token = '';
end;

procedure TS3Disk.DoMakeDir(const P: string);
var
  A: TRawResponse;
begin
  Need('PUT', KeyOf(P) + '/', '', '', [], A);
end;

procedure TS3Disk.DoDeleteDir(const P: string);
var
  L: TStringList;
  A: TRawResponse;
  I: Integer;
begin
  L := TStringList.Create;
  try
    DoList(P, True, False, L);
    for I := 0 to L.Count - 1 do DoDelete(L[I]);
    L.Clear;
    DoList(P, True, True, L);
    for I := 0 to L.Count - 1 do Need('DELETE', KeyOf(L[I]) + '/', '', '', [], A);
    Need('DELETE', KeyOf(P) + '/', '', '', [], A);
  finally
    L.Free;
  end;
end;

procedure TS3Disk.DoSetVisibility(const P, Visibility: string);
var
  A: TRawResponse;
begin
  Need('PUT', KeyOf(P), 'acl=', '', ['x-amz-acl', AclOf(Visibility)], A);
end;

function TS3Disk.GetVisibility(const FileName: string): string;
var
  A: TRawResponse;
begin
  Need('GET', KeyOf(Normalize(FileName)), 'acl=', '', [], A);
  if Pos('groups/global/AllUsers', A.Body) > 0 then Result := 'public' else Result := 'private';
end;

function TS3Disk.MimeType(const FileName: string): string;
var
  A: TRawResponse;
begin
  Need('HEAD', KeyOf(Normalize(FileName)), '', '', [], A);
  Result := FindHeader(A.Headers, 'Content-Type');
end;

function TS3Disk.Url(const FileName: string): string;
begin
  if FConfig.Url <> '' then Exit(FConfig.Url + '/' + EncodeKey(KeyOf(Normalize(FileName))));
  Result := FBase + FPathPrefix + '/' + EncodeKey(KeyOf(Normalize(FileName)));
end;

function Presigned(D: TS3Disk; const Method, FileName: string; const Expires: Carbon; const Options: array of string): string;
var
  Uri: string;
  Q: TStringArray;
  I: Integer;
begin
  Uri := D.FPathPrefix + '/' + EncodeKey(D.KeyOf(TDisk.Normalize(FileName)));
  Q := nil;
  I := 0;
  while I < High(Options) do
  begin
    Push(Q, Options[I], Options[I + 1]);
    Inc(I, 2);
  end;
  Result := D.FBase + Uri + '?' + AwsPresign(D.Keys, Method, Uri, D.FHost, Q, Carbon.Now.DiffInSeconds(Expires), AmzNow);
end;

function TS3Disk.TemporaryUrl(const FileName: string; const Expires: Carbon; const Options: array of string): string;
begin
  Result := Presigned(Self, 'GET', FileName, Expires, Options);
end;

function TS3Disk.TemporaryUploadUrl(const FileName: string; const Expires: Carbon): string;
begin
  if FConfig.ReadOnly then raise EStorage.Create('Disk ' + Name + ' is read-only');
  Result := Presigned(Self, 'PUT', FileName, Expires, []);
end;

function TS3Disk.Path(const FileName: string): string;
begin
  Result := KeyOf(Normalize(FileName));
end;

initialization
  S3DiskClass := TS3Disk;

end.
