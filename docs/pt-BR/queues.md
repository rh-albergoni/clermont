# Filas

Tem trabalho que demora demais para o cliente ficar esperando, como enviar uma nota ou importar uma planilha. Coloque isso em um job, e um worker executa em segundo plano.

As units são `Clermont.Queue` e `Clermont.Queue.Middleware`. Com `Clermont.Providers` no app, tudo já vem ligado. Crie um job com `./clermont make:job SendInvoice`.

## Escreva um job

Um job é uma classe com as opções em `Configure` e o trabalho em `Handle`:

```pascal
TSendInvoice = class(TJob)
published
  property Order: TOrder read FOrder write FOrder;                      { dado: vai só a chave }
  property Copies: Integer read FCopies write FCopies;                  { dado }
  property Invoices: TInvoiceService read FInvoices write FInvoices;    { dependência: injetada }
end;

procedure TSendInvoice.Configure;
begin
  QueueName := 'invoices';
  Tries := 5;
  Backoff := [10, 60, 300];
  Timeout := 30;
end;

procedure TSendInvoice.Handle;
begin
  Invoices.Send(Order);
end;

initialization
  RegisterJob([TSendInvoice, TReindex, TImport]);
```

### Dado ou dependência?

Cada propriedade `published` é um dado, que viaja com o job, ou uma dependência, que o container preenche na hora de executar.

- **Dependência**: interface, classe registrada no container ou classe que herda de `TInjectable` ou `TService`. Não é gravada.
- **Dado**: toda outra propriedade `published` com `read` e `write`. Vale para números, texto UTF-8, datas, dinheiro, booleanos, enums, sets, arrays desses tipos, `TJson`, models, coleções de models e objetos simples.
- **Models**: só a chave é gravada. O worker lê o model de novo no banco, sem escopos globais e mesmo que tenha passado por soft delete.
- Para deixar uma propriedade de fora, marque com `stored False`.

Um model que vai em lista, ou que recebe notificação pela fila, precisa de `RegisterTypes([TOrder, TUser]);`. O comando `make:model` já coloca essa linha.

### Um job pode rodar mais de uma vez

A garantia é de *pelo menos uma vez*. O job só sai da fila depois de terminar. Se o processo morrer no meio, ele volta depois de `retry_after`. Por isso, escreva jobs que possam rodar de novo sem problema.

## Despache jobs

Crie o job, escolha as opções e chame `Dispatch`:

```pascal
TSendInvoice.Create(Order).Dispatch;
TSendInvoice.Create(Order, 2).OnQueue('urgent').Delay(60).AfterCommit.Dispatch;
TSendInvoice.Create(Order).DispatchIf(Order.Total > 0);
TSendInvoice.Create(Order).DispatchSync;
Bus.Chain([TSendInvoice.Create(Order), TImport.Create(1)]).CatchDo(ChainBroke).Dispatch;
Bus.Batch([TImport.Create(1), TImport.Create(2)]).Name('Spreadsheet').ThenDo(ImportReady).AllowFailures.Dispatch;
Bus.Bulk([TImport.Create(1), TImport.Create(2)]);
```

As opções vêm **antes** de `Dispatch`. No Pascal não dá para saber que a linha terminou, então `Dispatch(Job).OnQueue(...)` mandaria o job cedo demais. Sem o `.Dispatch` no fim, nada é enviado.

`Dispatch` devolve o uuid, ou `''` se o job é único e já está na fila.

Você também pode usar `DispatchUnless`, `DispatchAfterResponse`, `BeforeCommit`, `WithoutDelay`, `PrepareForDispatch`, `Queue.Push` e `Queue.Later`.

### Cadeias e lotes

Uma cadeia executa os jobs um depois do outro. Um lote executa em qualquer ordem e avisa quando todos terminam.

Registre no boot as funções que eles chamam, porque quem as chama é outro processo:

```pascal
Bus.BatchCallback('import.ready', ImportReady);
Bus.ChainCallback('chain.broke', ChainBroke);
Queue.Route(TImport, 'heavy', 'redis');
```

- No lote, `ThenDo`, `CatchDo` e `FinallyDo` aceitam também um job.
- Dentro do job você tem `Batch.Cancelled`, `Batch.Add`, `Batch.Cancel`, `PrependToChain` e `AppendToChain`.
- O controller pode devolver `Bus.FindBatch(Id)` direto.
- Um lote sem jobs já nasce terminado e não chama os avisos. Se ele estiver no meio de uma cadeia, ela segue em frente.

## Opções e controle

Defina em `Configure`:

| Opção | O que faz |
| --- | --- |
| `Tries` | Número de tentativas. 0 é sem limite |
| `Backoff` | Segundos de espera antes de cada nova tentativa |
| `RetryFor` | Segundos em que o job ainda pode tentar de novo. Vale no lugar de `Tries` |
| `MaxExceptions` | Exceções aceitas antes de desistir |
| `Timeout` | Segundos que o job pode durar |
| `FailOnTimeout` | Falha quando o tempo estoura, em vez de tentar de novo |
| `DeleteWhenMissingModels` | Apaga o job se o model dele não existe mais |

### Jobs únicos e cifrados

