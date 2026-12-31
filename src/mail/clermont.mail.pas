{ Mail: Mail.ToAddress('anna@x.com').Send(TWelcome.Create)
  (`to` is a reserved word: here it is ToAddress). Transports: smtp, log, array. }
unit Clermont.Mail;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts;

type
  { invalid address or header, incomplete message }
  EMail = class(Exception);
  { the server refused or dropped. Permanent = 5xx: trying again does not help }
  EMailTransport = class(EMail)
  public
    Permanent: Boolean;
  end;

  TMailConfig = record
    { smtp, log or array }
    Transport: string;
    Host, Username, Password: string;
    Port: Word;
    { '' = use STARTTLS if the server offers it; 'tls' = require STARTTLS; 'smtps' = TLS from the start (465); 'none' = no TLS }
    Encryption: string;
    Insecure: Boolean;  { does not check the certificate }
    CaFile: string;
    { allows sending the password without TLS to a server other than this machine }
    AllowPlainAuth: Boolean;
    EhloDomain: string;
    TimeoutMs: Integer;
    FromAddress, FromName: string;
    { if set, all mail goes only to this address (staging) }
    AlwaysTo: string;
  end;

  TMailAddress = record
    Address, Name: string;
  end;
  TMailAddresses = array of TMailAddress;

  { finished message: envelope and MIME }
  TOutgoing = record
    From: string;
    Recipients: TStringArray;
    Data: string;
  end;

  { Inheritance and a Build method:
      procedure TWelcome.Build;
      begin
        Subject('Welcome').Html('<h1>Hi</h1>').Attach('manual.pdf', Content);
      end; }
  TMailable = class(TManaged)
  private
    FBuilt: Boolean;
    FFrom: TMailAddress;
    FTo, FCc, FBcc, FReplyTo: TMailAddresses;
    FSubject, FHtml, FText: string;
    FFiles: array of record Name, Content, Mime, Cid: string; end;
    FHeaders: array of record Name, Value: string; end;
    procedure Compose;
  public
    { fills in the message; called once, when it is sent }
    procedure Build; virtual;
    function From(const Address: string; const Name: string = ''): TMailable;
    function ToAddress(const Address: string; const Name: string = ''): TMailable;
    function Cc(const Address: string; const Name: string = ''): TMailable;
    { receives it, but is not shown to anyone }
    function Bcc(const Address: string; const Name: string = ''): TMailable;
    function ReplyTo(const Address: string; const Name: string = ''): TMailable;
    function Subject(const Text: string): TMailable;
    function Html(const Content: string): TMailable;
    { without Text, the plain text is taken from the HTML }
    function Text(const Content: string): TMailable;
    function Attach(const FileName, Content: string; const Mime: string = ''): TMailable;
    { reads a file from the server }
    function AttachFile(const Path: string; const FileName: string = ''): TMailable;
    { image inside the HTML: <img src="cid:logo"> }
    function Embed(const Cid, FileName, Content: string; const Mime: string = ''): TMailable;
    function Header(const Name, Value: string): TMailable;
    { full MIME, as it would be sent }
    function Render: string;
    function HasTo(const Address: string): Boolean;
    property SubjectText: string read FSubject;
    property HtmlBody: string read FHtml;
    property TextBody: string read FText;
  end;
  TMailableClass = class of TMailable;

  TPendingMail = class;

  { message kept by the array transport (Mail.Fake) }
  TSentMail = record
    MailableClass: string;
    Subject: string;
    Queued: Boolean;
    Message: TOutgoing;
  end;

  { receives the text that Mail.SendPayload understands; the queue stores it and the worker sends it. DelaySeconds = 0: as soon as possible }
  TMailQueueHook = procedure(const Payload, Queue: string; DelaySeconds: Int64);

  TMailer = class
  private
    FName: string;
    FConfig: TMailConfig;
    FLock: TRTLCriticalSection;
    FSent: array of TSentMail;
    procedure Deliver(const M: TOutgoing; const Cls, Subj: string; Queued: Boolean);
    procedure Smtp(const M: TOutgoing);
    procedure Keep(const M: TOutgoing; const Cls, Subj: string; Queued: Boolean);
    function MakeOutgoing(M: TMailable): TOutgoing;
    function Count_(const Cls: string; Queued: Boolean): Integer;
  public
    constructor Create(const AName: string; const Settings: TMailConfig);
    destructor Destroy; override;
    { Mail.ToAddress('a@x.com').Cc('b@x.com').Send(...). Needs a scope }
    function ToAddress(const Address: string; const Name: string = ''): TPendingMail;
    function Cc(const Address: string; const Name: string = ''): TPendingMail;
    function Bcc(const Address: string; const Name: string = ''): TPendingMail;
    { the message itself already says who it is for }
    procedure Send(M: TMailable);
    { through the queue, if one is attached to MailQueueHook; otherwise, sends now }
    procedure Queue(M: TMailable; const QueueName: string = 'default');
    procedure Later(DelaySeconds: Int64; M: TMailable; const QueueName: string = 'default');
    { text only }
    procedure Raw(const Address, Subject, Text: string);
    { called by the worker with what Queue stored }
    procedure SendPayload(const Payload: string);

    { another configured mailer }
    function Mailer(const AName: string): TMailer;
    procedure AddMailer(const AName: string; const Settings: TMailConfig);
    procedure SetDefault(const AName: string);
    { MAIL_MAILER (log), MAIL_HOST, MAIL_PORT, MAIL_USERNAME, MAIL_PASSWORD, MAIL_SCHEME or MAIL_ENCRYPTION, MAIL_FROM_ADDRESS,
      MAIL_FROM_NAME, MAIL_EHLO_DOMAIN. Creates smtp, log and array }
    procedure ConfigureFromEnv;

    { tests: nothing goes out; Unfake goes back to normal }
    procedure Fake;
    procedure Unfake;
    function Sent: Integer;
    function SentItem(Index: Integer): TSentMail;
    procedure AssertSent(Cls: TMailableClass; Times: Integer = -1);
    procedure AssertNotSent(Cls: TMailableClass);
    procedure AssertQueued(Cls: TMailableClass; Times: Integer = -1);
    procedure AssertNothingSent;
    procedure ClearSent;
    property Config: TMailConfig read FConfig;
    property Name: string read FName;
  end;

  TPendingMail = class(TManaged)
  private
    FMailer: TMailer;
    FTo, FCc, FBcc: TMailAddresses;
    procedure Fill(M: TMailable);
  public
    function ToAddress(const Address: string; const Name: string = ''): TPendingMail;
    function Cc(const Address: string; const Name: string = ''): TPendingMail;
    function Bcc(const Address: string; const Name: string = ''): TPendingMail;
    procedure Send(M: TMailable);
    procedure Queue(M: TMailable; const QueueName: string = 'default');
    procedure Later(DelaySeconds: Int64; M: TMailable; const QueueName: string = 'default');
  end;

