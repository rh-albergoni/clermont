# Agendador de tarefas

Deixe as tarefas recorrentes no código, junto com o resto do app. O servidor só precisa de uma linha no cron.

## Defina as tarefas

A unit é `Clermont.Schedule`, e as tarefas ficam em `routes/console.pas`:

```pascal
Schedule.Command('report:generate --month').MonthlyOn(1, '6:00').When(MonthClosed);
Schedule.Command('emails:send').Weekdays.Hourly.Between('8:00', '18:00').Timezone('America/Sao_Paulo');
Schedule.Job(TImport).EveryFiveMinutes.WithoutOverlapping;
Schedule.Call(CleanTemporaryFiles).Name('clear temporary').Daily.OnOneServer;
Schedule.Exec('pg_dump store > /backup/store.sql').DailyAt('3:00').RunInBackground.PingOnFailure('https://hc.example.com/x');
Schedule.Command('queue:watcher').EveryTenSeconds.RunInBackground;
Schedule.Shared.Daily.OnOneServer.Group(Daily);
```

### Quando a tarefa roda

- Além das frequências prontas, `Cron('...')` aceita também `L`, `LW`, `15W`, `5L`, `1#2` e `@daily`.
- `When` e `Skip` recebem uma função, chamada a cada vez.
- `Between` inclui os dois extremos.
- Em fuso com horário de verão, uma hora que não existe é pulada. Uma hora que se repete roda duas vezes.

### Como a tarefa roda

- `Command` roda dentro do `schedule:run`. Com `RunInBackground`, roda em outro processo.
- `SendOutputTo` e `AppendOutputTo` guardam a saída em um arquivo.
- `Before` recebe uma `procedure`. `After`, `OnSuccess` e `OnFailure` recebem uma `procedure` ou uma `procedure(const Output: string)`.

### Travas

`WithoutOverlapping` e `OnOneServer` usam o cache, que precisa ser visto pelos outros processos. Use `file` em uma máquina só, e `database` ou `redis` em várias. Com `array`, o comando avisa que a trava não vale.

## Rode o agendador

No servidor, coloque uma linha no cron ou deixe um processo `schedule:work` rodando:

```text
* * * * * /path/to/app schedule:run >> /dev/null 2>&1
```

Se você tem tarefas que rodam a cada poucos segundos, o `schedule:run` fica no ar até o minuto acabar. No deploy, chame `schedule:interrupt`.

Estes comandos ajudam no dia a dia:

| Comando | O que faz |
| --- | --- |
| `schedule:list` | Lista as tarefas |
| `schedule:test --name=x` | Roda uma tarefa agora. Basta um pedaço do nome que só uma tarefa tenha |
| `schedule:pause`, `schedule:continue` | Pausam e retomam o agendador |
| `schedule:clear-cache` | Solta as travas |

## Teste sua agenda

Congele o relógio com `Carbon.SetTestNow` e chame `Schedule.Run`.
