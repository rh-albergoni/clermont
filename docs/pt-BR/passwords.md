# Senhas e verificação de e-mail

`install:api` já cria as rotas e os controllers para redefinir a senha e verificar o e-mail. Use este capítulo para personalizar ou montar os seus. Tudo daqui fica na unit `Clermont.Passwords`.

## As peças

| Para | Use |
| --- | --- |
| Enviar o link | `Password.SendResetLink(['email', Email])`, que devolve `psResetLinkSent`, `psInvalidUser` ou `psResetThrottled` |
| Trocar a senha | `Password.Reset(['email', Email, 'token', Token, 'password', NewPassword], SavePassword)`, que devolve `psPasswordReset`, `psInvalidToken` ou `psInvalidUser` |
| Usar outro broker ou cuidar dos tokens você mesmo | `Password.Broker('admins')`, `CreateToken`, `TokenExists`, `DeleteToken` |
| Mudar o endereço e o texto do e-mail | `ResetUrlUsing := ScreenAddress`, `ResetMailUsing := MyMessage` |
| Enviar a verificação | `EmailVerification.SendNotification(User)` |
| Consultar ou marcar como verificado | `EmailVerification.HasVerifiedEmail(User)`, `MarkEmailAsVerified(User)` |
| Concluir a verificação | `EmailVerification.Fulfill(Request)` |
| Exigir e-mail verificado numa rota | o middleware `verified` |
| Apagar os códigos vencidos | `./clermont auth:clear-resets` |

## Como redefinir a senha

Por padrão, o link de redefinição vai para `FRONTEND_URL/password-reset/CODE?email=...`. Para levar a outra tela, informe a sua função:

```pascal
function ScreenAddress(User: TAuthenticatable; const Token: string): string;
begin
  Result := 'https://app.example.com/new-password?code=' + Token;
end;

ResetUrlUsing := ScreenAddress;     { no boot }
```

- O código vale uma vez, por 60 minutos, e o banco guarda só o hash dele.
- Pedir de novo antes de 60 segundos não envia outro e-mail.
- O controller gerado apaga os tokens do usuário quando a senha é redefinida.
- Use a regra `bcrypt` junto de `min:8`. Ela recusa senha com mais de 72 bytes, que o algoritmo cortaria em silêncio, ou com byte zero.

**Não revele se a conta existe.** Devolva sempre a mesma mensagem, como faz o controller gerado. O tempo de processador já é igual, mas o envio de SMTP dentro da requisição ainda denuncia. Mande os e-mails pela fila.

## Como verificar o e-mail

- A verificação não exige login. A assinatura da URL é a prova, e o link deixa de valer se o e-mail mudar.
- Ao trocar o e-mail de um usuário, zere `email_verified_at`.
- Usar `verified` com um model sem a coluna `email_verified_at` é erro 500, e não "verificado".

Com `MAIL_MAILER=log` os links aparecem no log. Use isso só em desenvolvimento.
