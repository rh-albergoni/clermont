# O que não há, e por quê

O Clermont não tenta fazer tudo. Este capítulo lista o que você pode procurar e não achar, o motivo e o que usar no lugar. Passe por aqui antes de gastar tempo procurando.

Quatro motivos explicam a maior parte da lista:

- O Free Pascal 3.2.2 não tem função anônima nem informação sobre os métodos em tempo de execução.
- Tudo é compilado em um executável só, então não há nada para descobrir ou guardar em cache ao subir.
- Os bancos suportados são o MySQL 8 e o SQLite.
- É um framework de API, sem páginas e sem sessão.

## Banco: migrations, seeders e factories

### Comandos

- **`--path` e `--realpath`:** as migrations são compiladas no programa.
- **`db`, que abre o cliente do banco:** dependeria de ter o cliente `mysql` instalado.
- **`--seed` junto com `--database`:** os seeders gravam pela conexão padrão. O comando recusa em vez de gravar no banco errado.
- **Comandos fora do Unix:** não testados. Sem detecção de terminal, a confirmação em produção exige `--force`.

### Migrations

- **Modificadores só do PostgreSQL** (`using`, `generatedAs`, `always`, `language`, `online`) e `vector`: o MySQL 8 não tem.
- **`after('x', closure)`, `whenTableHasColumn` e afins:** a linguagem não tem closure. Use `.After` em cada coluna e `if Schema.HasColumn`.
- **Uma migration com `Connection` própria** não pode abrir transação nem desligar chaves estrangeiras nessa outra conexão, porque cada thread segura uma só. Nesse caso, rode com `--database=x`.
- **MariaDB:** não testado. Colunas invisíveis e SRID têm outra sintaxe lá.

### Seeders e factories

- **Seeders** não têm injeção de dependências em `Run`.
- **Factories** não têm `lazy`, `insert`, `crossJoinSequence` nem `connection`, e nem métodos mágicos como `hasPosts`. Use `Has(TPostFactory.New)`.
- **O Faker** só fala `en_US` (o padrão) e `pt_BR`.

## Validação

- **`email:spoof` e `email:filter_unicode`:** detectar caracteres parecidos exige as tabelas do ICU.
- **Comentários em um e-mail** (`anna(x)@b.com`) são válidos na RFC, mas aqui são recusados.
- **`timezone:per_country`:** exigiria manter uma tabela de países e fusos.
- **`Rule.forEach`:** não compensa sem função anônima. `Sometimes` com `Item` cobre o caso comum.
- **`JsonSchema.Rules`:** fora do escopo da validação de requisições.
- **`unique` e `exists` com outra conexão** (`connection.table`) ou com o nome da classe de um model: o nome da tabela basta, porque essas regras usam um banco só.
- **`where` com closure em `unique` e `exists`:** use `Where`, `WhereNot`, `WhereIn`, `WhereNull` e outros.
- **`dimensions` com AVIF e HEIC:** o tamanho fica em caixas aninhadas do arquivo. A regra reprova esses formatos.
- **`date`:** nomes de mês ("31 December 2026") e dias da semana ("next monday") não são lidos.
- **`date_format`:** não aceita `e`, `S`, `z` nem `W`.
- **`encoding`:** só utf-8, ascii, iso-8859-1 e windows-1252.
- **Consulta de DNS e haveibeenpwned:** os ganchos existem, mas não há implementação pronta. Não havia rede para testar uma.

## Idiomas

- **`lang/vendor/package`:** não há pacotes.
- **`Lang.Stringable`:** passe o valor já convertido em texto.

## HTTP, rotas e linha de comando

### Rotas e controllers

- **Um parâmetro no meio de um trecho** (`/{name}.pdf`, `/user-{id}`): as rotas comparam trechos inteiros.
- **`Route.Controller(X).Group` com o nome do método em texto:** os métodos não têm informação em tempo de execução. Use `Route.Controller<T>`.
- **Middleware de controller com `only` e `except`:** a classe não sabe o nome do próprio método. Use `.MiddlewareFor` ou `.Middleware` na rota.
- **`ScopeBindings` e `WithTrashed`** dependem de o model implementar `ResolveChildRouteBinding` e `ResolveSoftDeletableRouteBinding`.
- **`_method` e `X-HTTP-Method-Override`:** existem para formulários HTML.