var
  { attached by the queue module }
  MailQueueHook: TMailQueueHook = nil;

function Mail: TMailer;
function DefaultMailConfig(const Transport: string): TMailConfig;
{ raises EMail if it is not a simple address: user@domain, ASCII only }
procedure CheckMailAddress(const Address: string);

implementation

uses
  mormot.core.base, mormot.net.sock, mormot.lib.openssl11, Clermont.Support, Clermont.Log, Clermont.Storage;

const
  Crlf = #13#10;

var
  Mailers: array of TMailer;
  Default_, Faked: TMailer;

function Mail: TMailer;
begin
  if Faked <> nil then Result := Faked else Result := Default_;
end;

function DefaultMailConfig(const Transport: string): TMailConfig;
begin
  Result := Default(TMailConfig);
  Result.Transport := Transport;
  Result.Host := '127.0.0.1';
  Result.Port := 2525;
  Result.TimeoutMs := 30000;
  Result.EhloDomain := 'localhost';
  Result.FromAddress := 'hello@example.com';
  Result.FromName := 'Example';
end;

{ ---------- addresses and headers ---------- }

procedure CheckMailAddress(const Address: string);
var
  I, At: Integer;
  Good: Boolean;
begin
  At := 0;
  Good := (Length(Address) >= 3) and (Length(Address) <= 254);
  for I := 1 to Length(Address) do
    case Address[I] of
      '@': if At = 0 then At := I else Good := False;
      'a'..'z', 'A'..'Z', '0'..'9', '-', '.': ;
      '!', '#', '$', '%', '&', '''', '*', '+', '/', '=', '?', '^', '_', '`', '{', '|', '}', '~':
        if At > 0 then Good := False;
    else
      Good := False;
    end;
  if Good then
    Good := (At > 1) and (At <= 65) and (At < Length(Address)) and not (Address[1] in ['.', '-']) and (Address[At - 1] <> '.') and
      not (Address[At + 1] in ['.', '-']) and not (Address[Length(Address)] in ['.', '-']) and (Pos('..', Address) = 0);
  if not Good then raise EMail.Create('Invalid email address: ' + EscapeControls(Copy(Address, 1, 100)));
end;

{ a line break in outside text would create headers (e.g. Bcc) }
function OneLine(const S: string): string;
var
  I: Integer;
begin
  Result := ValidUtf8(S);
  for I := 1 to Length(Result) do
    if Result[I] in [#0..#31, #127] then Result[I] := ' ';
  Result := Trim(Result);
end;

{ RFC 2047: chunks of up to 75 characters, without splitting a character }
function EncodeWord(const S: string; Column: Integer): string;
var
  I, From, Room: Integer;
  First: Boolean;
begin
  Result := '';
  From := 1;
  First := True;
  while From <= Length(S) do
  begin
    Room := 42;
    if First and (Column > 7) then Room := (75 - Column - 12) div 4 * 3;
    if Room < 6 then Room := 6;
    if Room > 42 then Room := 42;
    I := From + Room;
    if I > Length(S) then I := Length(S) + 1
    else
      while (I > From + 1) and (Ord(S[I]) and $C0 = $80) do Dec(I);
    if not First then Result := Result + Crlf + ' ';
    Result := Result + '=?utf-8?B?' + Str.ToBase64(Copy(S, From, I - From)) + '?=';
    First := False;
    From := I;
  end;
end;

{ free text (Subject). Column = how much of the line is already used }
function HeaderText(const S: string; Column: Integer): string;
var
  T, Word_: string;
  Col: Integer;
begin
  T := OneLine(S);
  if not Str.IsAscii(T) or (Pos('=?', T) > 0) then Exit(EncodeWord(T, Column));
  { ASCII: folds at spaces }
  if Column + Length(T) <= 76 then Exit(T);
  Result := '';
  Col := Column;
  for Word_ in T.Split([' ']) do
  begin
    if Length(Word_) > 900 then Exit(EncodeWord(T, Column));
    if (Result <> '') and (Col + 1 + Length(Word_) > 76) then
    begin
      Result := Result + Crlf + ' ' + Word_;
      Col := 1 + Length(Word_);
    end
    else
    begin
      if Result <> '' then Result := Result + ' ';
      Result := Result + Word_;
      Inc(Col, 1 + Length(Word_));
    end;
  end;
end;

function AddressText(const A: TMailAddress; Column: Integer): string;
var
  N: string;
  I: Integer;
  Plain: Boolean;
begin
  N := OneLine(A.Name);
  if N = '' then Exit(A.Address);
  if not Str.IsAscii(N) or (Pos('=?', N) > 0) or (Length(N) > 60) then N := EncodeWord(N, Column)
  else
  begin
    Plain := True;
    for I := 1 to Length(N) do
      if not (N[I] in ['a'..'z', 'A'..'Z', '0'..'9', ' ', '-', '_']) then Plain := False;
    if not Plain then
      N := '"' + StringReplace(StringReplace(N, '\', '\\', [rfReplaceAll]), '"', '\"', [rfReplaceAll]) + '"';
  end;
  Result := N + ' <' + A.Address + '>';
end;

function AddressList(const Name: string; const L: TMailAddresses): string;
var
  I: Integer;
begin
  Result := '';
  if Length(L) = 0 then Exit;
  for I := 0 to High(L) do
  begin
    if I > 0 then Result := Result + ',' + Crlf + ' ';
    Result := Result + AddressText(L[I], Length(Name) + 2);
  end;
  Result := Name + ': ' + Result + Crlf;
end;

procedure AddAddress(var L: TMailAddresses; const Address, Name: string);
begin
  CheckMailAddress(Address);
  SetLength(L, Length(L) + 1);
  L[High(L)].Address := Address;
  L[High(L)].Name := Name;
end;

function Base64Lines(const S: string): string;
var
  B: string;
  I, D, N: Integer;
begin
  B := Str.ToBase64(S);
  if B = '' then Exit('');
  Result := '';
  SetLength(Result, Length(B) + (Length(B) + 75) div 76 * 2);
  I := 1;
  D := 1;
  while I <= Length(B) do
  begin
    N := Length(B) - I + 1;
    if N > 76 then N := 76;
    Move(B[I], Result[D], N);
    Inc(D, N);
    Result[D] := #13;
    Result[D + 1] := #10;
    Inc(D, 2);
    Inc(I, N);
  end;
end;

{ text with #13#10 line breaks }
function CanonText(const S: string): string;
begin
  Result := StringReplace(S, #13#10, #10, [rfReplaceAll]);
  Result := StringReplace(Result, #13, #10, [rfReplaceAll]);
  Result := StringReplace(Result, #10, #13#10, [rfReplaceAll]);
end;

{ simple version of the HTML for people who read mail as text }
function HtmlToText(const Html: string): string;
var
  I, E: Integer;
  Tag, Entity, Low: string;
  W: TJsonWriter;
begin
  W.Buf := '';
  W.Len := 0;
  Low := LowerCase(Html);
  I := 1;
  while I <= Length(Html) do
  begin
    if Html[I] = '<' then
    begin
      E := Pos('>', Html, I);
      if E = 0 then Break;
      Tag := Copy(Low, I + 1, E - I - 1);
      if Str.StartsWith(Tag, ['style', 'script', 'head', 'title']) then
      begin
        Tag := '</' + Str.Before(Tag + ' ', ' ');
        E := Pos(Tag, Low, E);
        if E = 0 then Break;
        E := Pos('>', Html, E);
        if E = 0 then Break;
      end
      else if Str.StartsWith(Tag, ['br', '/p', '/div', '/h', '/li', '/tr', '/table', 'li']) then
        if Str.StartsWith(Tag, 'li') and not Str.StartsWith(Tag, 'link') then W.Raw('- ', 2) else W.Ch(#10);
      I := E + 1;
      Continue;
    end;
    if Html[I] = '&' then
    begin
      E := I + 1;
      while (E <= Length(Html)) and (E - I < 10) and (Html[E] <> ';') do Inc(E);
      if (E <= Length(Html)) and (E - I < 10) then
      begin
        Entity := Copy(Low, I + 1, E - I - 1);
        case Entity of
          'amp': W.Ch('&');
          'lt': W.Ch('<');
          'gt': W.Ch('>');
          'quot': W.Ch('"');
          '#39', 'apos': W.Ch('''');
          'nbsp': W.Ch(' ');
        else
          W.Add(Copy(Html, I, E - I + 1));
        end;
        I := E + 1;
        Continue;
      end;
    end;
    if Html[I] in [#13, #10, #9] then W.Ch(' ') else W.Ch(Html[I]);
    Inc(I);
  end;
  Result := '';
  for Tag in W.Done.Split([#10]) do
    if (Trim(Tag) <> '') or not Str.EndsWith(Result, #10#10) then Result := Result + Str.Squish(Tag) + #10;
  Result := Trim(Result);
end;

{ ---------- TMailable ---------- }

procedure TMailable.Build;
begin
end;

procedure TMailable.Compose;
begin
  if FBuilt then Exit;
  FBuilt := True;
  Build;
end;

function TMailable.From(const Address, Name: string): TMailable;
begin
  CheckMailAddress(Address);
  FFrom.Address := Address;
  FFrom.Name := Name;
  Result := Self;
end;

function TMailable.ToAddress(const Address, Name: string): TMailable;
begin
  AddAddress(FTo, Address, Name);
  Result := Self;
end;

function TMailable.Cc(const Address, Name: string): TMailable;
begin
  AddAddress(FCc, Address, Name);
  Result := Self;
end;

function TMailable.Bcc(const Address, Name: string): TMailable;
begin
  AddAddress(FBcc, Address, Name);
  Result := Self;
end;

function TMailable.ReplyTo(const Address, Name: string): TMailable;
begin
  AddAddress(FReplyTo, Address, Name);
  Result := Self;
end;

function TMailable.Subject(const Text: string): TMailable;
begin
  FSubject := OneLine(Text);
  Result := Self;
end;

function TMailable.Html(const Content: string): TMailable;
begin
  FHtml := Content;
  Result := Self;
end;

function TMailable.Text(const Content: string): TMailable;
begin
  FText := Content;
  Result := Self;
end;

function TMailable.Embed(const Cid, FileName, Content, Mime: string): TMailable;
var
  C: Char;
begin
  for C in Cid do
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_', '.', '@']) then raise EMail.Create('Invalid image identifier');
  for C in Mime do
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '-', '+', '.', '/']) then raise EMail.Create('Invalid attachment type');
  SetLength(FFiles, Length(FFiles) + 1);
  FFiles[High(FFiles)].Name := OneLine(ExtractFileName(FileName));
  FFiles[High(FFiles)].Content := Content;
  FFiles[High(FFiles)].Mime := Mime;
  if Mime = '' then FFiles[High(FFiles)].Mime := MimeOfName(FileName);
  FFiles[High(FFiles)].Cid := Cid;
  Result := Self;
end;

function TMailable.Attach(const FileName, Content, Mime: string): TMailable;
begin
  Result := Embed('', FileName, Content, Mime);
end;

function TMailable.AttachFile(const Path, FileName: string): TMailable;
var
  F: TFileStream;
  S, N: string;
begin
  F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    S := '';
    SetLength(S, F.Size);
    if S <> '' then F.ReadBuffer(S[1], Length(S));
  finally
    F.Free;
  end;
  N := FileName;
  if N = '' then N := ExtractFileName(Path);
  Result := Attach(N, S);
end;

function TMailable.Header(const Name, Value: string): TMailable;
const
  Taken: array[0..13] of string = ('from', 'to', 'cc', 'bcc', 'reply-to', 'subject', 'date', 'message-id', 'mime-version',
    'content-type', 'content-transfer-encoding', 'content-disposition', 'sender', 'return-path');
var
  C: Char;
  I: Integer;
begin
  if Name = '' then raise EMail.Create('Header without a name');
  for C in Name do
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '-']) then raise EMail.Create('Invalid header name');
  for I := 0 to High(Taken) do
    if Taken[I] = LowerCase(Name) then raise EMail.Create('Use the dedicated method for ' + Name);
  SetLength(FHeaders, Length(FHeaders) + 1);
  FHeaders[High(FHeaders)].Name := Name;
  FHeaders[High(FHeaders)].Value := Value;
  Result := Self;
