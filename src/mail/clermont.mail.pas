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
    procedure Deliver(const Outgoing: TOutgoing; const Cls, Subj: string; Queued: Boolean);
    procedure Smtp(const Outgoing: TOutgoing);
    procedure Keep(const Outgoing: TOutgoing; const Cls, Subj: string; Queued: Boolean);
    function MakeOutgoing(Mailable: TMailable): TOutgoing;
    function Count_(const Cls: string; Queued: Boolean): Integer;
  public
    constructor Create(const AName: string; const Settings: TMailConfig);
    destructor Destroy; override;
    { Mail.ToAddress('a@x.com').Cc('b@x.com').Send(...). Needs a scope }
    function ToAddress(const Address: string; const Name: string = ''): TPendingMail;
    function Cc(const Address: string; const Name: string = ''): TPendingMail;
    function Bcc(const Address: string; const Name: string = ''): TPendingMail;
    { the message itself already says who it is for }
    procedure Send(Mailable: TMailable);
    { through the queue, if one is attached to MailQueueHook; otherwise, sends now }
    procedure Queue(Mailable: TMailable; const QueueName: string = 'default');
    procedure Later(DelaySeconds: Int64; Mailable: TMailable; const QueueName: string = 'default');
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
    procedure Fill(Mailable: TMailable);
  public
    function ToAddress(const Address: string; const Name: string = ''): TPendingMail;
    function Cc(const Address: string; const Name: string = ''): TPendingMail;
    function Bcc(const Address: string; const Name: string = ''): TPendingMail;
    procedure Send(Mailable: TMailable);
    procedure Queue(Mailable: TMailable; const QueueName: string = 'default');
    procedure Later(DelaySeconds: Int64; Mailable: TMailable; const QueueName: string = 'default');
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
function OneLine(const Text: string): string;
var
  I: Integer;
