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
    function KeyOf(const Piece: string): string;
    function PathOfKey(const Key: string): string;
    { Extra: headers in pairs, lowercase names }
    function Call(const Method, Key, Query, Body: string; const Extra: array of string; out Response: TRawResponse): Boolean;
    procedure Need(const Method, Key, Query, Body: string; const Extra: array of string; out Response: TRawResponse);
  protected
    procedure DoPut(const Piece, Content, Mime, Visibility: string); override;
    function DoGet(const Piece: string; out Content: string): Boolean; override;
    function DoExists(const Piece: string): Boolean; override;
    procedure DoDelete(const Piece: string); override;
    procedure DoCopy(const Source, Target: string); override;
    procedure DoStat(const Piece: string; out Bytes, Modified: Int64); override;
    procedure DoList(const Piece: string; Deep, Dirs: Boolean; Lines: TStringList); override;
    procedure DoMakeDir(const Piece: string); override;
    procedure DoDeleteDir(const Piece: string); override;
    procedure DoSetVisibility(const Piece, Visibility: string); override;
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
function AwsAuthorization(const Keys: TAwsKeys; const Method, CanonicalUri, Query: string; const Headers: array of string;
  const PayloadHash, AmzDate: string): string;
{ full query, with X-Amz-Signature, for a signed address. Query = extra parameters (response-content-type...) }
function AwsPresign(const Keys: TAwsKeys; const Method, CanonicalUri, Host: string; const Query: TStringArray;
  Seconds: Int64; const AmzDate: string): string;

implementation

uses
  Clermont.Encryption;

function Hex(const Text: string): string;
const
  Buffer: array[0..15] of Char = '0123456789abcdef';
var
  I: Integer;
begin
  Result := '';
  SetLength(Result, Length(Text) * 2);
  for I := 1 to Length(Text) do
  begin
    Result[I * 2 - 1] := Buffer[Ord(Text[I]) shr 4];
    Result[I * 2] := Buffer[Ord(Text[I]) and 15];
  end;
end;

function Sign(const Keys: TAwsKeys; const Canonical, AmzDate: string): string;
var
  Day, Text: string;
begin
  Day := Copy(AmzDate, 1, 8);
  Text := HashHmacBytes(Day, 'AWS4' + Keys.Secret);
  Text := HashHmacBytes(Keys.Region, Text);
  Text := HashHmacBytes(Keys.Service, Text);
  Text := HashHmacBytes('aws4_request', Text);
  Result := Hex(HashHmacBytes('AWS4-HMAC-SHA256'#10 + AmzDate + #10 + Day + '/' + Keys.Region + '/' + Keys.Service + '/aws4_request'#10 +
    Sha256Hex(Canonical), Text));
end;

function AwsAuthorization(const Keys: TAwsKeys; const Method, CanonicalUri, Query: string; const Headers: array of string;
  const PayloadHash, AmzDate: string): string;
var
  Lines, Names: string;
  Index: Integer;
