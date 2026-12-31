# E-mail

Cada e-mail é uma classe que sabe se montar. A unit é `Clermont.Mail`.

## Escreva um e-mail

Crie a classe com `./clermont make:mail OrderPaid`. O que o e-mail precisa entra pelo construtor, e `Build` monta a mensagem:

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

`Html` recebe o texto pronto. Passe o que veio de fora por `Str.EscapeHtml`.

Você também pode usar `Text`, `From`, `ReplyTo`, `Bcc`, `Header`, `AttachFile` e `Embed` (para imagens `cid:`). Sem `Text`, a versão em texto simples sai do HTML.

## Envie

`to` é uma palavra reservada do Pascal, por isso o método se chama `ToAddress`:

```pascal
Mail.ToAddress('anna@example.com', 'Anna').Cc('beth@example.com').Send(TOrderPaid.Create(12));
Mail.ToAddress('anna@example.com').Queue(TOrderPaid.Create(13));
```

`Queue` envia pela [fila](queues.md). Para uma mensagem de texto simples sem classe, use `Mail.Raw`. Para outro mailer configurado, use `Mail.Mailer('x')`.

## Segurança e erros

- O STARTTLS é usado se o servidor oferecer. A senha não vai sem TLS para outra máquina, a não ser que você ligue `AllowPlainAuth`.
- Endereço com quebra de linha, vírgula ou espaço gera `EMail`. Em assunto, nomes e anexos, a quebra de linha vira espaço.
- `EMailTransport.Permanent` diz se vale a pena tentar de novo. Quando é True, não vale.
- O transporte `log` escreve o texto do e-mail, com os links. Use só em desenvolvimento.

## Configuração

Defina no `.env`:

| Variável | Valor |
| --- | --- |
| `MAIL_MAILER` | `log` (padrão), `smtp` ou `array` |
| `MAIL_HOST`, `MAIL_PORT` | Servidor de e-mail |
| `MAIL_USERNAME`, `MAIL_PASSWORD` | Credenciais |
| `MAIL_SCHEME` | Vazio, `tls`, `smtps` ou `none` |
| `MAIL_FROM_ADDRESS`, `MAIL_FROM_NAME` | Remetente padrão |
| `MAIL_EHLO_DOMAIN` | Domínio anunciado ao servidor |
| `MAIL_ALWAYS_TO` | Se preenchido, todo e-mail vai só para esse endereço |

## Teste seus e-mails

`Mail.Fake` guarda as mensagens na memória. Depois use `AssertSent`, `AssertQueued` e `AssertNothingSent`, e termine com `Mail.Unfake`.
