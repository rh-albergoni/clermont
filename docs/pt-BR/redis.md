# Redis

A unit `Clermont.Redis` traz o cliente Redis do próprio framework (RESP2), com pool de conexões. Não há nada a instalar no servidor da
aplicação.

## Usando o Redis

Com a conexão definida no `.env`, chame `Redis` em qualquer lugar do app:

| Para | Escreva |
| --- | --- |
| Ler e gravar | `Redis.Get('k')`, `Redis.TryGet('k', Value)` / `Redis.Put('k', 'v', 60)` (`set` é palavra reservada) |
| Rodar qualquer comando | `Redis.Command(['LRANGE', 'k', '0', '-1']).AsStrings` (sem o prefixo) |
| Mandar vários comandos de uma vez | `Replies := Redis.Pipeline.Put('a', '1').Incr('b').Execute` / `Redis.Transaction...Execute` |
| Rodar um script Lua | `Redis.Eval(Script, [Keys], [Args])` (usa EVALSHA) |
| Usar outra conexão | `Redis.Connection('x')`, criada com `AddConnection` |

Também há métodos para chaves, hashes, listas (`BLPop` espera por um item), conjuntos, conjuntos ordenados e `Publish`.

## Comandos recusados e erros

`Command` e `Pipeline` recusam `SELECT`, `MULTI`, `WATCH`, `SUBSCRIBE` e outros que mexem na conexão. Ela volta para o pool, e a próxima
requisição herdaria esse estado. Use `Transaction`, ou `AddConnection` para outro banco.

Um comando enviado **nunca** é repetido sozinho, então um INCR nunca conta duas vezes. Só a tentativa de conexão se repete.

Os erros são `ERedis` (o servidor recusou o comando), `ERedisLost` (sem conexão, ou ela caiu) e `ERedisBusy` (nenhuma conexão livre no
pool).

## Configuração

Preencha no `.env`:

| Variável | O que define |
| --- | --- |
| `REDIS_URL` | tudo em um endereço só, no lugar de `REDIS_HOST` |
| `REDIS_HOST` | servidor, ou um socket como `/path/redis.sock` |
| `REDIS_PORT`, `REDIS_USERNAME`, `REDIS_PASSWORD` | porta e login |
| `REDIS_DB`, `REDIS_CACHE_DB` | banco principal e banco do cache |
| `REDIS_PREFIX` | prefixo das chaves |
| `REDIS_TLS` | `require` ou `insecure`, que não confere o certificado |
| `REDIS_CA_FILE` | arquivo da autoridade certificadora |
| `REDIS_POOL` | quantidade de conexões |
| `REDIS_MAX_RETRIES`, `REDIS_BACKOFF_BASE` | novas tentativas de conexão e a espera entre elas |
