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
  P: array[0..3] of TProcess;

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

function Received(const Mode: string; N: Integer): TJson;
var
  S: TStringStream;
begin
  S := TStringStream.Create('');
  try
    S.LoadFromFile(Dir + '/' + Mode + '/' + IntToStr(N) + '.json');
    Result := ParseJson(S.DataString);
  finally
    S.Free;
  end;
end;

function Part(J: TJson; I: Integer; const Field: string): string;
begin
  Result := StringReplace(Arr.GetString(J, 'parts.' + IntToStr(I) + '.' + Field), #13#10, #10, [rfReplaceAll]);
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
  J: TJson;
  M: TMailable;
  S: string;
begin
  M := TWelcome.Create('Joe');
  Mail.ToAddress('anna@x.test', 'Anna Araújo').ToAddress('beth@x.test').Cc('carl@x.test', 'Silva, Carl "C"').Bcc('hidden@x.test').Bcc('ANNA@x.test').Send(M);
  J := Received('starttls', 1);
  Same(Arr.GetString(J, 'from') + Arr.GetString(J, 'to') + Arr.GetString(J, 'tls') + Arr.GetString(J, 'auth') + Arr.GetString(J, 'flaws'),
    'app@app.test["anna@x.test","beth@x.test","carl@x.test","hidden@x.test"]trueuser[]', 'envelope with STARTTLS and login');
  Same(Arr.GetString(J, 'hdr.subject'), 'Hello, Joe! Welcome to our café management platform for orders, billing and à la carte menus 🎉', 'long subject with accents and emoji');
  Same(Arr.GetString(J, 'hdr.from') + '|' + Arr.GetString(J, 'hdr.to') + '|' + Arr.GetString(J, 'hdr.cc') + '|' + Arr.GetString(J, 'hdr.reply-to') + '|' + Arr.GetString(J, 'hdr.x-order'),
    'Façade <app@app.test>|Anna Araújo <anna@x.test>, beth@x.test|"Silva, Carl \"C\"" <carl@x.test>|"Support, Team" <support@app.test>|42', 'headers');
  Ok(not Str.Contains(Arr.GetString(J, 'raw'), 'hidden'), 'Bcc does not appear in the message');
  Same(Arr.GetString(J, 'tree'), '["multipart/mixed","multipart/alternative","text/plain","multipart/related","text/html","image/png","application/pdf"]', 'MIME structure');
  Same(Part(J, 0, 'body'), 'Hi & hello, Joe'#10'Line 1'#10'Line 2', 'plain text from the HTML');
  Ok(Str.Contains(Part(J, 1, 'body'), '<h1>Hi &amp; hello, Joe</h1>'), 'HTML');
  Same(Part(J, 2, 'cid') + Part(J, 2, 'disp') + Str.FromBase64(Part(J, 2, 'body')), '<logo>inline'#$89'PNG'#0#1#2, 'embedded image');
  Same(Part(J, 3, 'name') + Part(J, 3, 'disp') + Str.FromBase64(Part(J, 3, 'body')), 'résumé "final".pdfattachment%PDF-'#0#255'content', 'attachment with an accented name');
  Ok(Arr.GetInt(J, 'longest_line') <= 78, 'short lines (' + Arr.GetString(J, 'longest_line') + ')');

  Mail.ToAddress('a@x.test').Send(TOther.Create);
  J := Received('starttls', 2);
  Same(Part(J, 0, 'body'), '.dot at the start'#10'..two'#10'.'#10'finish', 'lines with a dot');

  { texts from outside do not create headers }
  M := TMailable.Create;
  M.Subject('hi'#13#10'Bcc: victim@x.test'#10#10'body').From('app@app.test', 'Name'#13#10'X-Evil: 1').Text('t');
  M.Attach('a'#13#10'X-Evil: 2.txt', 'x').Header('X-Free', 'v'#13#10'X-Evil: 3');
  Mail.ToAddress('a@x.test', 'Z'#10'X-Evil: 4').Send(M);
  J := Received('starttls', 3);
  S := Arr.GetString(J, 'raw');
  Ok((Pos(#10'X-Evil', S) = 0) and (Pos(#10'Bcc', S) = 0) and (Arr.GetString(J, 'to') = '["a@x.test"]') and
    (Arr.GetString(J, 'hdr.subject') = 'hi  Bcc: victim@x.test  body'), 'header injection through subject, name and attachment');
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
  J: TJson;
  C: TMailConfig;
begin
  Permanent('nobody@x.test', True, 'permanent rejection (5xx)');
  Permanent('full@x.test', False, 'temporary rejection (4xx)');
  Mail.Mailer('smtps').Raw('a@x.test', 'direct', 'x');
  J := Received('smtps', 1);
  Ok(Arr.GetBool(J, 'tls') and (Arr.GetString(J, 'auth') = 'user'), 'SMTPS');
  Mail.Mailer('login').Raw('a@x.test', 'login', 'x');
  Ok(Arr.GetString(Received('login', 1), 'auth') = 'user', 'AUTH LOGIN');
  C := Conf(18254);
  C.Username := '';
  C.AlwaysTo := 'staging@x.test';
  Mail.AddMailer('nologin', C);
  Mail.Mailer('nologin').ToAddress('customer@real.test').Cc('other@real.test').Send(TOther.Create);
  J := Received('login', 2);
  Same(Arr.GetString(J, 'to') + Arr.GetString(J, 'hdr.to') + Arr.GetString(J, 'auth', '-'), '["staging@x.test"]staging@x.test-', 'AlwaysTo and no login');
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
  J: TJson;
begin
  MailQueueHook := @Keep;
  Mail.ToAddress('waiting@x.test').Bcc('b@x.test').Later(60, TWelcome.Create('Waiting'), 'emails');
  Mail.SendPayload(Waiting);
  J := Received('starttls', 4);
  Ok((Arr.GetString(J, 'to') = '["waiting@x.test","b@x.test"]') and Str.Contains(Arr.GetString(J, 'hdr.subject'), 'Waiting'), 'delivery through the queue');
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
  C: TMailConfig;
begin
  C := Conf(18251);
  C.CaFile := Dir + '/ca.pem';
  Mail.AddMailer('smtp', C);
  Mail.SetDefault('smtp');
  C.Password := 'no';
  Mail.AddMailer('wrong', C);
  C := Conf(18251);
  Mail.AddMailer('noca', C);
  C := Conf(18252);
  C.CaFile := Dir + '/ca.pem';
  C.Encryption := 'smtps';
  Mail.AddMailer('smtps', C);
  C := Conf(18254);
  Mail.AddMailer('login', C);
  C.Encryption := 'tls';
  Mail.AddMailer('require', C);
  C := Conf(18299);
  Mail.AddMailer('dead', C);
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
    P[I] := Spawn('/usr/bin/env', ['python3', '-I', FixturesDir + 'smtp.py', IntToStr(Ports[I]), Modes[I], Dir + '/' + Modes[I], Dir + '/localhost-all.pem']);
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
    for I := 0 to 2 do Stop(P[I]);
  end;
  Finish;
end.
