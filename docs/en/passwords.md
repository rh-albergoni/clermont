# Passwords and email verification

`install:api` already creates the routes and controllers for resetting a password and verifying an email. Use this chapter to customize them or build your own. Everything here is in the `Clermont.Passwords` unit.

## The pieces

| To | Use |
| --- | --- |
| Send the link | `Password.SendResetLink(['email', Email])`, which returns `psResetLinkSent`, `psInvalidUser` or `psResetThrottled` |
| Change the password | `Password.Reset(['email', Email, 'token', Token, 'password', NewPassword], SavePassword)`, which returns `psPasswordReset`, `psInvalidToken` or `psInvalidUser` |
| Use another broker, or handle tokens yourself | `Password.Broker('admins')`, `CreateToken`, `TokenExists`, `DeleteToken` |
| Change the address and text of the email | `ResetUrlUsing := ScreenAddress`, `ResetMailUsing := MyMessage` |
| Send the verification | `EmailVerification.SendNotification(User)` |
| Check or mark as verified | `EmailVerification.HasVerifiedEmail(User)`, `MarkEmailAsVerified(User)` |
| Complete the verification | `EmailVerification.Fulfill(Request)` |
| Require a verified email on a route | the `verified` middleware |
| Delete expired reset codes | `./clermont auth:clear-resets` |

## Resetting a password

By default, the reset link goes to `FRONTEND_URL/password-reset/CODE?email=...`. To send people to another page, set your own function:

```pascal
function ScreenAddress(User: TAuthenticatable; const Token: string): string;
begin
  Result := 'https://app.example.com/new-password?code=' + Token;
end;

ResetUrlUsing := ScreenAddress;     { at boot }
```

- The code works once, for 60 minutes, and the database stores only its hash.
- Asking again within 60 seconds doesn't send another email.
- The generated controller deletes the user's tokens when the password is reset.
- Add the `bcrypt` rule next to `min:8`. It rejects a password over 72 bytes, which the algorithm would silently cut, or one with a zero byte.

**Don't reveal whether the account exists.** Always return the same message, as the generated controller does. The CPU time is already the same, but sending SMTP inside the request still gives it away. Send the emails through the queue.

## Verifying an email

- Verification doesn't require login. The URL signature is the proof, and the link stops working if the email changes.
- When you change a user's email, clear `email_verified_at`.
- Using `verified` with a model that has no `email_verified_at` column is a 500 error, not "verified".

With `MAIL_MAILER=log` the links show up in the log. Use that only in development.
