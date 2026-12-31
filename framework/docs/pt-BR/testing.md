# Testes

O Clermont tem suas próprias ferramentas de teste. Você envia requisições para a API, confere o JSON e olha o banco, tudo em um processo só.

## Rode os testes

```text
./clermont make:test CustomerTest          tests/Feature/CustomerTest.pas
./clermont make:test SumTest --unit        tests/Unit/SumTest.pas
./clermont test                            compila o app com tests/ e roda tudo
./clermont test --filter=CustomerTest      expressão regular sobre Tests\Feature\CustomerTest::TestCreatesCustomer
./clermont test tests/Feature/CustomerTest.pas  --testsuite=Unit  --stop-on-failure
./clermont test --parallel -p4             um processo por núcleo, ou quantos o -p disser, cada um com seu banco
./clermont test --leaks                    em debug: repete cada teste e reprova os que vazam memória
```

Com `--parallel`, os bancos se chamam `name_test_1`, `name_test_2` e assim por diante. `--recreate-databases` cria esses bancos de novo.

O código de saída é 0 só se tudo passou. Um teste sem asserção aparece com `!`, e um pulado (`MarkTestSkipped`) com `-`.

### Prepare o banco de testes

Antes da primeira execução, preencha `DB_*` no `.env.testing` com um banco usado só para testes. **As tabelas dele são apagadas.**

O `.env.testing` vai para o git. Se houver senha, passe por fora com `DB_PASSWORD=... ./clermont test`. O ambiente ganha do arquivo.

Para proteger seus dados, nenhuma conexão abre se:

- `APP_ENV` não for `testing`
- o nome do banco não tiver `test`
- for o mesmo banco do `.env`

## Escreva um teste

Todo método `published` que começa com `Test` é um teste:

```pascal
TCustomerTest = class(TTestCase)
private
  procedure OneCustomer(Json: TAssertableJson);
public
  function Traits: TTestTraits; override;            { Result := [RefreshDatabase] }
published
  procedure TestCreatesCustomer;
  procedure TestList;
end;

procedure TCustomerTest.TestCreatesCustomer;
begin
  PostJson('/api/customers', ['name', 'Anna'])
    .AssertCreated
    .AssertJsonPath('name', 'Anna')
    .AssertJsonMissingPath('password');
  AssertDatabaseHas('customers', ['name', 'Anna']);
end;

initialization
  RegisterTest(TCustomerTest);
```

- Cada teste ganha um objeto novo e um escopo próprio, então não há `Free`.
- `SetUp` e `TearDown` precisam chamar `inherited`.
- O que vale para todos os testes fica em `tests/TestCase.pas`.
- O exemplo completo, que compila, está em `framework/docs/examples/testing.pas`.

### O que volta ao início entre os testes

Tudo o que um teste muda volta ao que era:

- o container, a config e o relógio
- `Http`, `Mail` e `Storage` falsos, e as mensagens do mailer `array`
- o cache `array`, inclusive o que o limitador contou nele
- o idioma, o fuso, os middlewares e os listeners de eventos
- as conexões padrão de fila e de cache
- o banco

## O que dá para fazer em um teste