begin
  Result := ValidUtf8(Text);
  for I := 1 to Length(Result) do
    if Result[I] in [#0..#31, #127] then Result[I] := ' ';
  Result := Trim(Result);
end;

{ RFC 2047: chunks of up to 75 characters, without splitting a character }
function EncodeWord(const Text: string; Column: Integer): string;
var
  Index, From, Room: Integer;
  First: Boolean;
begin
  Result := '';
  From := 1;
  First := True;
  while From <= Length(Text) do
  begin
    Room := 42;
    if First and (Column > 7) then Room := (75 - Column - 12) div 4 * 3;
    if Room < 6 then Room := 6;
    if Room > 42 then Room := 42;
    Index := From + Room;
    if Index > Length(Text) then Index := Length(Text) + 1
    else
      while (Index > From + 1) and (Ord(Text[Index]) and $C0 = $80) do Dec(Index);
    if not First then Result := Result + Crlf + ' ';
    Result := Result + '=?utf-8?B?' + Str.ToBase64(Copy(Text, From, Index - From)) + '?=';
    First := False;
    From := Index;
  end;
end;

{ free text (Subject). Column = how much of the line is already used }
function HeaderText(const Text: string; Column: Integer): string;
var
  Part, Word_: string;
  Col: Integer;
begin
  Part := OneLine(Text);
  if not Str.IsAscii(Part) or (Pos('=?', Part) > 0) then Exit(EncodeWord(Part, Column));
  { ASCII: folds at spaces }
  if Column + Length(Part) <= 76 then Exit(Part);
  Result := '';
  Col := Column;
  for Word_ in Part.Split([' ']) do
  begin
    if Length(Word_) > 900 then Exit(EncodeWord(Part, Column));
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

function AddressText(const MailAddress: TMailAddress; Column: Integer): string;
var
  Name: string;
  I: Integer;
  Plain: Boolean;
begin
  Name := OneLine(MailAddress.Name);
  if Name = '' then Exit(MailAddress.Address);
  if not Str.IsAscii(Name) or (Pos('=?', Name) > 0) or (Length(Name) > 60) then Name := EncodeWord(Name, Column)
  else
  begin
    Plain := True;
    for I := 1 to Length(Name) do
      if not (Name[I] in ['a'..'z', 'A'..'Z', '0'..'9', ' ', '-', '_']) then Plain := False;
    if not Plain then
      Name := '"' + StringReplace(StringReplace(Name, '\', '\\', [rfReplaceAll]), '"', '\"', [rfReplaceAll]) + '"';
  end;
  Result := Name + ' <' + MailAddress.Address + '>';
end;

function AddressList(const Name: string; const MailAddresses: TMailAddresses): string;
var
  I: Integer;
begin
  Result := '';
  if Length(MailAddresses) = 0 then Exit;
  for I := 0 to High(MailAddresses) do
  begin
    if I > 0 then Result := Result + ',' + Crlf + ' ';
    Result := Result + AddressText(MailAddresses[I], Length(Name) + 2);
  end;
  Result := Name + ': ' + Result + Crlf;
end;

procedure AddAddress(var MailAddresses: TMailAddresses; const Address, Name: string);
begin
  CheckMailAddress(Address);
  SetLength(MailAddresses, Length(MailAddresses) + 1);
  MailAddresses[High(MailAddresses)].Address := Address;
  MailAddresses[High(MailAddresses)].Name := Name;
end;

function Base64Lines(const Text: string): string;
var
  Base: string;
  Index, Days, Count: Integer;
begin
  Base := Str.ToBase64(Text);
  if Base = '' then Exit('');
  Result := '';
  SetLength(Result, Length(Base) + (Length(Base) + 75) div 76 * 2);
  Index := 1;
  Days := 1;
  while Index <= Length(Base) do
  begin
    Count := Length(Base) - Index + 1;
    if Count > 76 then Count := 76;
    Move(Base[Index], Result[Days], Count);
    Inc(Days, Count);
    Result[Days] := #13;
    Result[Days + 1] := #10;
    Inc(Days, 2);
    Inc(Index, Count);
  end;
end;

{ text with #13#10 line breaks }
function CanonText(const Text: string): string;
begin
  Result := StringReplace(Text, #13#10, #10, [rfReplaceAll]);
  Result := StringReplace(Result, #13, #10, [rfReplaceAll]);
  Result := StringReplace(Result, #10, #13#10, [rfReplaceAll]);
end;

{ simple version of the HTML for people who read mail as text }
function HtmlToText(const Html: string): string;
var
  Index, Position: Integer;
  Tag, Entity, Low: string;
  Writer: TJsonWriter;
begin
  Writer.Buf := '';
  Writer.Len := 0;
  Low := LowerCase(Html);
  Index := 1;
  while Index <= Length(Html) do
  begin
    if Html[Index] = '<' then
    begin
      Position := Pos('>', Html, Index);
      if Position = 0 then Break;
      Tag := Copy(Low, Index + 1, Position - Index - 1);
      if Str.StartsWith(Tag, ['style', 'script', 'head', 'title']) then
      begin
        Tag := '</' + Str.Before(Tag + ' ', ' ');
        Position := Pos(Tag, Low, Position);
        if Position = 0 then Break;
        Position := Pos('>', Html, Position);
        if Position = 0 then Break;
      end
      else if Str.StartsWith(Tag, ['br', '/p', '/div', '/h', '/li', '/tr', '/table', 'li']) then
        if Str.StartsWith(Tag, 'li') and not Str.StartsWith(Tag, 'link') then Writer.Raw('- ', 2) else Writer.Ch(#10);
      Index := Position + 1;
      Continue;
    end;
    if Html[Index] = '&' then
    begin
      Position := Index + 1;
      while (Position <= Length(Html)) and (Position - Index < 10) and (Html[Position] <> ';') do Inc(Position);
      if (Position <= Length(Html)) and (Position - Index < 10) then
      begin
        Entity := Copy(Low, Index + 1, Position - Index - 1);
        case Entity of
          'amp': Writer.Ch('&');
          'lt': Writer.Ch('<');
          'gt': Writer.Ch('>');
          'quot': Writer.Ch('"');
          '#39', 'apos': Writer.Ch('''');
          'nbsp': Writer.Ch(' ');
        else
          Writer.Add(Copy(Html, Index, Position - Index + 1));
        end;
        Index := Position + 1;
        Continue;
      end;
    end;
    if Html[Index] in [#13, #10, #9] then Writer.Ch(' ') else Writer.Ch(Html[Index]);
    Inc(Index);
  end;
  Result := '';
  for Tag in Writer.Done.Split([#10]) do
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
  Character: Char;
begin
  for Character in Cid do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_', '.', '@']) then raise EMail.Create('Invalid image identifier');
  for Character in Mime do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '-', '+', '.', '/']) then raise EMail.Create('Invalid attachment type');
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
  Stream: TFileStream;
  Content, Name: string;
begin
  Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    Content := '';
    SetLength(Content, Stream.Size);
    if Content <> '' then Stream.ReadBuffer(Content[1], Length(Content));
  finally
    Stream.Free;
  end;
  Name := FileName;
  if Name = '' then Name := ExtractFileName(Path);
  Result := Attach(Name, Content);
end;

function TMailable.Header(const Name, Value: string): TMailable;
const
  Taken: array[0..13] of string = ('from', 'to', 'cc', 'bcc', 'reply-to', 'subject', 'date', 'message-id', 'mime-version',
    'content-type', 'content-transfer-encoding', 'content-disposition', 'sender', 'return-path');
var
  Character: Char;
  I: Integer;
begin
  if Name = '' then raise EMail.Create('Header without a name');
  for Character in Name do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '-']) then raise EMail.Create('Invalid header name');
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
  Enc, Name: string;
  I: Integer;
begin
  Name := FileName;
  if Name = '' then Name := 'attachment';
  Result := ';' + Crlf + ' ' + Param;
  if Str.IsAscii(Name) and (Pos('"', Name) = 0) and (Pos('\', Name) = 0) and (Pos('=?', Name) = 0) then Exit(Result + '="' + Name + '"');
  if Param = 'name' then Exit(Result + '="' + EncodeWord(Name, 8) + '"');
  Enc := '';
  for I := 1 to Length(Name) do
    if Name[I] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '.', '_'] then Enc := Enc + Name[I]
    else Enc := Enc + '%' + Hex[Ord(Name[I]) shr 4] + Hex[Ord(Name[I]) and 15];
  Result := Result + '*=utf-8''''' + Enc;
end;

function TMailable.Render: string;
var
  Body, Other, Domain: string;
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
  Message, Plain: string;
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
      Message := Mark;
      Body := Multi('related', '--' + Message + Crlf + Body + Files(True, Message), Message);
    end;
    Plain := FText;
    if Plain = '' then Plain := HtmlToText(FHtml);
    Message := Mark;
    Body := Multi('alternative', '--' + Message + Crlf + TextPart('plain', Plain) + '--' + Message + Crlf + Body, Message);
  end;
  if HasAttach then
  begin
    Message := Mark;
    Body := Multi('mixed', '--' + Message + Crlf + Body + Files(False, Message), Message);
  end;

  Domain := Str.After(FFrom.Address, '@');
  Other := 'From: ' + AddressText(FFrom, 6) + Crlf + AddressList('To', FTo) + AddressList('Cc', FCc) + AddressList('Reply-To', FReplyTo);
  if (Length(FTo) = 0) and (Length(FCc) = 0) then Other := Other + 'To: undisclosed-recipients:;' + Crlf;
  Other := Other + 'Subject: ' + HeaderText(FSubject, 9) + Crlf + 'Date: ' + Carbon.Now.Format('D, d M Y H:i:s O') + Crlf +
    'Message-ID: <' + LowerCase(Str.Ulid) + '@' + Domain + '>' + Crlf;
  for I := 0 to High(FHeaders) do
    Other := Other + FHeaders[I].Name + ': ' + HeaderText(FHeaders[I].Value, Length(FHeaders[I].Name) + 2) + Crlf;
  Result := Other + 'MIME-Version: 1.0' + Crlf + Body;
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
    procedure Line(const Text: string);
    procedure Refuse(const What: string; Code: Integer);
    procedure Expect(const What: string; Code, Low, High_: Integer);
    procedure Ehlo(const Domain: string);
    procedure Login(const Settings: TMailConfig);
  public
    destructor Destroy; override;
    procedure Run(const Settings: TMailConfig; const Outgoing: TOutgoing);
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
  Text: string;
begin
  FSaid := '';
  FDeadline := GetTickCount64 + QWord(FTimeoutMs);
  repeat
    Text := ReadLine;
    if not TryStrToInt(Copy(Text, 1, 3), Result) then Lost('Invalid response from the mail server');
    FSaid := FSaid + Copy(Text, 5, MaxInt) + #10;
    if Length(FSaid) > 65536 then Lost('Invalid response from the mail server');
  until (Length(Text) < 4) or (Text[4] <> '-');
end;

procedure TSmtp.Line(const Text: string);
begin
  if not FSock.TrySndLow(PChar(Text + Crlf), Length(Text) + 2) then Lost('The connection to the mail server dropped');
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
  Code: Integer;
begin
  Line('EHLO ' + Domain);
  Code := ReadCode;
  if Code >= 500 then
  begin
    Line('HELO ' + Domain);
    Code := ReadCode;
    FSaid := '';
  end;
  Expect('the greeting', Code, 200, 299);
  FCaps := #10 + UpperCase(FSaid);
end;

procedure TSmtp.Login(const Settings: TMailConfig);
var
  Caps: string;
  Code: Integer;
begin
  Caps := StringReplace(Str.Before(Str.After(FCaps, #10'AUTH'), #10), '=', ' ', []) + ' ';
  if Pos(#10'AUTH', FCaps) = 0 then Caps := '';
  if (Pos(' PLAIN ', Caps) > 0) or (Caps = '') then
  begin
    Line('AUTH PLAIN ' + Str.ToBase64(#0 + Settings.Username + #0 + Settings.Password));
    Code := ReadCode;
  end
  else if Pos(' LOGIN ', Caps) > 0 then
  begin
    Line('AUTH LOGIN');
    Expect('the login', ReadCode, 334, 334);
    Line(Str.ToBase64(Settings.Username));
    Expect('the login', ReadCode, 334, 334);
    Line(Str.ToBase64(Settings.Password));
    Code := ReadCode;
  end
  else
    raise EMail.Create('The mail server accepts neither AUTH PLAIN nor LOGIN');
  Expect('the username and password', Code, 200, 299);
end;

{ a dot at the start of a line is doubled; the message ends with a dot on its own }
function DotStuff(const Text: string): string;
begin
  Result := StringReplace(Text, #13#10'.', #13#10'..', [rfReplaceAll]);
  if (Result <> '') and (Result[1] = '.') then Result := '.' + Result;
  if not Str.EndsWith(Result, Crlf) then Result := Result + Crlf;
end;

function IsLocal(const Host: string): Boolean;
begin
  Result := (Host = 'localhost') or (Host = '::1') or Str.StartsWith(Host, '127.');
end;

procedure TSmtp.Run(const Settings: TMailConfig; const Outgoing: TOutgoing);
var
  I: Integer;
  Secure: Boolean;

  procedure StartTls;
  begin
    FSock.TLS.IgnoreCertificateErrors := Settings.Insecure;
    FSock.TLS.CACertificatesFile := Settings.CaFile;
    try
      FSock.DoTlsAfter(cstaConnect);
    except
      on E: Exception do Lost('TLS failure with ' + Settings.Host + ': ' + E.Message);
    end;
    Secure := True;
  end;

begin
  Secure := False;
  FTimeoutMs := Settings.TimeoutMs;
  try
    FSock := TCrtSocket.Open(Settings.Host, IntToStr(Settings.Port), nlTcp, Settings.TimeoutMs);
  except
    on E: Exception do Lost('Failed to connect to the mail server ' + Settings.Host + ':' + IntToStr(Settings.Port) + ': ' + E.Message);
  end;
  if Settings.Encryption = 'smtps' then StartTls;
  Expect('the connection', ReadCode, 200, 299);
  Ehlo(Settings.EhloDomain);
  if not Secure and (Settings.Encryption <> 'none') then
    if Pos(#10'STARTTLS', FCaps) > 0 then
    begin
      Line('STARTTLS');
      Expect('STARTTLS', ReadCode, 220, 220);
      { anything already received in plain text must not count after TLS }
      if FPos < FLen then Lost('Unexpected response during STARTTLS');
      StartTls;
      Ehlo(Settings.EhloDomain);
    end
    else if Settings.Encryption = 'tls' then
      raise EMail.Create('The mail server does not offer STARTTLS and the configuration requires TLS');
  if Settings.Username <> '' then
  begin
    if not Secure and not Settings.AllowPlainAuth and not IsLocal(Settings.Host) then
      raise EMail.Create('The mail password is not sent without TLS to ' + Settings.Host + '. Set MAIL_SCHEME or AllowPlainAuth');
    Login(Settings);
  end;
  Line('MAIL FROM:<' + Outgoing.From + '>');
  Expect('the sender', ReadCode, 200, 299);
  for I := 0 to High(Outgoing.Recipients) do
  begin
    Line('RCPT TO:<' + Outgoing.Recipients[I] + '>');
    Expect('the recipient ' + Outgoing.Recipients[I], ReadCode, 200, 299);
  end;
  Line('DATA');
  Expect('the message', ReadCode, 354, 354);
  Line(DotStuff(Outgoing.Data) + '.');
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
  Position, Finish: Integer;
begin
  Result := '';
  Position := Pos('Content-Type: text/plain', Data);
  if Position = 0 then Exit;
  Position := Pos(Crlf + Crlf, Data, Position);
  Finish := Pos(Crlf + '--', Data, Position);
  if Finish = 0 then Finish := Length(Data) + 1;
  Result := Str.FromBase64(StringReplace(Copy(Data, Position + 4, Finish - Position - 4), Crlf, '', [rfReplaceAll]));
end;

{ ---------- TMailer ---------- }

constructor TMailer.Create(const AName: string; const Settings: TMailConfig);
var
  Character: Char;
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
  for Character in Settings.EhloDomain do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '-', '.', '[', ']', ':']) then raise EMail.Create('Invalid MAIL_EHLO_DOMAIN');
  if Settings.FromAddress <> '' then CheckMailAddress(Settings.FromAddress);
  if Settings.AlwaysTo <> '' then CheckMailAddress(Settings.AlwaysTo);
end;

destructor TMailer.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TMailer.MakeOutgoing(Mailable: TMailable): TOutgoing;

  procedure Add(const MailAddresses: TMailAddresses);
  var
    I, J: Integer;
    Seen: Boolean;
  begin
    for I := 0 to High(MailAddresses) do
    begin
      Seen := False;
      for J := 0 to High(Result.Recipients) do
        if CompareText(Result.Recipients[J], MailAddresses[I].Address) = 0 then Seen := True;
      if Seen then Continue;
      SetLength(Result.Recipients, Length(Result.Recipients) + 1);
      Result.Recipients[High(Result.Recipients)] := MailAddresses[I].Address;
    end;
  end;

begin
  Result := Default(TOutgoing);
  Mailable.Compose;
  if Mailable.FFrom.Address = '' then
  begin
    Mailable.FFrom.Address := FConfig.FromAddress;
    Mailable.FFrom.Name := FConfig.FromName;
  end;
  if FConfig.AlwaysTo <> '' then
  begin
    SetLength(Mailable.FTo, 1);
    Mailable.FTo[0].Address := FConfig.AlwaysTo;
    Mailable.FTo[0].Name := '';
    Mailable.FCc := nil;
    Mailable.FBcc := nil;
  end;
  Result.Data := Mailable.Render;
  Result.From := Mailable.FFrom.Address;
  Add(Mailable.FTo);
  Add(Mailable.FCc);
  Add(Mailable.FBcc);
end;

procedure TMailer.Smtp(const Outgoing: TOutgoing);
var
  NewSmtp: TSmtp;
begin
  NewSmtp := TSmtp.Create;
  try
    NewSmtp.Run(FConfig, Outgoing);
  finally
    NewSmtp.Free;
  end;
end;

procedure TMailer.Keep(const Outgoing: TOutgoing; const Cls, Subj: string; Queued: Boolean);
begin
  EnterCriticalSection(FLock);
  SetLength(FSent, Length(FSent) + 1);
  FSent[High(FSent)].MailableClass := Cls;
  FSent[High(FSent)].Subject := Subj;
  FSent[High(FSent)].Queued := Queued;
  FSent[High(FSent)].Message := Outgoing;
  LeaveCriticalSection(FLock);
end;

procedure TMailer.Deliver(const Outgoing: TOutgoing; const Cls, Subj: string; Queued: Boolean);
begin
  case FConfig.Transport of
    'smtp': Smtp(Outgoing);
    'array': Keep(Outgoing, Cls, Subj, Queued);
  else
    { the text may contain password links: debug only, and this transport is for development }
    Log.Debug('Email to ' + string.Join(', ', Outgoing.Recipients) + ': ' + Subj, ['text', PlainOf(Outgoing.Data)]);
  end;
end;

procedure TMailer.Send(Mailable: TMailable);
var
  Outgoing: TOutgoing;
begin
  Outgoing := MakeOutgoing(Mailable);
  Deliver(Outgoing, Mailable.ClassName, Mailable.FSubject, False);
end;

procedure TMailer.Later(DelaySeconds: Int64; Mailable: TMailable; const QueueName: string);
var
  Outgoing: TOutgoing;
  Writer: TJsonWriter;
  I: Integer;
begin
  Outgoing := MakeOutgoing(Mailable);
  if (MailQueueHook = nil) or (FConfig.Transport = 'array') then
  begin
    Deliver(Outgoing, Mailable.ClassName, Mailable.FSubject, True);
    Exit;
  end;
  { the message goes in finished: the job does not depend on objects from the request }
  Writer.Buf := '';
  Writer.Len := 0;
  Writer.Add('{"mailer":');
  Writer.Text(FName);
  Writer.Add(',"class":');
  Writer.Text(Mailable.ClassName);
  Writer.Add(',"subject":');
  Writer.Text(Mailable.FSubject);
  Writer.Add(',"from":');
  Writer.Text(Outgoing.From);
  Writer.Add(',"to":[');
  for I := 0 to High(Outgoing.Recipients) do
  begin
    if I > 0 then Writer.Ch(',');
    Writer.Text(Outgoing.Recipients[I]);
  end;
  Writer.Add('],"data":');
  Writer.Text(Outgoing.Data);
  Writer.Ch('}');
  MailQueueHook(Writer.Done, QueueName, DelaySeconds);
end;

procedure TMailer.Queue(Mailable: TMailable; const QueueName: string);
begin
  Later(0, Mailable, QueueName);
end;

procedure TMailer.SendPayload(const Payload: string);
var
  Json, List: TJson;
  Outgoing: TOutgoing;
  I: Integer;
begin
  BeginScope;
  try
    Json := ParseJson(Payload);
    Outgoing.From := Arr.GetString(Json, 'from');
    CheckMailAddress(Outgoing.From);
    Outgoing.Data := Arr.GetString(Json, 'data');
    List := Arr.Get(Json, 'to');
    if (List = nil) or (List.Count = 0) then raise EMail.Create('Email without a recipient');
    Outgoing.Recipients := nil;
    SetLength(Outgoing.Recipients, List.Count);
    for I := 0 to List.Count - 1 do
    begin
      Outgoing.Recipients[I] := List[I].AsString;
      CheckMailAddress(Outgoing.Recipients[I]);
    end;
    Mailer(Arr.GetString(Json, 'mailer')).Deliver(Outgoing, Arr.GetString(Json, 'class'), Arr.GetString(Json, 'subject'), False);
  finally
    EndScope;
  end;
end;

procedure TMailer.Raw(const Address, Subject, Text: string);
var
  Mailable: TMailable;
begin
  Scope;
  Mailable := TMailable.Create;
  Send(Mailable.ToAddress(Address).Subject(Subject).Text(Text));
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
  NewMailer: TMailer;
begin
  NewMailer := TMailer.Create(AName, Settings);
  for I := 0 to High(Mailers) do
    if Mailers[I].FName = AName then
    begin
      if Default_ = Mailers[I] then Default_ := NewMailer;
      Mailers[I].Free;
      Mailers[I] := NewMailer;
      Exit;
    end;
  SetLength(Mailers, Length(Mailers) + 1);
  Mailers[High(Mailers)] := NewMailer;
end;

procedure TMailer.SetDefault(const AName: string);
begin
  Default_ := Mailer(AName);
end;

procedure TMailer.ConfigureFromEnv;
var
  Settings: TMailConfig;
  Chosen: string;
begin
  Settings := DefaultMailConfig('smtp');
  Settings.Host := EnvStr('MAIL_HOST', Settings.Host);
  Settings.Port := EnvInt('MAIL_PORT', Settings.Port);
  Settings.Username := EnvStr('MAIL_USERNAME');
  Settings.Password := EnvStr('MAIL_PASSWORD');
  Settings.Encryption := LowerCase(EnvStr('MAIL_SCHEME', EnvStr('MAIL_ENCRYPTION')));
  if (Settings.Encryption = 'smtp') or (Settings.Encryption = 'starttls') then Settings.Encryption := '';
  if (Settings.Encryption = 'ssl') or ((Settings.Encryption = '') and (Settings.Port = 465)) then Settings.Encryption := 'smtps';
  Settings.EhloDomain := EnvStr('MAIL_EHLO_DOMAIN', Str.BetweenFirst(EnvStr('APP_URL', 'http://localhost') + '/', '://', '/'));
  Settings.EhloDomain := Str.Before(Settings.EhloDomain, ':');
  Settings.FromAddress := EnvStr('MAIL_FROM_ADDRESS', Settings.FromAddress);
  Settings.FromName := EnvStr('MAIL_FROM_NAME', Settings.FromName);
  Settings.AlwaysTo := EnvStr('MAIL_ALWAYS_TO');
  Chosen := EnvStr('MAIL_MAILER', 'log');
  AddMailer('smtp', Settings);
  Settings.Transport := 'log';
  AddMailer('log', Settings);
  Settings.Transport := 'array';
  AddMailer('array', Settings);
  Default_.SetDefault(Chosen);
end;

procedure TMailer.Fake;
var
  Settings: TMailConfig;
begin
  Unfake;
  Settings := Default_.FConfig;
  Settings.Transport := 'array';
  Faked := TMailer.Create('fake', Settings);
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

procedure TPendingMail.Fill(Mailable: TMailable);
var
  I: Integer;
begin
  for I := 0 to High(FTo) do Mailable.ToAddress(FTo[I].Address, FTo[I].Name);
  for I := 0 to High(FCc) do Mailable.Cc(FCc[I].Address, FCc[I].Name);
  for I := 0 to High(FBcc) do Mailable.Bcc(FBcc[I].Address, FBcc[I].Name);
end;

procedure TPendingMail.Send(Mailable: TMailable);
begin
  Fill(Mailable);
  FMailer.Send(Mailable);
end;

procedure TPendingMail.Queue(Mailable: TMailable; const QueueName: string);
begin
  Fill(Mailable);
  FMailer.Queue(Mailable, QueueName);
end;

procedure TPendingMail.Later(DelaySeconds: Int64; Mailable: TMailable; const QueueName: string);
begin
  Fill(Mailable);
  FMailer.Later(DelaySeconds, Mailable, QueueName);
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
