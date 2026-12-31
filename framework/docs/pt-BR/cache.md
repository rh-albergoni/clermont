# Cache e limite de requisições

Guarde o resultado de um trabalho demorado e use de novo. O mesmo lugar também serve para travas e limites de requisições.

As units são `Clermont.Cache`, `Clermont.Cache.Database` (liga o driver `database`) e `Clermont.RateLimiter`. Há exemplos compilados em `framework/tests/examples_infra.pas`.

## Grave e leia valores

| Para | Use |
| --- | --- |
| Ler e gravar | `Cache.Get('k', 'x')` / `Cache.Put('k', Value, 60)` / `Cache.Put('k', Value)` |
| Outras operações | `Add` `Forever` `Forget` `Flush` `Has` `Missing` `Pull` `Increment` `Touch` |
| Vários de uma vez | `Cache.Many(['a','b'])` / `Cache.PutMany(['a', 1, 'b', 'x'], 60)` |
| Ler ou calcular | `Cache.Remember('k', 60, Service.Generate)` ou, com argumento, `Cache.Remember('user:' + Id, 60, Load, Id)` |
| Servir o valor antigo enquanto renova | `Cache.Flexible('k', 5, 10, Func)` |
| Agrupar por tag | `Cache.Tags(['a','b']).Put(...)`, `Cache.Tags('a').Flush` (array, redis, null) |
| Escolher onde guardar | `Cache.Store('redis')` |

Você pode guardar `string`, inteiro, booleano, `Double` ou `TJson` (ou qualquer objeto que vira JSON). O `Get` converte o valor sozinho:

```pascal
Cache.Put('name', 'Anna', 600);
Name := Cache.Get('name');          { string }
Total := Cache.Get('total', 0);     { Integer }
Summary := Cache.Remember('summary', 600, Service.Generate); { um TJson novo a cada leitura }
```

### Calcule um valor que falta

Passe para o `Remember` uma função ou um método sem parâmetros que devolve `TCacheValue`. Qualquer dos tipos acima serve de resultado:

```pascal
function TCategoryRepository.BuildList: TCacheValue;
begin
  Result := TCategoryResource.Collection(TCategory.OrderBy('name').Get);
end;
```

- **Remember**: se o valor faltar, uma thread calcula e as outras do mesmo processo esperam o resultado. `CacheNull` não é guardado.
- **Flexible**: uma função comum renova em segundo plano. Um método renova antes de responder, porque o objeto dele pode ser da requisição, e só quem chegou primeiro espera.

## Travas

Uma trava garante que só um processo faça algo por vez.

| Para | Use |
| --- | --- |
| Pegar uma trava | `Cache.Lock('x', 10).Get(Proc)` / `.Block(5)` |
| Soltar em outro processo | `Cache.RestoreLock(Name, Owner)`. Antes, chame `Lock.Detach` e passe `Lock.Owner` ao job |
| Rodar um de cada vez | `Cache.WithoutOverlapping('x', Proc)` |

Uma trava criada em uma requisição é solta no fim dela, mesmo depois de uma exceção.

## Limite de requisições

Conte quantas vezes algo aconteceu e recuse o excesso:

```pascal
if not RateLimiter.Attempt('send:' + Id, 5) then Abort(429, '...');

function ApiLimit(Request: TObject): TLimits;   { limite com nome }
begin
  Result := [Limit.PerMinute(60).By('ip'), Limit.PerDay(1000).By('account')];
end;
RateLimiter.Define('api', ApiLimit);
```

Você também tem `TooManyAttempts`, `Hit`, `Increment`, `Remaining`, `AvailableIn` e `Clear`. A contagem é uma operação atômica do cache.

É isto que o middleware `throttle` usa, e você pode chamar por conta própria:

```pascal
Limit := RateLimiter.Throttle(Key, 60, 60);
Limit := RateLimiter.Throttle('api', RateLimiter.Resolve('api', Request));
```

O resultado tem `Limit.Allowed`, `Limit.Headers` (pronto para `EHttp.Headers`), `Limit.RetryAfter` e `Limit.Blocked` (o índice do limite, para `OnExceeded`).

## Drivers

- **array**: memória do processo, em 64 partes com trava própria, até `CACHE_ARRAY_MB` (64). Cada processo tem o seu.
- **file**: vale entre os processos de uma mesma máquina.
- **database**: usa conexões próprias (`DB_CACHE_POOL`, 4), então um rollback não desfaz contador nem trava.
- **redis**: vale entre todas as máquinas que usam o mesmo servidor.
- **null**: não guarda nada.

Defina no `.env`:

- `CACHE_STORE`: um projeto novo usa `file`. Se nada for definido, vale `array`.
- `CACHE_PREFIX`, `CACHE_PATH`, `CACHE_ARRAY_MB` e `CACHE_LIMITER`.
- `REDIS_CACHE_CONNECTION`: por padrão, `cache`.

### Tabelas do cache

O driver `database` precisa de duas tabelas. Crie a migration delas com `./clermont make:cache-table`. Para MySQL, o SQL também está nas constantes `CacheTableSql` e `CacheLocksTableSql`.

| Tabela | Colunas |
| --- | --- |
| `cache` | `key` varchar(255) chave primária, `value` mediumtext, `expiration` bigint com índice |
| `cache_locks` | `key` varchar(255) chave primária, `owner` varchar(255), `expiration` bigint com índice |

Use a collation `utf8mb4_bin`. Com a padrão, `Key` e `key` seriam o mesmo item. Para apagar os vencidos, chame `Cache.Prune`.

## Limpe o cache

```bash
./clermont cache:clear redis --tags=a,b
./clermont cache:forget key redis
```

O nome do cache e as tags são opcionais. O cache `array` mora na memória de cada processo, então não dá para limpar o do servidor pelo terminal.