### O servidor

- **HTTPS:** o servidor não atende direto. Ponha o nginx ou outro proxy na frente.
- **Pipelining**, que é mandar várias requisições na mesma conexão sem esperar a resposta: só a primeira é atendida e as outras são descartadas. Navegadores, nginx e bibliotecas HTTP não fazem isso. Assim, uma requisição escondida no corpo de outra nunca é executada.
- **Respostas 413** saem em texto puro. O servidor recusa antes de ler o corpo, então os middlewares não rodam, nem o de CORS.
- **Windows e macOS:** só o Linux foi testado. No Windows, use o WSL. A imagem Docker existe só para x86-64.

### A ferramenta `clermont`

- **`make:enum`, `make:class`, `make:cast` e `make:scope`:** um enumerado é uma linha no model e um escopo é um método do model. Para uma classe, use `make:service`.
- **Uma opção global `--env=testing`:** use a variável, como em `APP_ENV=testing ./clermont migrate`.
- **`route:cache` e `config:cache`:** as rotas e a configuração já são montadas uma vez só, quando o processo inicia.

### Detalhes do Pascal

- **`Now`** usa o fuso do sistema (a variável `TZ`), não o `app.timezone`. Para o fuso do app, use `Carbon.Now`.
- **`case text of`** não existe em `{$mode delphi}`. Use `IndexStr` ou uma unit em `{$mode objfpc}`.
- **`Obj(['x', nil])`** compila em `{$mode delphi}`. Em `{$mode objfpc}`, escreva `TObject(nil)`.

## Infraestrutura

### Cache, Redis e criptografia

- **Cache:** não há `memo`, `funnel`, `failover`, `rememberWithWarmth`, memcached nem dynamodb. Tags não funcionam em `file` e `database`, e `FlushLocks` não funciona em `file`.
- **A proteção do `Remember` contra avalanche** vale dentro de um processo. Com vários servidores, cada um calcula o valor uma vez. Use `Lock` se isso pesar.
- **Relógio:** a validade de cache, travas e limites usa a hora do sistema. Se o relógio voltar uma hora, o que já estava gravado dura uma hora a mais.
- **Redis:** sem cluster, sentinel, `SUBSCRIBE` nem RESP3.
- **Argon2id:** o mORMot só oferece com OpenSSL 3.2 ou mais novo. O ambiente de testes tem o 3.0, então não deu para testar. `Hash.Check` devolve False para esses hashes.
- **Cifrar objetos inteiros:** `Crypt.Encrypt` trabalha com texto.

### Arquivos, cliente HTTP, e-mail e log

- **S3:** não há envio em partes, então o arquivo inteiro passa pela memória. `Checksum` baixa o arquivo.
- **Storage:** sem ftp, sftp nem discos `scoped` ou `read-through`, e sem `download()`, que é uma resposta HTTP.
- **Cliente HTTP:** sem digest, cookies entre requisições, `batch`, HTTP/2, compressão nem corpo em stream. Um DNS lento pode passar do `ConnectTimeout`.
- **E-mail:** sem DKIM, que você pode deixar com o servidor de saída. Sem endereços com acento (SMTPUTF8/IDN), sem mailgun, ses ou postmark pela API deles e sem várias mensagens por conexão.
- **Log:** sem `syslog`, `papertrail`, `tap` nem `monthly`.

### Texto, números e datas

- **Str e Number:** sem `markdown`, `apa`, `transliterate`, expressões regulares, `Number.Spell` nem `forHumans`. Os únicos idiomas são `en` e `pt_BR`.
- **Plurais** cobrem as regras comuns e uma lista de exceções.
- **Carbon:** sem intervalos nem períodos, e sem textos como `next monday`. A precisão é de um milissegundo.

## Consultas, ORM, paginação e resources

### Consultas