| Para | Use |
| --- | --- |
| Preparar o banco | `Traits`: `[RefreshDatabase]`, `[DatabaseMigrations]` ou `[DatabaseTruncation]` |
| Popular o banco | `function Seeder: TSeederClass; override;`, ou `Seed(TXSeeder)` no meio do teste |
| Fazer uma requisição | `PostJson(Url, [...])`. Também `Get`, `Put`, `Patch`, `Delete`, `Head`, `Options`, `Json`, `Call` |
| Enviar um arquivo | `Post(Url, ['photo', UploadedFile.Fake.Image('a.png', 100, 100).Size(500)])` |
| Definir cabeçalhos e credenciais | `WithHeaders(['X-A', '1'])`, `WithToken`, `WithBasicAuth`, `WithCookie` |
| Agir como um usuário | `ActingAs(User, 'api')`, `ActingAsGuest` |
| Desligar partes | `WithoutMiddleware`, `WithoutExceptionHandling` |
| Seguir redirecionamentos | `FollowingRedirects` |
| Conferir o JSON | `AssertJson(['paid', True])`: contém estes valores, com o tipo certo (`1` não é `'1'`) |
| Conferir com um método | `AssertJson(OneCustomer)`, um método do teste |
| Conferir a estrutura | `AssertJsonStructure(['data.*.{id,name}'])` |
| Ler um valor da resposta | `AssertEquals(1, Response.Json('data.id'))`, `Response.JsonInt('data.id')`, `Response.JsonStr(...)` |
| Ver a resposta | `Dump`, `DD`, `DumpHeaders`, `DDHeaders` |
| Conferir o banco | `AssertDatabaseHas(TCustomer, [...])`, ou o nome da tabela |
| Mexer no relógio | `Travel(5).Days`, `TravelTo`, `TravelBack`, `FreezeTime`, `FreezeSecond` (para `Carbon`, não para `Now`) |
| Esperar uma exceção | `ExpectException(EX)`, `ExpectExceptionMessage` ou `AssertThrows(EX, Method)` |
| Trocar um serviço | `Stub := Mock<TFakePayment>(IPayment)`, com uma classe escrita por você |

## JSON fluente

Para conferir uma resposta em detalhes, escreva um método que recebe o JSON:

```pascal
procedure TCustomerTest.OneCustomer(Json: TAssertableJson);
begin
  Json.WhereType('id', 'integer').Has('name').Missing('password');   { sem Etc, qualquer outro campo reprova o teste }
end;

procedure TCustomerTest.ListBody(Json: TAssertableJson);
begin
  Json.Has('data', 3, OneCustomer);   { 3 itens, e OneCustomer confere o primeiro }
end;
```

Você também tem `Where`, `WhereNot`, `WhereAll`, `WhereContains`, `HasAll`, `HasAny`, `First` e `Each`.

## Banco

`RefreshDatabase` migra uma vez por execução e roda cada teste em uma transação desfeita no fim. O seu app nem percebe:

- `BeginTransaction` e `Commit` funcionam normalmente, `Db.TransactionLevel` começa em 0 e `AfterCommit` roda no commit do app.
- Se um teste criar ou alterar uma tabela, o MySQL confirma a transação. O framework percebe, e o próximo teste migra de novo.
- Os ids não voltam a 1.

`DatabaseTruncation` grava de verdade e esvazia as tabelas depois. Use para código que roda em outras threads.

As asserções são `AssertDatabaseHas`, `AssertDatabaseMissing`, `AssertDatabaseCount`, `AssertDatabaseEmpty`, `AssertSoftDeleted`, `AssertNotSoftDeleted`, `AssertModelExists`, `AssertModelMissing` e `ExpectsDatabaseQueryCount(2)`.

## Fila

Em um teste, `DispatchAfterResponse` roda logo depois da resposta, na mesma thread e dentro da transação do teste. Fora de uma requisição, não roda.

Para conferir quais jobs foram despachados, veja [Filas](queues.md).

## Comandos e dublês

Você pode testar um comando do console ou colocar uma classe falsa no lugar de um serviço:

```pascal
Cli('greeting').ExpectsQuestion('Your name?', 'Anna').ExpectsOutput('Hi, Anna').AssertExitCode(0);

TFakePayment = class(TSpy, IPayment)
  function Charge(Value: Currency): Boolean;         { begin Called('Charge', [Value]); Result := True; end; }
end;

Stub := Mock<TFakePayment>(IPayment);
PostJson('/api/pay', ['value', 12.5]).AssertJson(['paid', True]);
Stub.AssertCalledWith('Charge', [12.5]);
```

O comando só executa em `Run` ou em uma asserção (`AssertExitCode`, `AssertSuccessful`, `AssertFailed`).

Para o resto, há `Mail.Fake`, `Http.Fake` e `Storage.Fake`.

## Se você escreve módulos do framework

- `ActingAsHook` (`Clermont.Testing.Http`) é chamado em `ActingAs` e antes de cada requisição, já no escopo dela. Com `Clermont.Auth` no app, o hook padrão faz `Auth.User` valer também no corpo do teste.
- `AfterEachTest(Proc)` desfaz o estado global do módulo, como `Queue.Fake`. `BeforeEachTest` e `ParallelToken` completam o conjunto.
