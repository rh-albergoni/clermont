# Idiomas

Deixe os textos da sua API em arquivos e responda a cada cliente no idioma dele. A unit é `Clermont.Lang`.

Os textos do framework já vêm no binário em `en` e `pt_BR`. O idioma padrão e o reserva são `en`. Mude com `APP_LOCALE` e `APP_FALLBACK_LOCALE`.

## Escreva os textos

Os arquivos do seu projeto têm prioridade sobre os do framework. Eles são lidos uma vez, no boot:

```text
lang/en/messages.json      { "hello": "Hi, :name", "apples": "one apple|:count apples" }
lang/en/validation.json    { "custom": {"items.*.sku": {"required": "The SKU is missing"}}, "attributes": {"zip": "ZIP code"}, "values": {"payment": {"cc": "credit card"}} }
lang/pt_BR.json            { "I love programming.": "Adoro programar." }
```

O último arquivo usa o próprio texto como chave.

## Use os textos

```pascal
Lang.Load('lang');                                   { no boot }
Lang.SetDefault('pt_BR', 'en');                      { no boot, opcional }
Text := Trans('messages.hello', ['name', 'Anna']);   { Hi, Anna }
Text := TransChoice('messages.apples', 3);           { 3 apples }
Lang.SetLocale(Lang.Preferred(AcceptLanguage));      { em um middleware, até o fim da requisição }
```

| Para | Use |
| --- | --- |
| Buscar um texto | `__('x.y', ['a', 1])`, `Trans` |
| Escolher singular ou plural | `TransChoice('x', 3)`, com `{0} ...\|[1,19] ...\|[20,*] ...` |
| Trabalhar com o idioma atual | `Lang.SetLocale`, `Lang.Locale`, `Lang.IsLocale` |
| Saber se um texto existe | `Lang.Has` |
| Copiar os textos do framework para o projeto | `Lang.Publish('lang')`, que nunca troca arquivos existentes |

`:name`, `:Name` e `:NAME` ajustam as maiúsculas e minúsculas do valor.

## Escolha o idioma por requisição

O idioma é da thread e volta ao padrão quando o escopo fecha. `SetLocale` aceita `pt-BR`, `pt` e `en_US`. Ele devolve False se não houver textos para aquele idioma.
