# Helpers

Small tools for text, JSON, numbers and dates: `Str`, `Arr`, `Number` and `Carbon`. They're all in the `Clermont.Support` unit.

## A quick look

```pascal
Str.Slug('Crème Brûlée')                                      { creme-brulee }
Arr.GetInt(Json, 'items.0.total', 0)   Arr.Put(Json, 'a.b', 'x')   Arr.DataGet(Json, 'items.*.name')
Number.Currency(1234.5)                                       { $1,234.50 }
Carbon.Now.SubDays(3).DiffForHumans                           { 3 days ago }
Carbon.Parse('2026-12-31').AddMonthsNoOverflow(2).Format('m/d/Y')   { 02/28/2027 }
```

## Locale and time zone

In a project, `Carbon` follows `app.timezone` and `app.locale`, and `Number` follows `app.locale`. The defaults are `UTC` and `en`, with amounts in US dollars. With `pt_BR`, the currency is the Brazilian real.

To change any of this, call these at boot: `Carbon.SetLocale`, `Number.UseLocale`, `Number.UseCurrency('EUR')` and `Str.UseLanguage('pt')`.

## Text and JSON

- `Str.EscapeHtml` protects text that goes inside HTML.
- `Str` counts UTF-8 characters.
- `Random`, `Password`, `Uuid`, `Uuid7` and `Ulid` use a cryptographic generator.
- With `Clermont.Support` in your `uses`, Pascal's own `Str()` is `System.Str()`.

Some names avoid Pascal's reserved words:

| Method | What it does |
| --- | --- |
| `Str.Matches` | Compares with a pattern |
| `Str.Times` | Repeats the text |
| `Arr.Put` | Writes a value |
| `Arr.Except_` | Returns everything but these keys |

## Numbers

`Number.Currency` rounds halves to the nearest even digit. When the symbol is followed by a space, as in `pt_BR`, it's a non-breaking space (U+00A0).

## Dates

- `Carbon` is a value, so there's nothing to free. It converts to and from `TDateTime` in the default time zone.
- `AddMonths` can go past the end of the month. `AddMonthsNoOverflow` stops on the last day.
- `DiffIn...` returns a whole number.
- Time zones come from `/usr/share/zoneinfo` (the `tzdata` package) or from `TZDIR`.
- When an hour repeats at the end of daylight saving time, the first one counts.

## Freeze time in tests

Use `Carbon.SetTestNow(...)` or `Carbon.Travel(Seconds)`. Both also move the expiry of the cache, except on redis.