- **Closures:** `where(fn)`, `when(fn)` e `with(['x' => fn])` viram `WhereGroup`/`EndGroup`, `When(Condition)` e consultas passadas como argumento. Para `findOr` e `firstOr` com closure, teste se veio nil.
- **`cursor()`** lê o resultado inteiro aos poucos e prende uma conexão. `Lazy` faz o mesmo papel em lotes, sem prender nenhuma.
- **`Db`:** sem vários conjuntos de resultado, parâmetros com nome nem `useWritePdo`. Para ir ao servidor de escrita, leia dentro de uma transação.
- **Outros bancos:** sem Vitess, PostgreSQL nem SQL Server. O SQL de cada banco fica no dialeto dele (`Clermont.Db.MySql` e `Clermont.Db.Sqlite`).
- **`afterQuery`:** não há.

### SQLite

As mesmas migrations, consultas e models rodam no SQLite e no MySQL. O driver completa o que falta no SQLite: texto que ignora maiúsculas e acentos, tipos e tamanhos conferidos, funções de data, busca full-text, upsert, update com join e mudança em colunas que já existem.

Isto levanta uma exceção, porque o SQLite não tem como fazer:

- **Colunas geometry, índices spatial, colunas invisíveis e lateral join.**
- **O operador `^`** no `Where`.
- **Alterar, dentro de uma transação, uma tabela para a qual outras apontam.** Faça fora dela.
- **Um update com join que muda a tabela do join.**

E isto funciona de outro jeito:

- **Uma gravação por vez.** As outras esperam até 5 segundos e depois recebem `EDbDeadlock`. Ler nunca espera.
- **A busca full-text e o `like`** leem todas as linhas. Em tabela grande, use o MySQL.
- **SQL cru vai direto para o SQLite.** `5/2` dá 2, e `INTERVAL` e `GROUP_CONCAT ... SEPARATOR` não existem.
- **Decimais** guardam cerca de 15 dígitos.
- **Nomes de índice** são únicos no banco inteiro, e não por tabela.
- **A ordem das colunas (`After`, `First`) e os comentários** são ignorados.
- **Outros programas que abrem o arquivo** não conhecem a colação `clermont_ci`. Eles mostram os dados, mas não ordenam nem filtram algumas colunas de texto.
- **Versão:** SQLite 3.35 ou mais novo. Testado com o 3.45.

### Models

- **Um pivô com model próprio (`using`):** leia `Pivot['column']`. Não existem eventos no pivô.
- **Carga automática (`automaticallyEagerLoadRelationships`):** use `Include` e `PreventLazyLoading`.
- **Casts próprios, `withCasts`, `AsBinary`, vetores e coleções de enumerados:** use uma propriedade com getter e setter.
- **Uma coleção própria por model:** não há.
- **`#[Refreshes]`:** chame `Refresh` depois de gravar.
- **Relações dinâmicas (`resolveRelationUsing`) e chave primária composta:** não há.
- **Uma propriedade `TNullable`** precisa ficar em `public` e ser registrada com `Model.Nullable`, porque o FPC 3.2 não publica records.
- **Microssegundos (`DATETIME(6)`):** `Db.Table` lê e grava as 6 casas. `Now` e o JSON dos models têm milissegundos.
- **Tetos:** 64 relações por model e 32 conexões nomeadas.

### Resources

- **JSON:API** (`JsonApiResource`, sparse fieldsets, includes pela URL): fora do escopo.

## Filas, eventos, agendador e notificações

### Filas

- **`Dispatch(Job).OnQueue(...)`:** o Pascal não avisa quando a instrução termina. As opções vêm antes: `Job.OnQueue(...).Dispatch`.
- **Closures em filas, lotes e cadeias:** use jobs ou funções registradas (`Bus.BatchCallback`).
- **Matar a thread de um job que estourou o tempo:** não é seguro em Pascal. O capítulo de filas explica a política.
- **`Interruptible.Interrupted()`:** o job consulta `Interrupted`. Nenhuma outra thread chama o job no meio.
- **Jobs com debounce, `CountCrashesAsExceptions` e `Queue.Forward`:** não há. Também não há `dontRetry` no tratador de erros, e para isso você pode usar `TFailOnException`.
- **Conexões:** sem `sqs`, `beanstalkd`, `background` nem `failover`. Jobs falhos e lotes não podem ficar no DynamoDB.
- **`queue:listen`:** use `serve --watch` e `queue:work`.
- **Trocar jobs com outro sistema:** o formato do job é próprio do Clermont.
- **Renovar a reserva de um job longo:** `retry_after` precisa ser maior que o maior `Timeout`.
- **Um lote na fila `redis`:** a conta fica no banco e o job, no Redis. Se o processo morrer entre os dois, o job é contado de novo. Na fila `database` é uma transação só.

