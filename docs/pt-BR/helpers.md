# Ajudantes

Pequenas ferramentas para texto, JSON, números e datas: `Str`, `Arr`, `Number` e `Carbon`. Todas ficam na unit `Clermont.Support`.

## Uma olhada rápida

```pascal
Str.Slug('Crème Brûlée')                                      { creme-brulee }
Arr.GetInt(Json, 'items.0.total', 0)   Arr.Put(Json, 'a.b', 'x')   Arr.DataGet(Json, 'items.*.name')
Number.Currency(1234.5)                                       { $1,234.50 }
Carbon.Now.SubDays(3).DiffForHumans                           { 3 days ago }
Carbon.Parse('2026-12-31').AddMonthsNoOverflow(2).Format('m/d/Y')   { 02/28/2027 }
```

## Idioma e fuso horário

Em um projeto, `Carbon` segue `app.timezone` e `app.locale`, e `Number` segue `app.locale`. O padrão é `UTC` e `en`, com valores em dólar. Com `pt_BR`, a moeda é o real.

Para mudar, chame no boot: `Carbon.SetLocale`, `Number.UseLocale`, `Number.UseCurrency('EUR')` e `Str.UseLanguage('pt')`.

## Texto e JSON

- `Str.EscapeHtml` protege o texto que vai para dentro de um HTML.
- `Str` conta caracteres UTF-8.
- `Random`, `Password`, `Uuid`, `Uuid7` e `Ulid` usam um gerador criptográfico.
- Com `Clermont.Support` no `uses`, o `Str()` do próprio Pascal passa a ser `System.Str()`.

Alguns nomes evitam as palavras reservadas do Pascal:

| Método | O que faz |
| --- | --- |
| `Str.Matches` | Compara com um padrão |
| `Str.Times` | Repete o texto |
| `Arr.Put` | Grava um valor |
| `Arr.Except_` | Devolve tudo, menos estas chaves |

## Números

`Number.Currency` arredonda a metade para o algarismo par mais próximo. Quando há um espaço depois do símbolo, como em `pt_BR`, é um espaço que não quebra a linha (U+00A0).

## Datas

- `Carbon` é um valor, então não há nada a liberar. Ele converte de e para `TDateTime` no fuso padrão.
- `AddMonths` pode passar do fim do mês. `AddMonthsNoOverflow` para no último dia.
- `DiffIn...` devolve um número inteiro.
- Os fusos vêm de `/usr/share/zoneinfo` (pacote `tzdata`) ou de `TZDIR`.
- Quando uma hora se repete no fim do horário de verão, vale a primeira.

## Congele o tempo nos testes

Use `Carbon.SetTestNow(...)` ou `Carbon.Travel(Seconds)`. Os dois também movem a validade do cache, menos no redis.
