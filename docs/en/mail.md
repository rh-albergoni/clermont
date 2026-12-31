# Mail

Each email is a class that knows how to build itself. The unit is `Clermont.Mail`.

## Write an email

Create the class with `./clermont make:mail OrderPaid`. The data it needs comes in through the constructor, and `Build` puts the message together:

```pascal
constructor TOrderPaid.Create(ANumber: Integer);   { TOrderPaid = class(TMailable) }
begin
  inherited Create;
  FNumber := ANumber;
end;

procedure TOrderPaid.Build;
begin
  Subject('Order ' + IntToStr(FNumber) + ' paid').Html('<p>Thanks!</p>').Attach('receipt.txt', 'Receipt');
end;
```

`Html` takes the text as is. Run anything that came from outside through `Str.EscapeHtml`.

You can also use `Text`, `From`, `ReplyTo`, `Bcc`, `Header`, `AttachFile` and `Embed` (for `cid:` images). Without `Text`, the plain text version is made from the HTML.

## Send it

`to` is a reserved word in Pascal, so the method is `ToAddress`:

```pascal
Mail.ToAddress('anna@example.com', 'Anna').Cc('beth@example.com').Send(TOrderPaid.Create(12));
Mail.ToAddress('anna@example.com').Queue(TOrderPaid.Create(13));
```

`Queue` sends through the [queue](queues.md). For a plain text message without a class, use `Mail.Raw`. For another configured mailer, use `Mail.Mailer('x')`.

## Security and errors

- STARTTLS is used if the server offers it. The password never goes to another machine without TLS, unless you turn on `AllowPlainAuth`.
- An address with a line break, comma or space raises `EMail`. In subjects, names and attachments, a line break becomes a space.
- `EMailTransport.Permanent` tells you whether it's worth trying again. When it's True, it isn't.
- The `log` transport writes the text of the email, links included. Use it only in development.

## Settings

Set these in `.env`:

| Variable | Value |
| --- | --- |
| `MAIL_MAILER` | `log` (default), `smtp` or `array` |
| `MAIL_HOST`, `MAIL_PORT` | Mail server |
| `MAIL_USERNAME`, `MAIL_PASSWORD` | Credentials |
| `MAIL_SCHEME` | Empty, `tls`, `smtps` or `none` |
| `MAIL_FROM_ADDRESS`, `MAIL_FROM_NAME` | Default sender |
| `MAIL_EHLO_DOMAIN` | Domain announced to the server |
| `MAIL_ALWAYS_TO` | If set, all mail goes only to this address |

## Test your emails

`Mail.Fake` keeps the messages in memory. Then use `AssertSent`, `AssertQueued` and `AssertNothingSent`, and finish with `Mail.Unfake`.
