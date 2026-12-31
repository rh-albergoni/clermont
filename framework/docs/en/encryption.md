# Encryption and hashing

Encrypt what you need to read back later. Hash passwords, which nobody should ever read back. The units are `Clermont.Encryption` and `Clermont.Hash`.

## The functions

| To | Use |
| --- | --- |
| Encrypt and decrypt text | `Crypt.Encrypt` / `Crypt.Decrypt` (raises `EDecrypt` if invalid) or `Crypt.TryDecrypt` |
| Hash and check passwords | `Hash.Make` / `Check` / `NeedsRehash` / `Info` |
| Sign with `APP_KEY` (links, tokens) | `Crypt.Sign(Data)` and `Crypt.CheckSignature` |
| Sign with another key | `HashHmac(Data, Key)` |
| Compare safely | `HashEquals` |
| Generate random bytes | `RandomBytes` |

- Encrypted content is base64 JSON (`iv`, `value`, `mac`, `tag`). Another system with the same `APP_KEY` can read it.
- Passwords use bcrypt `$2y$`. Anything past 72 bytes is cut, and a password with a zero byte is rejected.

## Configuration

Set these in `.env`:

| Variable | Value |
| --- | --- |
| `APP_KEY` | `base64:...`. Generate it with `./clermont key:generate`, or in code with `TEncrypter.GenerateKey` |
| `APP_PREVIOUS_KEYS` | old keys, separated by commas. They still decrypt, and new content uses `APP_KEY` |
| `APP_CIPHER` | `aes-256-cbc` (the default) or `aes-256-gcm` |
| `BCRYPT_ROUNDS` | cost of the password hash, 12 by default |
