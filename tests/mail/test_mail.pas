{ Clermont.Mail against local Python SMTP servers (18251 to 18254); the messages are parsed by Python's email library }
program test_mail;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif} SysUtils, Classes, Process, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Support, Clermont.Log, Clermont.Mail, InfraKit;

type
  TWelcome = class(TMailable)
  public
    Name: string;
    constructor Create(const AName: string);
    procedure Build; override;
  end;
  TOther = class(TMailable)
  public
    procedure Build; override;
  end;

var
  Dir, Waiting: string;
  Processes: array[0..3] of TProcess;

constructor TWelcome.Create(const AName: string);
begin
  Name := AName;
end;

procedure TWelcome.Build;
begin
  Subject('Hello, ' + Name + '! Welcome to our café management platform for orders, billing and à la carte menus 🎉');
  Html('<html><head><style>p{color:red}</style></head><body><h1>Hi &amp; hello, ' + Name + '</h1><p>Line 1<br>Line 2</p><img src="cid:logo"></body></html>');
  Embed('logo', 'logo.png', #$89'PNG'#0#1#2);
  Attach('résumé "final".pdf', '%PDF-'#0#255'content', 'application/pdf');
  ReplyTo('support@app.test', 'Support, Team');
  Header('X-Order', '42');
end;

procedure TOther.Build;
begin
  Subject('Other').Text('.dot at the start'#10'..two'#10'.'#10'finish');
end;

function Conf(Port: Word): TMailConfig;
begin
  Result := DefaultMailConfig('smtp');
  Result.Port := Port;
  Result.Host := 'localhost';
  Result.Username := 'user';
  Result.Password := 'password';
  Result.FromAddress := 'app@app.test';
  Result.FromName := 'Façade';
  Result.TimeoutMs := 5000;
end;

function Received(const Mode: string; Count: Integer): TJson;
var
  Stream: TStringStream;
begin
  Stream := TStringStream.Create('');
  try
    Stream.LoadFromFile(Dir + '/' + Mode + '/' + IntToStr(Count) + '.json');
    Result := ParseJson(Stream.DataString);
  finally
    Stream.Free;
  end;
end;

function Part(Json: TJson; Index: Integer; const Field: string): string;
begin
  Result := StringReplace(Arr.GetString(Json, 'parts.' + IntToStr(Index) + '.' + Field), #13#10, #10, [rfReplaceAll]);
end;

procedure Inject; begin Mail.Raw('a@b.com'#13#10'RCPT TO:<x@y.z>', 's', 't'); end;
procedure InjectList; begin Mail.Raw('a@b.com, c@d.com', 's', 't'); end;
procedure InjectBigger; begin Mail.Raw('a@b.com> BODY=8BITMIME', 's', 't'); end;
procedure Hyphen; begin Mail.Raw('-oQ@x.test', 's', 't'); end;
procedure NoContent; begin Mail.ToAddress('a@b.com').Send(TMailable.Create); end;
procedure EvilHeader; begin TMailable.Create.Header('X-A'#13#10'Bcc', 'x@y.z'); end;
procedure BccHeader; begin TMailable.Create.Header('Bcc', 'x@y.z'); end;
procedure WrongPassword; begin Mail.Mailer('wrong').Raw('a@b.com', 's', 't'); end;
procedure WithoutServer; begin Mail.Mailer('dead').Raw('a@b.com', 's', 't'); end;
procedure RequireTls; begin Mail.Mailer('require').Raw('a@b.com', 's', 't'); end;
procedure TlsWithoutCa; begin Mail.Mailer('noca').Raw('a@b.com', 's', 't'); end;
procedure WrongFake; begin Mail.AssertSent(TOther, 3); end;

procedure Permanent(const Address: string; Expected: Boolean; const Name: string);
begin
  try
    Mail.Raw(Address, 's', 't');
    Ok(False, Name);
  except
    on E: EMailTransport do Ok(E.Permanent = Expected, Name + ' (' + E.Message + ')');
  end;
end;

procedure Messages;
var
  Json: TJson;
  Mailable: TMailable;
  Raw: string;
begin
  Mailable := TWelcome.Create('Joe');
  Mail.ToAddress('anna@x.test', 'Anna Araújo').ToAddress('beth@x.test').Cc('carl@x.test', 'Silva, Carl "C"').Bcc('hidden@x.test').Bcc('ANNA@x.test').Send(Mailable);
  Json := Received('starttls', 1);
  Same(Arr.GetString(Json, 'from') + Arr.GetString(Json, 'to') + Arr.GetString(Json, 'tls') + Arr.GetString(Json, 'auth') + Arr.GetString(Json, 'flaws'),
    'app@app.test["anna@x.test","beth@x.test","carl@x.test","hidden@x.test"]trueuser[]', 'envelope with STARTTLS and login');
  Same(Arr.GetString(Json, 'hdr.subject'), 'Hello, Joe! Welcome to our café management platform for orders, billing and à la carte menus 🎉', 'long subject with accents and emoji');
  Same(Arr.GetString(Json, 'hdr.from') + '|' + Arr.GetString(Json, 'hdr.to') + '|' + Arr.GetString(Json, 'hdr.cc') + '|' + Arr.GetString(Json, 'hdr.reply-to') + '|' + Arr.GetString(Json, 'hdr.x-order'),
    'Façade <app@app.test>|Anna Araújo <anna@x.test>, beth@x.test|"Silva, Carl \"C\"" <carl@x.test>|"Support, Team" <support@app.test>|42', 'headers');
  Ok(not Str.Contains(Arr.GetString(Json, 'raw'), 'hidden'), 'Bcc does not appear in the message');
  Same(Arr.GetString(Json, 'tree'), '["multipart/mixed","multipart/alternative","text/plain","multipart/related","text/html","image/png","application/pdf"]', 'MIME structure');
  Same(Part(Json, 0, 'body'), 'Hi & hello, Joe'#10'Line 1'#10'Line 2', 'plain text from the HTML');
  Ok(Str.Contains(Part(Json, 1, 'body'), '<h1>Hi &amp; hello, Joe</h1>'), 'HTML');
  Same(Part(Json, 2, 'cid') + Part(Json, 2, 'disp') + Str.FromBase64(Part(Json, 2, 'body')), '<logo>inline'#$89'PNG'#0#1#2, 'embedded image');
  Same(Part(Json, 3, 'name') + Part(Json, 3, 'disp') + Str.FromBase64(Part(Json, 3, 'body')), 'résumé "final".pdfattachment%PDF-'#0#255'content', 'attachment with an accented name');
  Ok(Arr.GetInt(Json, 'longest_line') <= 78, 'short lines (' + Arr.GetString(Json, 'longest_line') + ')');

  Mail.ToAddress('a@x.test').Send(TOther.Create);
  Json := Received('starttls', 2);
  Same(Part(Json, 0, 'body'), '.dot at the start'#10'..two'#10'.'#10'finish', 'lines with a dot');

  { texts from outside do not create headers }
  Mailable := TMailable.Create;
  Mailable.Subject('hi'#13#10'Bcc: victim@x.test'#10#10'body').From('app@app.test', 'Name'#13#10'X-Evil: 1').Text('t');
  Mailable.Attach('a'#13#10'X-Evil: 2.txt', 'x').Header('X-Free', 'v'#13#10'X-Evil: 3');
  Mail.ToAddress('a@x.test', 'Z'#10'X-Evil: 4').Send(Mailable);
  Json := Received('starttls', 3);
  Raw := Arr.GetString(Json, 'raw');
  Ok((Pos(#10'X-Evil', Raw) = 0) and (Pos(#10'Bcc', Raw) = 0) and (Arr.GetString(Json, 'to') = '["a@x.test"]') and
    (Arr.GetString(Json, 'hdr.subject') = 'hi  Bcc: victim@x.test  body'), 'header injection through subject, name and attachment');
  Raises(@Inject, EMail, 'injection in the address');
  Raises(@InjectList, EMail, 'list in a single address');
  Raises(@InjectBigger, EMail, 'SMTP parameter in the address');
  Raises(@NoContent, EMail, 'empty message');
  Raises(@EvilHeader, EMail, 'header name with a line break');
  Raises(@BccHeader, EMail, 'reserved header');
  Raises(@Hyphen, EMail, 'address starting with a hyphen');
end;

procedure Servers;
var
  Json: TJson;
  Settings: TMailConfig;
begin
  Permanent('nobody@x.test', True, 'permanent rejection (5xx)');
  Permanent('full@x.test', False, 'temporary rejection (4xx)');
  Mail.Mailer('smtps').Raw('a@x.test', 'direct', 'x');
  Json := Received('smtps', 1);
  Ok(Arr.GetBool(Json, 'tls') and (Arr.GetString(Json, 'auth') = 'user'), 'SMTPS');
  Mail.Mailer('login').Raw('a@x.test', 'login', 'x');
  Ok(Arr.GetString(Received('login', 1), 'auth') = 'user', 'AUTH LOGIN');
  Settings := Conf(18254);
  Settings.Username := '';
  Settings.AlwaysTo := 'staging@x.test';
  Mail.AddMailer('nologin', Settings);
  Mail.Mailer('nologin').ToAddress('customer@real.test').Cc('other@real.test').Send(TOther.Create);
  Json := Received('login', 2);
  Same(Arr.GetString(Json, 'to') + Arr.GetString(Json, 'hdr.to') + Arr.GetString(Json, 'auth', '-'), '["staging@x.test"]staging@x.test-', 'AlwaysTo and no login');
  Raises(@WrongPassword, EMailTransport, 'wrong password', '535');
  Raises(@WithoutServer, EMailTransport, 'server down');
  Raises(@RequireTls, EMail, 'requires TLS and the server does not have it', 'STARTTLS');
  Raises(@TlsWithoutCa, EMailTransport, 'certificate from an unknown CA');
end;

procedure Keep(const Payload, Queue: string; DelaySeconds: Int64);
begin
  Waiting := Payload;
  Ok((Queue = 'emails') and (DelaySeconds = 60), 'queue hook');
end;

procedure QueueAndTests;
var
  Json: TJson;
begin
  MailQueueHook := @Keep;
  Mail.ToAddress('waiting@x.test').Bcc('b@x.test').Later(60, TWelcome.Create('Waiting'), 'emails');
  Mail.SendPayload(Waiting);
  Json := Received('starttls', 4);
  Ok((Arr.GetString(Json, 'to') = '["waiting@x.test","b@x.test"]') and Str.Contains(Arr.GetString(Json, 'hdr.subject'), 'Waiting'), 'delivery through the queue');
  Mail.Fake;
  Mail.AssertNothingSent;
  Mail.ToAddress('x@y.test').Send(TOther.Create);
  Mail.ToAddress('x@y.test').Queue(TWelcome.Create('Z'));
  Mail.AssertSent(TOther);
  Mail.AssertSent(TOther, 1);
  Mail.AssertQueued(TWelcome, 1);
  Mail.AssertNotSent(TWelcome);
  Ok((Mail.Sent = 2) and (Mail.SentItem(0).Subject = 'Other') and (Mail.SentItem(0).Message.Recipients[0] = 'x@y.test'), 'Fake');
  Raises(@WrongFake, EAssertionFailed, 'AssertSent catches it');
  Mail.Unfake;
  MailQueueHook := nil;
  Mail.ToAddress('q@x.test').Queue(TOther.Create);
  Ok(Arr.GetString(Received('starttls', 5), 'to') = '["q@x.test"]', 'without a queue, Queue sends right away');
  Log.AddChannel('mem', DefaultLogConfig('array'));
  Log.SetDefault('mem');
  Mail.Mailer('log').ToAddress('l@x.test').Send(TOther.Create);
  Ok(TArrayLogChannel(Log.Channel('mem')).Has('Email to l@x.test: Other {"text":".dot at the start'), 'log transport');
end;

procedure Parallel(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 10 do Mail.ToAddress('t' + IntToStr(Index) + '@x.test').Send(TWelcome.Create(IntToStr(I)));
end;

procedure Configure;
var
  Settings: TMailConfig;
begin
  Settings := Conf(18251);
  Settings.CaFile := Dir + '/ca.pem';
  Mail.AddMailer('smtp', Settings);
  Mail.SetDefault('smtp');
  Settings.Password := 'no';
  Mail.AddMailer('wrong', Settings);
  Settings := Conf(18251);
  Mail.AddMailer('noca', Settings);
  Settings := Conf(18252);
  Settings.CaFile := Dir + '/ca.pem';
  Settings.Encryption := 'smtps';
  Mail.AddMailer('smtps', Settings);
  Settings := Conf(18254);
  Mail.AddMailer('login', Settings);
  Settings.Encryption := 'tls';
  Mail.AddMailer('require', Settings);
  Settings := Conf(18299);
  Mail.AddMailer('dead', Settings);
end;

var
  I: Integer;
const
  Modes: array[0..2] of string = ('starttls', 'smtps', 'login');
  Ports: array[0..2] of Word = (18251, 18252, 18254);
begin
  Dir := TempDir('mail');
  Capture(FixturesDir + 'certs.sh', [Dir]);
  for I := 0 to 2 do
  begin
    ForceDirectories(Dir + '/' + Modes[I]);
    Processes[I] := Spawn('/usr/bin/env', ['python3', '-I', FixturesDir + 'smtp.py', IntToStr(Ports[I]), Modes[I], Dir + '/' + Modes[I], Dir + '/localhost-all.pem']);
  end;
  try
    BeginScope;
    for I := 0 to 2 do
      if not WaitPort(Ports[I]) then raise Exception.Create('smtp.py did not start');
    Configure;
    Messages;
    Servers;
    QueueAndTests;
    Ok(InThreads(5, @Parallel) and FileExists(Dir + '/starttls/55.json'), '50 messages in 5 threads');
    EndScope;
  finally
    for I := 0 to 2 do Stop(Processes[I]);
  end;
  Finish;
end.
