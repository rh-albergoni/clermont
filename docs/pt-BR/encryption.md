# Criptografia e hash

Cifre o que você precisa ler de novo depois. Use hash nas senhas, que ninguém deve ler de volta. As units são `Clermont.Encryption` e `Clermont.Hash`.

## As funções

| Para | Use |
| --- | --- |
| Cifrar e decifrar texto | `Crypt.Encrypt` / `Crypt.Decrypt` (gera `EDecrypt` se for inválido) ou `Crypt.TryDecrypt` |
| Gerar e conferir o hash de senhas | `Hash.Make` / `Check` / `NeedsRehash` / `Info` |
| Assinar com a `APP_KEY` (links, tokens) | `Crypt.Sign(Data)` e `Crypt.CheckSignature` |
| Assinar com outra chave | `HashHmac(Data, Key)` |
| Comparar com segurança | `HashEquals` |
| Gerar bytes aleatórios | `RandomBytes` |

- O conteúdo cifrado é JSON em base64 (`iv`, `value`, `mac`, `tag`). Outro sistema com a mesma `APP_KEY` consegue ler.
- As senhas usam bcrypt `$2y$`. O que passa de 72 bytes é cortado, e senha com byte zero é recusada.

## Configuração

Defina no `.env`:

| Variável | Valor |
| --- | --- |
| `APP_KEY` | `base64:...`. Gere com `./clermont key:generate`, ou no código com `TEncrypter.GenerateKey` |
| `APP_PREVIOUS_KEYS` | chaves antigas, separadas por vírgula. Elas ainda decifram, e o conteúdo novo usa a `APP_KEY` |
| `APP_CIPHER` | `aes-256-cbc` (o padrão) ou `aes-256-gcm` |
| `BCRYPT_ROUNDS` | custo do hash da senha, 12 por padrão |