### Eventos e agendador

- **Eventos:** sem `shouldBeDiscovered`, broadcast nem `event:cache`, já que tudo é resolvido na compilação. Não há `Defer` para os eventos de model, que têm observers próprios.
- **Agendador:** sem `emailOutputTo` e sem tarefas `Call` em segundo plano. Você não pode usar `Schedule` direto em `Cli.Command(...)`. Use `Schedule.Command`.

### Notificações

- **Canais:** sem broadcast, Slack nem Vonage. Escreva um canal com `Notification.Extend`.
- **Mensagens:** sem `locale`, views nem markdown. Os únicos anexos são os do `TMailable`, não há no `TMailMessage`.

## Autenticação e autorização

- **Sessão, "lembrar de mim", `logoutOtherDevices` e SPA por cookie:** a API não tem sessão. O equivalente é apagar tokens.
- **Cache do token de API:** pouparia uma busca por chave primária e atrasaria uma revogação feita direto no banco.
- **Passkeys, dois fatores, OAuth e login social:** não há.
- **JWT:** só HS256, RS256 e ES256, com uma chave por vez (sem `kid` nem JWKS). Trocar a chave invalida os tokens.
- **Gate:** sem `guessPolicyNamesUsing` nem `Gate.Resource`. A policy se registra na própria unit.
- **`password.confirm`:** só com guards de token (tokens, jwt).
- **`QUEUE_CONNECTION=sync`:** o e-mail de redefinição de senha sai durante a requisição, e a demora do SMTP denuncia quais contas existem.

## Testes

### O que você não vai achar

- **Cobertura (`--coverage`):** o FPC não gera dados de cobertura. Também não há `--profile`, `--compact` nem `--list-tests`.
- **Mock de facade e `partialMock`** (`Cache.Expects(...)`): a linguagem não tem proxies dinâmicos. Escreva a classe falsa e use `Mock<T>`. Para e-mail, HTTP e arquivos, há as versões `Fake`.
- **`TSpy`** só serve para interface, já que uma classe não pode herdar de `TSpy` e da sua classe abstrata ao mesmo tempo.
- **Closures** em `AssertJsonPath`, `Where`, `Travel` e `AssertThrows`: passe um método do teste, ou compare depois.
- **`ExpectsSearch`, eventos de console, `WithoutDeprecationHandling`, sessão e views:** não existem aqui.

### Comportamentos para ter em mente

- **`Cli('x')` sozinho não executa.** Termine com `.Run` ou com uma asserção. Senão o teste falha e avisa.
- **`RefreshDatabase` e outras threads:** `Http.Pool`, a renovação do cache em segundo plano e afins usam outra conexão e não enxergam a transação do teste. Use `DatabaseTruncation`.
- **Rotas, observers, listeners de `Db.Listen` e limitadores** registrados dentro de um teste ficam até o processo terminar. Registre no boot.
- **Um cache em `file`, `redis` ou `database`** não é limpo entre os testes. Só o `array` é. Com `--parallel`, os processos compartilham esses caches. O arquivo `.env.testing` já usa `array`.
- **`UploadedFile.Fake.Image`** não faz WebP, e `Create` não simula o conteúdo de docx, xlsx, mp4 e afins. Use `CreateWithContent`.
- **`UploadedFile` dentro de uma lista:** mande um por campo, com `'photos[0]'` e `'photos[1]'` no nome.
- **`--parallel`** divide por classe, não por teste, e só foi feito para Unix.
