# Localization

Keep the texts of your API in files and answer each client in their language. The unit is `Clermont.Lang`.

The framework texts ship inside the binary in `en` and `pt_BR`. The default and the fallback are both `en`. Change them with `APP_LOCALE` and `APP_FALLBACK_LOCALE`.

## Write the texts

Your project's files take priority over the framework's. They're read once, at boot:

```text
lang/en/messages.json      { "hello": "Hi, :name", "apples": "one apple|:count apples" }
lang/en/validation.json    { "custom": {"items.*.sku": {"required": "The SKU is missing"}}, "attributes": {"zip": "ZIP code"}, "values": {"payment": {"cc": "credit card"}} }
lang/pt_BR.json            { "I love programming.": "Adoro programar." }
```

The last file uses the text itself as the key.

## Use the texts

```pascal
Lang.Load('lang');                                   { at boot }
Lang.SetDefault('pt_BR', 'en');                      { at boot, optional }
S := Trans('messages.hello', ['name', 'Anna']);      { Hi, Anna }
S := TransChoice('messages.apples', 3);              { 3 apples }
Lang.SetLocale(Lang.Preferred(AcceptLanguage));      { in a middleware, until the request ends }
```

| To | Use |
| --- | --- |
| Get a text | `__('x.y', ['a', 1])`, `Trans` |
| Choose singular or plural | `TransChoice('x', 3)`, with `{0} ...\|[1,19] ...\|[20,*] ...` |
| Work with the current locale | `Lang.SetLocale`, `Lang.Locale`, `Lang.IsLocale` |
| Check whether a text exists | `Lang.Has` |
| Copy the framework texts to your project | `Lang.Publish('lang')`, which never replaces existing files |

`:name`, `:Name` and `:NAME` adjust the case of the value.

## Set the locale per request

The locale belongs to the thread and goes back to the default when the scope closes. `SetLocale` accepts `pt-BR`, `pt` and `en_US`. It returns False if there are no texts for that locale.
