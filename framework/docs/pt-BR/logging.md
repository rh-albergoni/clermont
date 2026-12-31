# Log

Registre o que acontece no app para descobrir depois o que deu errado. A unit é `Clermont.Log`.

Uma linha fica assim:

```text
[2026-12-31 03:00:00] production.ERROR: message {"id":5}
```

## Escreva no log

```pascal
Log.Info('Order {id} paid', ['id', Order.Id]);
Log.Error('Order failed', ['exception', E]);
Log.WithContext(['request-id', Str.Uuid]);           { até o fim da requisição, neste canal }
Log.ShareContext(['user', 7]);                       { igual, em todos os canais }
Log.Channel('journal').Error('Order failed', ['id', 5]);
Log.Stack(['journal', 'slack']).Warning('Stock low');
Context.Add('trace_id', T);                          { entra depois do contexto }
```

Para levar o `Context` a um job, use `Context.Dehydrate` e `Context.Hydrate`.

## Canais

Um canal é um destino das mensagens. Crie os seus no boot com `Log.AddChannel`, antes ou depois do `SetDefault`. Todo `stack` que cita o canal é refeito.

Os drivers são `single`, `daily`, `stderr`, `stdout` (um objeto JSON por linha), `stack`, `null`, `array` (para testes), `slack` e `webhook`.

## O que acontece sob carga

A requisição só monta a linha em memória. Uma thread por canal grava em lotes, até 200 ms depois. Mensagens de nível `error` ou pior são gravadas na hora.

- No encerramento normal, `Halt` incluído, nada se perde. Com `kill -9` ou queda de energia, você perde o que ainda não foi gravado.
- Se a gravação não acompanhar (`MaxPending`, 32 MB), as mensagens abaixo de `error` são descartadas e o log diz quantas. A requisição nunca espera.

## Dados sensíveis

- Quebras de linha e caracteres de controle na mensagem viram `\n` e `\x1b`, então ninguém consegue forjar uma linha de log.
- Chaves como `password`, `secret`, `token` e `authorization` saem como `[hidden]`, em qualquer nível do `TJson`. Inclua outras com `Log.Hide(['cpf'])`.
- Isso não vale para segredos escritos no meio da mensagem.

## Configuração

Defina no `.env`:

| Variável | Padrão |
| --- | --- |
| `LOG_CHANNEL` | `stack` |
| `LOG_STACK` | `single` |
| `LOG_LEVEL` | `debug` |
| `LOG_DAILY_DAYS` | `14` |
| `LOG_PATH` | `storage/logs/clermont.log` |
| `LOG_SLACK_WEBHOOK_URL` | vazio |
| `LOG_SLACK_USERNAME` | `Clermont Log` |
| `APP_ENV` | `production` |

`APP_ENV` é o nome que aparece em cada linha. O `.env` de um projeto novo já vem com `LOG_STACK` em `single,stderr`.