end;

function TMailable.HasTo(const Address: string): Boolean;
var
  I: Integer;
begin
  Compose;
  for I := 0 to High(FTo) do
    if CompareText(FTo[I].Address, Address) = 0 then Exit(True);
  Result := False;
end;

{ file name: RFC 2231 in Content-Disposition; in Content-Type, RFC 2047, which is what Outlook reads }
function FileParam(const Param, FileName: string): string;
const
  Hex: array[0..15] of Char = '0123456789ABCDEF';
var
  Enc, N: string;
  I: Integer;
begin
  N := FileName;
  if N = '' then N := 'attachment';
  Result := ';' + Crlf + ' ' + Param;
  if Str.IsAscii(N) and (Pos('"', N) = 0) and (Pos('\', N) = 0) and (Pos('=?', N) = 0) then Exit(Result + '="' + N + '"');
  if Param = 'name' then Exit(Result + '="' + EncodeWord(N, 8) + '"');
  Enc := '';
  for I := 1 to Length(N) do
    if N[I] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '.', '_'] then Enc := Enc + N[I]
    else Enc := Enc + '%' + Hex[Ord(N[I]) shr 4] + Hex[Ord(N[I]) and 15];
  Result := Result + '*=utf-8''''' + Enc;
end;

function TMailable.Render: string;
var
  Body, H, Domain: string;
  I: Integer;
  HasInline, HasAttach: Boolean;

  function Multi(const Kind, Parts, Mark: string): string;
  begin
    Result := 'Content-Type: multipart/' + Kind + ';' + Crlf + ' boundary="' + Mark + '"' + Crlf + Crlf + Parts + '--' + Mark + '--' + Crlf;
  end;

  function TextPart(const Kind, Content: string): string;
  begin
    Result := 'Content-Type: text/' + Kind + '; charset=utf-8' + Crlf + 'Content-Transfer-Encoding: base64' + Crlf + Crlf +
      Base64Lines(CanonText(ValidUtf8(Content)));
  end;

  function Files(Inline_: Boolean; const Mark: string): string;
  var
    J: Integer;
  begin
    Result := '';
    for J := 0 to High(FFiles) do
      if (FFiles[J].Cid <> '') = Inline_ then
      begin
        Result := Result + '--' + Mark + Crlf + 'Content-Type: ' + FFiles[J].Mime + FileParam('name', FFiles[J].Name) + Crlf +
          'Content-Transfer-Encoding: base64' + Crlf;
        if Inline_ then Result := Result + 'Content-ID: <' + FFiles[J].Cid + '>' + Crlf + 'Content-Disposition: inline'
        else Result := Result + 'Content-Disposition: attachment';
        Result := Result + FileParam('filename', FFiles[J].Name) + Crlf + Crlf + Base64Lines(FFiles[J].Content);
      end;
  end;

  function Mark: string;
  begin
    Result := '=_fw_' + Str.Random(28);
  end;

var
  M, Plain: string;
begin
  Compose;
  if FFrom.Address = '' then raise EMail.Create('Email without a sender');
  if (FHtml = '') and (FText = '') then raise EMail.Create('Email without content: use Html or Text');
  if Length(FTo) + Length(FCc) + Length(FBcc) = 0 then raise EMail.Create('Email without a recipient');
  HasInline := False;
  HasAttach := False;
  for I := 0 to High(FFiles) do
    if FFiles[I].Cid <> '' then HasInline := True else HasAttach := True;

  if FHtml = '' then Body := TextPart('plain', FText)
  else
  begin
    Body := TextPart('html', FHtml);
    if HasInline then
    begin
      M := Mark;
      Body := Multi('related', '--' + M + Crlf + Body + Files(True, M), M);
    end;
    Plain := FText;
    if Plain = '' then Plain := HtmlToText(FHtml);
    M := Mark;
    Body := Multi('alternative', '--' + M + Crlf + TextPart('plain', Plain) + '--' + M + Crlf + Body, M);
  end;
  if HasAttach then
  begin
    M := Mark;
    Body := Multi('mixed', '--' + M + Crlf + Body + Files(False, M), M);
  end;

  Domain := Str.After(FFrom.Address, '@');
  H := 'From: ' + AddressText(FFrom, 6) + Crlf + AddressList('To', FTo) + AddressList('Cc', FCc) + AddressList('Reply-To', FReplyTo);
  if (Length(FTo) = 0) and (Length(FCc) = 0) then H := H + 'To: undisclosed-recipients:;' + Crlf;
  H := H + 'Subject: ' + HeaderText(FSubject, 9) + Crlf + 'Date: ' + Carbon.Now.Format('D, d M Y H:i:s O') + Crlf +
    'Message-ID: <' + LowerCase(Str.Ulid) + '@' + Domain + '>' + Crlf;
  for I := 0 to High(FHeaders) do
    H := H + FHeaders[I].Name + ': ' + HeaderText(FHeaders[I].Value, Length(FHeaders[I].Name) + 2) + Crlf;
  Result := H + 'MIME-Version: 1.0' + Crlf + Body;
end;

{ ---------- SMTP ---------- }

type
  TSmtp = class
  private
    FSock: TCrtSocket;
    FIn: array[0..4095] of Char;
    FPos, FLen: Integer;
    FSaid: string; { last response }
    FCaps: string;
    FTimeoutMs: Integer;
    FDeadline: QWord; { for the whole response: each read has its own limit, and a server may drip one letter at a time }
    function ReadLine: string;
    function ReadCode: Integer;
    procedure Line(const S: string);
    procedure Refuse(const What: string; Code: Integer);
    procedure Expect(const What: string; Code, Low, High_: Integer);
    procedure Ehlo(const Domain: string);
    procedure Login(const C: TMailConfig);
  public
    destructor Destroy; override;
    procedure Run(const C: TMailConfig; const M: TOutgoing);
  end;

procedure Lost(const Msg: string);
begin
  raise EMailTransport.Create(Msg);
end;

destructor TSmtp.Destroy;
begin
  FSock.Free;
  inherited Destroy;
end;

function TSmtp.ReadLine: string;
begin
  Result := '';
  repeat
    if FPos >= FLen then
    begin
      if GetTickCount64 > FDeadline then Lost('The mail server took too long');
      FPos := 0;
      FLen := SizeOf(FIn);
      if not FSock.TrySockRecv(@FIn, FLen, True) or (FLen <= 0) then
      begin
        FLen := 0;
        Lost('The mail server closed the connection or took too long');
      end;
    end;
    Result := Result + FIn[FPos];
    Inc(FPos);
    if Length(Result) > 4096 then Lost('Invalid response from the mail server');
  until Result[Length(Result)] = #10;
  Result := TrimRight(Result);
end;

function TSmtp.ReadCode: Integer;
var
  L: string;
begin
  FSaid := '';
  FDeadline := GetTickCount64 + QWord(FTimeoutMs);
  repeat
    L := ReadLine;
    if not TryStrToInt(Copy(L, 1, 3), Result) then Lost('Invalid response from the mail server');
    FSaid := FSaid + Copy(L, 5, MaxInt) + #10;
    if Length(FSaid) > 65536 then Lost('Invalid response from the mail server');
  until (Length(L) < 4) or (L[4] <> '-');
end;

procedure TSmtp.Line(const S: string);
begin
  if not FSock.TrySndLow(PChar(S + Crlf), Length(S) + 2) then Lost('The connection to the mail server dropped');
end;

procedure TSmtp.Refuse(const What: string; Code: Integer);
var
  E: EMailTransport;
begin
  E := EMailTransport.Create('The mail server refused ' + What + ': ' + IntToStr(Code) + ' ' + EscapeControls(Str.Limit(Trim(FSaid), 200)));
  E.Permanent := Code >= 500;
  raise E;
end;

procedure TSmtp.Expect(const What: string; Code, Low, High_: Integer);
begin
  if (Code < Low) or (Code > High_) then Refuse(What, Code);
end;

procedure TSmtp.Ehlo(const Domain: string);
var
  C: Integer;
begin
  Line('EHLO ' + Domain);
  C := ReadCode;
  if C >= 500 then
  begin
    Line('HELO ' + Domain);
    C := ReadCode;
    FSaid := '';
  end;
  Expect('the greeting', C, 200, 299);
  FCaps := #10 + UpperCase(FSaid);
end;

procedure TSmtp.Login(const C: TMailConfig);
var
  Caps: string;
  Code: Integer;
begin
  Caps := StringReplace(Str.Before(Str.After(FCaps, #10'AUTH'), #10), '=', ' ', []) + ' ';
  if Pos(#10'AUTH', FCaps) = 0 then Caps := '';
  if (Pos(' PLAIN ', Caps) > 0) or (Caps = '') then
  begin
    Line('AUTH PLAIN ' + Str.ToBase64(#0 + C.Username + #0 + C.Password));
    Code := ReadCode;
  end
  else if Pos(' LOGIN ', Caps) > 0 then
  begin
    Line('AUTH LOGIN');
    Expect('the login', ReadCode, 334, 334);
    Line(Str.ToBase64(C.Username));
    Expect('the login', ReadCode, 334, 334);
    Line(Str.ToBase64(C.Password));
    Code := ReadCode;
  end
  else
    raise EMail.Create('The mail server accepts neither AUTH PLAIN nor LOGIN');
  Expect('the username and password', Code, 200, 299);
end;

{ a dot at the start of a line is doubled; the message ends with a dot on its own }
function DotStuff(const S: string): string;
begin
  Result := StringReplace(S, #13#10'.', #13#10'..', [rfReplaceAll]);
  if (Result <> '') and (Result[1] = '.') then Result := '.' + Result;
  if not Str.EndsWith(Result, Crlf) then Result := Result + Crlf;
end;

function IsLocal(const Host: string): Boolean;
begin
  Result := (Host = 'localhost') or (Host = '::1') or Str.StartsWith(Host, '127.');
end;

procedure TSmtp.Run(const C: TMailConfig; const M: TOutgoing);
var
  I: Integer;
  Secure: Boolean;

  procedure StartTls;
  begin
    FSock.TLS.IgnoreCertificateErrors := C.Insecure;
    FSock.TLS.CACertificatesFile := C.CaFile;
    try
      FSock.DoTlsAfter(cstaConnect);
    except
      on E: Exception do Lost('TLS failure with ' + C.Host + ': ' + E.Message);
    end;
    Secure := True;
  end;

begin
  Secure := False;
  FTimeoutMs := C.TimeoutMs;
  try
    FSock := TCrtSocket.Open(C.Host, IntToStr(C.Port), nlTcp, C.TimeoutMs);
  except
    on E: Exception do Lost('Failed to connect to the mail server ' + C.Host + ':' + IntToStr(C.Port) + ': ' + E.Message);
  end;
  if C.Encryption = 'smtps' then StartTls;
  Expect('the connection', ReadCode, 200, 299);
  Ehlo(C.EhloDomain);
  if not Secure and (C.Encryption <> 'none') then
    if Pos(#10'STARTTLS', FCaps) > 0 then
    begin
      Line('STARTTLS');
      Expect('STARTTLS', ReadCode, 220, 220);
      { anything already received in plain text must not count after TLS }
      if FPos < FLen then Lost('Unexpected response during STARTTLS');
      StartTls;
      Ehlo(C.EhloDomain);
    end
    else if C.Encryption = 'tls' then
      raise EMail.Create('The mail server does not offer STARTTLS and the configuration requires TLS');
  if C.Username <> '' then
  begin
    if not Secure and not C.AllowPlainAuth and not IsLocal(C.Host) then
      raise EMail.Create('The mail password is not sent without TLS to ' + C.Host + '. Set MAIL_SCHEME or AllowPlainAuth');
    Login(C);
  end;
  Line('MAIL FROM:<' + M.From + '>');
  Expect('the sender', ReadCode, 200, 299);
  for I := 0 to High(M.Recipients) do
  begin
    Line('RCPT TO:<' + M.Recipients[I] + '>');
    Expect('the recipient ' + M.Recipients[I], ReadCode, 200, 299);
  end;
  Line('DATA');
  Expect('the message', ReadCode, 354, 354);
  Line(DotStuff(M.Data) + '.');
  Expect('the message', ReadCode, 200, 299);
  { it has been accepted: an error from here on must not cause a resend }
  try
    Line('QUIT');
    ReadCode;
  except
    on EMail do ;
  end;
end;

{ plain text of a finished message, for the log transport }
function PlainOf(const Data: string): string;
var
  P, E: Integer;
begin
  Result := '';
  P := Pos('Content-Type: text/plain', Data);
  if P = 0 then Exit;
  P := Pos(Crlf + Crlf, Data, P);
  E := Pos(Crlf + '--', Data, P);
  if E = 0 then E := Length(Data) + 1;
  Result := Str.FromBase64(StringReplace(Copy(Data, P + 4, E - P - 4), Crlf, '', [rfReplaceAll]));
end;

{ ---------- TMailer ---------- }

constructor TMailer.Create(const AName: string; const Settings: TMailConfig);
var
  C: Char;
begin
  InitCriticalSection(FLock);
  FName := AName;
  FConfig := Settings;
  case Settings.Transport of
    'smtp', 'log', 'array': ;
  else
    raise EMail.Create('Unknown mail transport: ' + Settings.Transport);
  end;
  case Settings.Encryption of
    '', 'tls', 'smtps', 'none': ;
  else
    raise EMail.Create('Unknown mail encryption: ' + Settings.Encryption);
  end;
  for C in Settings.EhloDomain do
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '-', '.', '[', ']', ':']) then raise EMail.Create('Invalid MAIL_EHLO_DOMAIN');
  if Settings.FromAddress <> '' then CheckMailAddress(Settings.FromAddress);
  if Settings.AlwaysTo <> '' then CheckMailAddress(Settings.AlwaysTo);
end;

destructor TMailer.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TMailer.MakeOutgoing(M: TMailable): TOutgoing;

  procedure Add(const L: TMailAddresses);
  var
    I, J: Integer;
    Seen: Boolean;
  begin
    for I := 0 to High(L) do
    begin
      Seen := False;
      for J := 0 to High(Result.Recipients) do
        if CompareText(Result.Recipients[J], L[I].Address) = 0 then Seen := True;
      if Seen then Continue;
      SetLength(Result.Recipients, Length(Result.Recipients) + 1);
      Result.Recipients[High(Result.Recipients)] := L[I].Address;
    end;
  end;

begin
  Result := Default(TOutgoing);
  M.Compose;
  if M.FFrom.Address = '' then
  begin
    M.FFrom.Address := FConfig.FromAddress;
    M.FFrom.Name := FConfig.FromName;
  end;
  if FConfig.AlwaysTo <> '' then
  begin
    SetLength(M.FTo, 1);
    M.FTo[0].Address := FConfig.AlwaysTo;
    M.FTo[0].Name := '';
    M.FCc := nil;
    M.FBcc := nil;
  end;
  Result.Data := M.Render;
  Result.From := M.FFrom.Address;
  Add(M.FTo);
  Add(M.FCc);
  Add(M.FBcc);
end;

procedure TMailer.Smtp(const M: TOutgoing);
var
  S: TSmtp;
begin
  S := TSmtp.Create;
  try
    S.Run(FConfig, M);
  finally
    S.Free;
  end;
end;

procedure TMailer.Keep(const M: TOutgoing; const Cls, Subj: string; Queued: Boolean);
begin
  EnterCriticalSection(FLock);
  SetLength(FSent, Length(FSent) + 1);
  FSent[High(FSent)].MailableClass := Cls;
  FSent[High(FSent)].Subject := Subj;
  FSent[High(FSent)].Queued := Queued;
  FSent[High(FSent)].Message := M;
  LeaveCriticalSection(FLock);
end;

procedure TMailer.Deliver(const M: TOutgoing; const Cls, Subj: string; Queued: Boolean);
begin
  case FConfig.Transport of
    'smtp': Smtp(M);
    'array': Keep(M, Cls, Subj, Queued);
  else
    { the text may contain password links: debug only, and this transport is for development }
    Log.Debug('Email to ' + string.Join(', ', M.Recipients) + ': ' + Subj, ['text', PlainOf(M.Data)]);
  end;
end;

procedure TMailer.Send(M: TMailable);
var
  O: TOutgoing;
begin
  O := MakeOutgoing(M);
  Deliver(O, M.ClassName, M.FSubject, False);
end;

procedure TMailer.Later(DelaySeconds: Int64; M: TMailable; const QueueName: string);
var
  O: TOutgoing;
  W: TJsonWriter;
  I: Integer;
begin
  O := MakeOutgoing(M);
  if (MailQueueHook = nil) or (FConfig.Transport = 'array') then
  begin
    Deliver(O, M.ClassName, M.FSubject, True);
    Exit;
  end;
  { the message goes in finished: the job does not depend on objects from the request }
  W.Buf := '';
  W.Len := 0;
  W.Add('{"mailer":');
  W.Text(FName);
  W.Add(',"class":');
  W.Text(M.ClassName);
  W.Add(',"subject":');
  W.Text(M.FSubject);
  W.Add(',"from":');
  W.Text(O.From);
  W.Add(',"to":[');
  for I := 0 to High(O.Recipients) do
  begin
    if I > 0 then W.Ch(',');
    W.Text(O.Recipients[I]);
  end;
  W.Add('],"data":');
  W.Text(O.Data);
  W.Ch('}');
  MailQueueHook(W.Done, QueueName, DelaySeconds);
end;

procedure TMailer.Queue(M: TMailable; const QueueName: string);
begin
  Later(0, M, QueueName);
end;

procedure TMailer.SendPayload(const Payload: string);
var
  J, L: TJson;
  O: TOutgoing;
  I: Integer;
begin
  BeginScope;
  try
    J := ParseJson(Payload);
    O.From := Arr.GetString(J, 'from');
    CheckMailAddress(O.From);
    O.Data := Arr.GetString(J, 'data');
    L := Arr.Get(J, 'to');
    if (L = nil) or (L.Count = 0) then raise EMail.Create('Email without a recipient');
    O.Recipients := nil;
    SetLength(O.Recipients, L.Count);
    for I := 0 to L.Count - 1 do
    begin
      O.Recipients[I] := L[I].AsString;
      CheckMailAddress(O.Recipients[I]);
    end;
    Mailer(Arr.GetString(J, 'mailer')).Deliver(O, Arr.GetString(J, 'class'), Arr.GetString(J, 'subject'), False);
  finally
    EndScope;
  end;
end;

procedure TMailer.Raw(const Address, Subject, Text: string);
var
  M: TMailable;
begin
  Scope;
  M := TMailable.Create;
  Send(M.ToAddress(Address).Subject(Subject).Text(Text));
end;

function TMailer.ToAddress(const Address, Name: string): TPendingMail;
begin
  Scope;
  Result := TPendingMail.Create;
  Result.FMailer := Self;
  Result.ToAddress(Address, Name);
end;

function TMailer.Cc(const Address, Name: string): TPendingMail;
begin
  Scope;
  Result := TPendingMail.Create;
  Result.FMailer := Self;
  Result.Cc(Address, Name);
end;

function TMailer.Bcc(const Address, Name: string): TPendingMail;
begin
  Scope;
  Result := TPendingMail.Create;
  Result.FMailer := Self;
  Result.Bcc(Address, Name);
end;

function TMailer.Mailer(const AName: string): TMailer;
var
  I: Integer;
begin
  if Faked <> nil then Exit(Faked);
  for I := 0 to High(Mailers) do
    if Mailers[I].FName = AName then Exit(Mailers[I]);
  raise EMail.Create('Mailer not configured: ' + AName);
end;

procedure TMailer.AddMailer(const AName: string; const Settings: TMailConfig);
var
  I: Integer;
  M: TMailer;
begin
  M := TMailer.Create(AName, Settings);
  for I := 0 to High(Mailers) do
    if Mailers[I].FName = AName then
    begin
      if Default_ = Mailers[I] then Default_ := M;
      Mailers[I].Free;
      Mailers[I] := M;
      Exit;
    end;
  SetLength(Mailers, Length(Mailers) + 1);
  Mailers[High(Mailers)] := M;
end;

procedure TMailer.SetDefault(const AName: string);
begin
  Default_ := Mailer(AName);
end;

procedure TMailer.ConfigureFromEnv;
var
  C: TMailConfig;
  Chosen: string;
begin
  C := DefaultMailConfig('smtp');
  C.Host := EnvStr('MAIL_HOST', C.Host);
  C.Port := EnvInt('MAIL_PORT', C.Port);
  C.Username := EnvStr('MAIL_USERNAME');
  C.Password := EnvStr('MAIL_PASSWORD');
  C.Encryption := LowerCase(EnvStr('MAIL_SCHEME', EnvStr('MAIL_ENCRYPTION')));
  if (C.Encryption = 'smtp') or (C.Encryption = 'starttls') then C.Encryption := '';
  if (C.Encryption = 'ssl') or ((C.Encryption = '') and (C.Port = 465)) then C.Encryption := 'smtps';
  C.EhloDomain := EnvStr('MAIL_EHLO_DOMAIN', Str.BetweenFirst(EnvStr('APP_URL', 'http://localhost') + '/', '://', '/'));
  C.EhloDomain := Str.Before(C.EhloDomain, ':');
  C.FromAddress := EnvStr('MAIL_FROM_ADDRESS', C.FromAddress);
  C.FromName := EnvStr('MAIL_FROM_NAME', C.FromName);
  C.AlwaysTo := EnvStr('MAIL_ALWAYS_TO');
  Chosen := EnvStr('MAIL_MAILER', 'log');
  AddMailer('smtp', C);
  C.Transport := 'log';
  AddMailer('log', C);
  C.Transport := 'array';
  AddMailer('array', C);
  Default_.SetDefault(Chosen);
end;

procedure TMailer.Fake;
var
  C: TMailConfig;
begin
  Unfake;
  C := Default_.FConfig;
  C.Transport := 'array';
  Faked := TMailer.Create('fake', C);
end;

procedure TMailer.Unfake;
begin
  { Self may be the fake itself: nothing after Free uses Self }
  FreeAndNil(Faked);
end;

function TMailer.Sent: Integer;
begin
  EnterCriticalSection(FLock);
  Result := Length(FSent);
  LeaveCriticalSection(FLock);
end;

function TMailer.SentItem(Index: Integer): TSentMail;
begin
  EnterCriticalSection(FLock);
  try
    if (Index < 0) or (Index > High(FSent)) then raise ERangeError.Create('No such sent email');
    Result := FSent[Index];
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TMailer.ClearSent;
begin
  EnterCriticalSection(FLock);
  FSent := nil;
  LeaveCriticalSection(FLock);
end;

function TMailer.Count_(const Cls: string; Queued: Boolean): Integer;
var
  I: Integer;
begin
  Result := 0;
  EnterCriticalSection(FLock);
  for I := 0 to High(FSent) do
    if (FSent[I].MailableClass = Cls) and (FSent[I].Queued = Queued) then Inc(Result);
  LeaveCriticalSection(FLock);
end;

procedure CheckCount(const What, Cls: string; Got, Times: Integer);
begin
  if (Times < 0) and (Got > 0) then Exit;
  if (Times >= 0) and (Got = Times) then Exit;
  raise EAssertionFailed.CreateFmt('Email %s %s %d time(s)', [Cls, What, Got]);
end;

procedure TMailer.AssertSent(Cls: TMailableClass; Times: Integer);
begin
  CheckCount('sent', Cls.ClassName, Count_(Cls.ClassName, False), Times);
end;

procedure TMailer.AssertNotSent(Cls: TMailableClass);
begin
  CheckCount('sent', Cls.ClassName, Count_(Cls.ClassName, False), 0);
end;

procedure TMailer.AssertQueued(Cls: TMailableClass; Times: Integer);
begin
  CheckCount('queued', Cls.ClassName, Count_(Cls.ClassName, True), Times);
end;

procedure TMailer.AssertNothingSent;
begin
  if Sent > 0 then raise EAssertionFailed.CreateFmt('%d email(s) sent', [Sent]);
end;

{ ---------- TPendingMail ---------- }

function TPendingMail.ToAddress(const Address, Name: string): TPendingMail;
begin
  AddAddress(FTo, Address, Name);
  Result := Self;
end;

function TPendingMail.Cc(const Address, Name: string): TPendingMail;
begin
  AddAddress(FCc, Address, Name);
  Result := Self;
end;

function TPendingMail.Bcc(const Address, Name: string): TPendingMail;
begin
  AddAddress(FBcc, Address, Name);
  Result := Self;
end;

procedure TPendingMail.Fill(M: TMailable);
var
  I: Integer;
begin
  for I := 0 to High(FTo) do M.ToAddress(FTo[I].Address, FTo[I].Name);
  for I := 0 to High(FCc) do M.Cc(FCc[I].Address, FCc[I].Name);
  for I := 0 to High(FBcc) do M.Bcc(FBcc[I].Address, FBcc[I].Name);
end;

procedure TPendingMail.Send(M: TMailable);
begin
  Fill(M);
  FMailer.Send(M);
end;

procedure TPendingMail.Queue(M: TMailable; const QueueName: string);
begin
  Fill(M);
  FMailer.Queue(M, QueueName);
end;

procedure TPendingMail.Later(DelaySeconds: Int64; M: TMailable; const QueueName: string);
begin
  Fill(M);
  FMailer.Later(DelaySeconds, M, QueueName);
end;

procedure FreeAll;
var
  I: Integer;
begin
  FreeAndNil(Faked);
  for I := 0 to High(Mailers) do Mailers[I].Free;
  Mailers := nil;
  Default_ := nil;
end;

initialization
  SetLength(Mailers, 1);
  Mailers[0] := TMailer.Create('log', DefaultMailConfig('log'));
  Default_ := Mailers[0];

finalization
  FreeAll;

end.