Marque a classe com uma interface:

```pascal
TReindex = class(TJob, ShouldBeUnique, ShouldBeEncrypted)
```

`ShouldBeUnique` usa `UniqueId` e `UniqueFor`. Há também `ShouldBeUniqueUntilProcessing`.

- A trava fica no cache, e o worker precisa enxergar esse cache. Com `CACHE_STORE=array`, o despacho gera erro.
- Se a transação do despacho for desfeita, a trava sai junto.
- `DispatchSync` executa sempre, sem olhar a trava.

### Dentro do Handle

Você pode chamar `Release(10)`, `ReleaseUsingBackoff`, `Fail('reason')`, `Delete`, `Attempts` e `Interrupted`. Os quatro primeiros valem quando `Handle` termina, depois de desfeita qualquer transação esquecida aberta.

Jobs longos devem olhar `Interrupted` de vez em quando:

```pascal
if Interrupted then      { SIGTERM, ou o tempo do job acabou }
begin
  Release;
  Exit;
end;
```

### Middleware

Um middleware roda em volta do job. O framework traz `TRateLimited`, `TWithoutOverlapping`, `TThrottlesExceptions`, `TSkip`, `TRelease`, `TFailOnException` e `TSkipIfBatchCancelled`. Devolva os que você quiser na função `Middleware` do job:

```pascal
Result := [TWithoutOverlapping.Create(IntToStr(Order.Id)).ReleaseAfter(60), TRateLimited.Create('tax')];
```

## Rode o worker

O worker pega os jobs da fila e executa:

```bash
./clermont queue:work redis --queue=high,default --workers=8 --tries=3 --timeout=60
```

Um processo roda várias threads, e você pode ter vários processos em várias máquinas. `DB_POOL` precisa ser pelo menos igual a `--workers`.

Outras opções: `--once`, `--stop-when-empty`, `--max-jobs`, `--max-time`, `--memory`, `--sleep`, `--rest`, `--backoff`, `--force` e `--quiet`.

### Reinício e encerramento

- **Supervisor interno**: o comando cria um processo filho e coloca outro no lugar se ele cair ou passar da memória. Para desligar, use `--no-supervisor`.
- **SIGTERM** e `queue:restart`: o worker termina os jobs em andamento e sai com 0. Dê ao systemd ou ao Docker mais tempo do que o seu maior job leva.

### Quando o tempo do job estoura

Uma thread não pode ser morta com segurança. Então acontece o seguinte:

1. O worker toma o job da thread.
2. Um processo novo assume a fila na hora.
3. Os outros jobs do processo antigo terminam.
4. Só então o job preso volta para a fila, ou falha, e o processo antigo se encerra.

Até lá, o que a thread presa fizer ainda acontece. Por isso, ponha limites também nas chamadas externas. `--max-jobs` e `--max-time` recomeçam no processo novo.

`retry_after` (em `config/queue.pas`) tem que ser maior que o seu maior `Timeout`, ou o job roda duas vezes.

### Comandos da fila

| Comando | O que faz |
| --- | --- |
| `queue:restart` | Pede para os workers terminarem os jobs e saírem |
| `queue:pause`, `queue:continue` | Pausam e retomam filas |
| `queue:failed` | Lista os jobs que falharam |
| `queue:retry`, `queue:retry-batch` | Mandam os jobs que falharam de volta para a fila |
| `queue:forget`, `queue:flush` | Apagam um job que falhou, ou todos |
| `queue:prune-failed`, `queue:prune-batches` | Apagam registros antigos |
| `queue:clear` | Apaga os jobs de uma fila |
| `queue:monitor` | Avisa quando uma fila cresce demais |

`queue:restart`, `queue:pause` e `queue:continue` avisam os workers pelo cache, então use `file`, `database` ou `redis`.

## Conexões

- `database`: usa a tabela `jobs` e `SKIP LOCKED`. Um `Dispatch` dentro de uma transação faz parte dela.
- `redis`: usa um servidor Redis.
- `sync`: executa o job na hora.
- `deferred`: executa depois da resposta, no mesmo processo.
- `null`: descarta o job.

O formato do job é próprio do Clermont. Outro sistema não executa esses jobs, e o Clermont não executa jobs de outro sistema.

Com esta fila, `Mail.Queue` e `Mail.Later` viram jobs. Outros módulos podem usar `Queue.Handler('name', Proc)` e `Queue.PushCall('name', Text)`.

## Teste seus jobs

`Queue.Fake` anota os jobs em vez de enviar, e assim você confere o que foi despachado:

```pascal
Queue.Fake;
Queue.AssertPushed(TSendInvoice, 4);
Queue.AssertPushed(TSendInvoice, ['Copies', 2, 'Order', Order]);
Queue.AssertPushedOn('urgent', TSendInvoice);
Bus.AssertChained([TSendInvoice, TImport]);
Bus.AssertBatched('Spreadsheet', 2);
Queue.Restore;
```

Para testar um job sozinho, sem fila:

```pascal
Job.WithFakeQueueInteractions;
Job.Handle;
Job.AssertReleased(30);
```

`Job.WithFakeBatch` dá ao job um lote falso.