begin
  Lines := '';
  Names := '';
  Index := 0;
  while Index < High(Headers) do
  begin
    Lines := Lines + Headers[Index] + ':' + Str.Squish(Headers[Index + 1]) + #10;
    if Names <> '' then Names := Names + ';';
    Names := Names + Headers[Index];
    Inc(Index, 2);
  end;
  Result := 'AWS4-HMAC-SHA256 Credential=' + Keys.Key + '/' + Copy(AmzDate, 1, 8) + '/' + Keys.Region + '/' + Keys.Service +
    '/aws4_request,SignedHeaders=' + Names + ',Signature=' +
    Sign(Keys, Method + #10 + CanonicalUri + #10 + Query + #10 + Lines + #10 + Names + #10 + PayloadHash, AmzDate);
end;

function SortedQuery(const Pairs: TStringArray): string;
var
  Lines: TStringList;
  I: Integer;
begin
  Result := '';
  Lines := TStringList.Create;
  try
    Lines.CaseSensitive := True;
    Lines.UseLocale := False;
    I := 0;
    while I < High(Pairs) do
    begin
      { #1 in place of = to sort by name and only then by value }
      Lines.Add(UrlEncode(Pairs[I]) + #1 + UrlEncode(Pairs[I + 1]));
      Inc(I, 2);
    end;
    Lines.Sort;
    for I := 0 to Lines.Count - 1 do
    begin
      if I > 0 then Result := Result + '&';
      Result := Result + StringReplace(Lines[I], #1, '=', []);
    end;
  finally
    Lines.Free;
  end;
end;

procedure Push(var Items: TStringArray; const Name, Value: string);
begin
  SetLength(Items, Length(Items) + 2);
  Items[High(Items) - 1] := Name;
  Items[High(Items)] := Value;
end;

function AwsPresign(const Keys: TAwsKeys; const Method, CanonicalUri, Host: string; const Query: TStringArray;
  Seconds: Int64; const AmzDate: string): string;
var
  Items: TStringArray;
begin
  if (Seconds < 1) or (Seconds > 604800) then raise EStorage.Create('A signed address is valid from 1 second to 7 days');
  Items := Copy(Query);
  Push(Items, 'X-Amz-Algorithm', 'AWS4-HMAC-SHA256');
  Push(Items, 'X-Amz-Credential', Keys.Key + '/' + Copy(AmzDate, 1, 8) + '/' + Keys.Region + '/' + Keys.Service + '/aws4_request');
  Push(Items, 'X-Amz-Date', AmzDate);
  Push(Items, 'X-Amz-Expires', IntToStr(Seconds));
  if Keys.Token <> '' then Push(Items, 'X-Amz-Security-Token', Keys.Token);
  Push(Items, 'X-Amz-SignedHeaders', 'host');
  Result := SortedQuery(Items);
  Result := Result + '&X-Amz-Signature=' +
    Sign(Keys, Method + #10 + CanonicalUri + #10 + Result + #10'host:' + Host + #10#10'host'#10'UNSIGNED-PAYLOAD', AmzDate);
end;

function HttpDate(const Text: string; out Moment: Carbon): Boolean;
begin
  { 'Wed, 21 Oct 2026 07:28:00 GMT' }
  Result := False;
  if Length(Text) < 29 then Exit;
  Result := Carbon.TryParse(Copy(Text, 13, 4) + '-' +
    Format('%.2d', [(Pos(Copy(Text, 9, 3), 'JanFebMarAprMayJunJulAugSepOctNovDec') + 2) div 3]) + '-' + Copy(Text, 6, 2) + ' ' + Copy(Text, 18, 8), Moment, 'UTC');
end;

{ ---------- listing XML ---------- }

function XmlText(const Text: string): string;
begin
  Result := StringReplace(Text, '&lt;', '<', [rfReplaceAll]);
  Result := StringReplace(Result, '&gt;', '>', [rfReplaceAll]);
  Result := StringReplace(Result, '&quot;', '"', [rfReplaceAll]);
  Result := StringReplace(Result, '&apos;', '''', [rfReplaceAll]);
  Result := StringReplace(Result, '&amp;', '&', [rfReplaceAll]);
end;

{ next <Tag>text</Tag> starting at Position }
function NextTag(const Xml, Tag: string; var Position: Integer; out Text: string): Boolean;
var
  Left, Right: Integer;
begin
  Left := Pos('<' + Tag + '>', Xml, Position);
  if Left = 0 then Exit(False);
  Inc(Left, Length(Tag) + 2);
  Right := Pos('</' + Tag + '>', Xml, Left);
  if Right = 0 then Exit(False);
  Text := Copy(Xml, Left, Right - Left);
  Position := Right + Length(Tag) + 3;
  Result := True;
end;

{ ---------- TS3Disk ---------- }

constructor TS3Disk.Create(const AName: string; const Settings: TDiskConfig);
var
  Endpoint, Scheme: string;
  Character: Char;
begin
  inherited Create(AName, Settings);
  if (Settings.Bucket = '') or (Settings.Key = '') or (Settings.Secret = '') then
    raise EStorage.Create('Disk ' + AName + ': provide bucket, key and secret');
  for Character in Settings.Bucket do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '.', '-', '_']) then raise EStorage.Create('Invalid bucket name');
  Endpoint := Settings.Endpoint;
  if Endpoint = '' then Endpoint := 'https://s3.' + Settings.Region + '.amazonaws.com';
  while (Endpoint <> '') and (Endpoint[Length(Endpoint)] = '/') do SetLength(Endpoint, Length(Endpoint) - 1);
  Scheme := Str.Before(Endpoint, '://');
  FHost := Str.After(Endpoint, '://');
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

function TS3Disk.KeyOf(const Piece: string): string;
begin
  if FConfig.Prefix = '' then Result := Piece
  else Result := Normalize(FConfig.Prefix) + '/' + Piece;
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

function TS3Disk.Call(const Method, Key, Query, Body: string; const Extra: array of string; out Response: TRawResponse): Boolean;
var
  RawRequest: TRawRequest;
  Lines: TStringList;
  Items: TStringArray;
  Uri, Hash, Date: string;
  I, Attempt: Integer;
begin
  Uri := FPathPrefix + '/' + EncodeKey(Key);
  Hash := Sha256Hex(Body);
  for Attempt := 1 to 3 do
  begin
    Date := AmzNow;
    Lines := TStringList.Create;
    try
      Lines.CaseSensitive := True;
      Lines.UseLocale := False;
      Lines.Add('host'#1 + FHost);
      Lines.Add('x-amz-content-sha256'#1 + Hash);
      Lines.Add('x-amz-date'#1 + Date);
      if FConfig.Token <> '' then Lines.Add('x-amz-security-token'#1 + FConfig.Token);
      I := 0;
      while I < High(Extra) do
      begin
        Lines.Add(Extra[I] + #1 + Extra[I + 1]);
        Inc(I, 2);
      end;
      Lines.Sort;
      Items := nil;
      RawRequest := NewRawRequest(Method, FBase + Uri);
      if Query <> '' then RawRequest.Url := RawRequest.Url + '?' + Query;
      for I := 0 to Lines.Count - 1 do
      begin
        Push(Items, Str.Before(Lines[I], #1), Str.After(Lines[I], #1));
        if Items[High(Items) - 1] = 'host' then Continue;
        RawRequest.Headers := RawRequest.Headers + Items[High(Items) - 1] + ': ' + Items[High(Items)] + #13#10;
      end;
    finally
      Lines.Free;
    end;
    RawRequest.Headers := RawRequest.Headers + 'Authorization: ' + AwsAuthorization(Keys, Method, Uri, Query, Items, Hash, Date);
    RawRequest.Body := Body;
    RawRequest.TimeoutMs := FConfig.TimeoutMs;
    RawRequest.MaxRedirects := 0;
    RawRequest.CaFile := FConfig.CaFile;
    Result := SendRaw(RawRequest, Response);
    { every operation here can be repeated safely }
    if Result and (Response.Status < 500) and (Response.Status <> 429) then Exit;
    if Attempt < 3 then Sleep(100 * Attempt * Attempt + Random(100));
  end;
end;

procedure Fail(const What: string; const Response: TRawResponse);
var
  Position: Integer;
  Code: string;
begin
  if Response.Status = 0 then raise EStorage.Create('S3: ' + What + ': ' + Response.Error);
  Position := 1;
  if not NextTag(Response.Body, 'Code', Position, Code) then Code := '';
  raise EStorage.Create('S3: ' + What + ': response ' + IntToStr(Response.Status) + ' ' + EscapeControls(System.Copy(Code, 1, 80)));
end;

procedure TS3Disk.Need(const Method, Key, Query, Body: string; const Extra: array of string; out Response: TRawResponse);
begin
  if not Call(Method, Key, Query, Body, Extra, Response) or (Response.Status < 200) or (Response.Status > 299) then Fail(Method + ' ' + Key, Response);
end;

function AclOf(const Value: string): string;
begin
  if Value = 'public' then Result := 'public-read' else Result := 'private';
end;

procedure TS3Disk.DoPut(const Piece, Content, Mime, Visibility: string);
var
  Response: TRawResponse;
  Value: string;
begin
  Value := Visibility;
  if (Value = '') and (FConfig.Visibility = 'public') then Value := 'public';
  { no ACL when private: several services (R2, new buckets) do not even accept the header }
  if Value = '' then Need('PUT', KeyOf(Piece), '', Content, ['content-type', Mime], Response)
  else Need('PUT', KeyOf(Piece), '', Content, ['content-type', Mime, 'x-amz-acl', AclOf(Value)], Response);
end;

function TS3Disk.DoGet(const Piece: string; out Content: string): Boolean;
var
  Response: TRawResponse;
begin
  Content := '';
  Result := Call('GET', KeyOf(Piece), '', '', [], Response);
  if Result and (Response.Status = 404) then Exit(False);
  if not Result or (Response.Status <> 200) then Fail('GET ' + Piece, Response);
  Content := Response.Body;
end;

function TS3Disk.DoExists(const Piece: string): Boolean;
var
  Response: TRawResponse;
begin
  if Call('HEAD', KeyOf(Piece), '', '', [], Response) then
  begin
    if Response.Status = 200 then Exit(True);
    if Response.Status = 404 then Exit(False);
  end;
  Fail('HEAD ' + Piece, Response);
  Result := False;
end;

procedure TS3Disk.DoDelete(const Piece: string);
var
  Response: TRawResponse;
begin
  Need('DELETE', KeyOf(Piece), '', '', [], Response);
end;

procedure TS3Disk.DoCopy(const Source, Target: string);
var
  Response: TRawResponse;
begin
  Need('PUT', KeyOf(Target), '', '', ['x-amz-copy-source', '/' + FConfig.Bucket + '/' + EncodeKey(KeyOf(Source))], Response);
  { AWS may answer 200 with the error in the body }
  if Pos('<Error>', Response.Body) > 0 then
  begin
    Response.Status := 500;
    Fail('COPY ' + Source, Response);
  end;
end;

procedure TS3Disk.DoStat(const Piece: string; out Bytes, Modified: Int64);
var
  Response: TRawResponse;
  Moment: Carbon;
begin
  Need('HEAD', KeyOf(Piece), '', '', [], Response);
  Bytes := StrToInt64Def(FindHeader(Response.Headers, 'Content-Length'), 0);
  Modified := 0;
  { Wed, 21 Oct 2026 07:28:00 GMT }
  if HttpDate(FindHeader(Response.Headers, 'Last-Modified'), Moment) then Modified := Moment.Timestamp;
end;

procedure TS3Disk.DoList(const Piece: string; Deep, Dirs: Boolean; Lines: TStringList);
var
  Items: TStringArray;
  Response: TRawResponse;
  Token, Prefix, Item, Text, Key, Dir: string;
  Pos_, Inner, I: Integer;
begin
  Prefix := KeyOf(Piece);
  if Prefix <> '' then Prefix := Str.Finish(Prefix, '/');
  Token := '';
  repeat
    Items := nil;
    Push(Items, 'list-type', '2');
    Push(Items, 'encoding-type', 'url');
    if Prefix <> '' then Push(Items, 'prefix', Prefix);
    if not Deep then Push(Items, 'delimiter', '/');
    if Token <> '' then Push(Items, 'continuation-token', Token);
    Need('GET', '', SortedQuery(Items), '', [], Response);
    Pos_ := 1;
    while NextTag(Response.Body, 'Contents', Pos_, Item) do
    begin
      Inner := 1;
      if not NextTag(Item, 'Key', Inner, Text) then Continue;
      Key := UrlDecode(XmlText(Text));
      if not Dirs then
      begin
        if Key[Length(Key)] <> '/' then Lines.Add(PathOfKey(Key));
        Continue;
      end;
      { folders do not exist in S3: they are derived from the names }
      for I := Length(Prefix) + 1 to Length(Key) do
        if Key[I] = '/' then
        begin
          Dir := PathOfKey(System.Copy(Key, 1, I - 1));
          if Lines.IndexOf(Dir) < 0 then Lines.Add(Dir);
        end;
    end;
    if Dirs and not Deep then
    begin
      Pos_ := 1;
      while NextTag(Response.Body, 'CommonPrefixes', Pos_, Item) do
      begin
        Inner := 1;
        if not NextTag(Item, 'Prefix', Inner, Text) then Continue;
        Dir := PathOfKey(Str.ChopEnd(UrlDecode(XmlText(Text)), '/'));
        if Lines.IndexOf(Dir) < 0 then Lines.Add(Dir);
      end;
    end;
    Token := '';
    Pos_ := 1;
    if NextTag(Response.Body, 'IsTruncated', Pos_, Text) and (Text = 'true') then
    begin
      Pos_ := 1;
      if not NextTag(Response.Body, 'NextContinuationToken', Pos_, Token) then Token := '';
      Token := XmlText(Token);
    end;
  until Token = '';
end;

procedure TS3Disk.DoMakeDir(const Piece: string);
var
  Response: TRawResponse;
begin
  Need('PUT', KeyOf(Piece) + '/', '', '', [], Response);
end;

procedure TS3Disk.DoDeleteDir(const Piece: string);
var
  Lines: TStringList;
  Response: TRawResponse;
  I: Integer;
begin
  Lines := TStringList.Create;
  try
    DoList(Piece, True, False, Lines);
    for I := 0 to Lines.Count - 1 do DoDelete(Lines[I]);
    Lines.Clear;
    DoList(Piece, True, True, Lines);
    for I := 0 to Lines.Count - 1 do Need('DELETE', KeyOf(Lines[I]) + '/', '', '', [], Response);
    Need('DELETE', KeyOf(Piece) + '/', '', '', [], Response);
  finally
    Lines.Free;
  end;
end;

procedure TS3Disk.DoSetVisibility(const Piece, Visibility: string);
var
  Response: TRawResponse;
begin
  Need('PUT', KeyOf(Piece), 'acl=', '', ['x-amz-acl', AclOf(Visibility)], Response);
end;

function TS3Disk.GetVisibility(const FileName: string): string;
var
  Response: TRawResponse;
begin
  Need('GET', KeyOf(Normalize(FileName)), 'acl=', '', [], Response);
  if Pos('groups/global/AllUsers', Response.Body) > 0 then Result := 'public' else Result := 'private';
end;

function TS3Disk.MimeType(const FileName: string): string;
var
  Response: TRawResponse;
begin
  Need('HEAD', KeyOf(Normalize(FileName)), '', '', [], Response);
  Result := FindHeader(Response.Headers, 'Content-Type');
end;

function TS3Disk.Url(const FileName: string): string;
begin
  if FConfig.Url <> '' then Exit(FConfig.Url + '/' + EncodeKey(KeyOf(Normalize(FileName))));
  Result := FBase + FPathPrefix + '/' + EncodeKey(KeyOf(Normalize(FileName)));
end;

function Presigned(Disk: TS3Disk; const Method, FileName: string; const Expires: Carbon; const Options: array of string): string;
var
  Uri: string;
  Items: TStringArray;
  Index: Integer;
begin
  Uri := Disk.FPathPrefix + '/' + EncodeKey(Disk.KeyOf(TDisk.Normalize(FileName)));
  Items := nil;
  Index := 0;
  while Index < High(Options) do
  begin
    Push(Items, Options[Index], Options[Index + 1]);
    Inc(Index, 2);
  end;
  Result := Disk.FBase + Uri + '?' + AwsPresign(Disk.Keys, Method, Uri, Disk.FHost, Items, Carbon.Now.DiffInSeconds(Expires), AmzNow);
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
