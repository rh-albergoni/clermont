# Validation

Rules are text separated by `|`, or built with `Rule`. The unit is `Clermont.Validation`, and it does not depend on HTTP, so you can use it
in a command or a job too.

## Writing rules

Most of the time the rules live in a form request, as pairs of field and rules:

```pascal
uses Clermont.Json, Clermont.Contracts, Clermont.Validation, Clermont.Validation.BR, Clermont.Validation.Db;

function TStoreCustomerRequest.Rules: TStringArray;   { field, rules pairs }
begin
  Result := [
    'name', 'required|string|max:100',
    { on update, ignores the record itself: RouteInt('customer') is the id from the URL }
    'email', 'required|email|' + Rule.Unique('customers', 'email').Ignore(RouteInt('customer')).WhereNull('deleted_at'),
    'cpf', 'required|cpf',
    'type', 'required|' + Rule.InList(['person', 'company']),
    'status', Rule.Enum(TypeInfo(TStatus)),
    'password', 'required|confirmed|' + Password.Min(8).MixedCase.Numbers,
    'birth_date', Rule.Date('Y-m-d').BeforeToday,
    'photo', 'nullable|' + Rule.Image.Max('5mb').Dimensions(Rule.Dimensions.MaxWidth(2000)),
    'items', 'required|array|max:100',
    'items.*.product_id', 'required|integer|' + Rule.Exists('products', 'id'),
    'items.*.qty', 'required|integer|min:1'];
end;
```

The builders are records that become rule text, with the arguments in quotes. There is nothing to free, and values with `,` `|` or
`"` are safe. Never concatenate user text into a rule. Use the builder.

| To | Write |
|---|---|
| Use a ready-made rule | `Rule.InList`, `NotInList`, `Str`, `Int`, `Numeric`, `List`, `Date`, `Email` |
| Accept an enumeration | `Rule.Enum(TypeInfo(TX)).Only([Ord(a)]).AllExcept([Ord(b)])`, where the value is the item name |
| Check a file | `Rule.FileTypes([...])`, `Rule.Image`, `Rule.AnyFile` (`File` is a reserved word) |
| Accept one rule or another | `Rule.AnyOf(['string\|email', 'string\|min:6'])` |
| Require a field under a condition | `Rule.RequiredIf(Cond)`, `Rule.When(Cond, 'rules', 'otherwise')` |
| Use a rule class | `Rule.Use(TMyRule.Create(5))` |
| Register a rule by name | `Validator.Extend('cpf', TCpfRule)` or a function, at boot |

## Using the validator directly

Outside a form request, create the validator and ask it what you need:

| To | Write |
|---|---|
| Create the validator | `Validator.Make(Data, Rules, Messages, Attributes)` |
| Validate and get the data | `Validation.Fails`, `Validation.Passes`, `Validation.Validate`, `Validation.Validated` |
| Read the errors | `Validation.Errors.First('email')`, `Get`, `Has`, `All`, `Count`, `ToJson` (lookups accept `items.*`) |
| Filter the validated data | `Validation.Safe.Only([...])`, `Validation.Safe.AllExcept([...])`, `Validation.Safe.Merge(['owner_id', 7])` |
| Add an extra check | `Validation.After(Method)`, and inside the method `Validation.Errors.Add('field', 'text')` |
| Make a rule conditional | `Validation.Sometimes('x', 'required', Method)` or a `Boolean` |
| Stop at the first error | `Validation.StopOnFirstFailure` |
| Reject unknown fields | `Validation.FailOnUnknownFields` |
| Raise your own error | `raise EValidation.WithMessages(['email', 'Already registered'])` |

## Custom rules

When no rule fits, write a class with a `Validate` method and call `Fail` if the value is wrong:

```pascal
type
  TUppercase = class(TRule)
  public
    procedure Validate(const Attribute: string; Value: TJson; Fail: TRuleFail); override;
  end;

procedure TUppercase.Validate(const Attribute: string; Value: TJson; Fail: TRuleFail);
begin
  if UpperCase(Value.AsString) <> Value.AsString then Fail(':attribute has to be uppercase.');
end;
```

- `Fail` accepts text or a translation key (`Fail('validation.uppercase')`).
- `Validator.Data` gives you the other fields, and `Params` gives you the arguments.
- To run even when the field is missing, override `class function Implicit: Boolean`. In that case `Value` can be nil.

## Messages

The validator looks for a message in this order:

1. `'field.rule'`, `'rule'` or `'field'` in the messages you passed. They accept `items.*.qty`.
2. `custom` in the language file.
3. The default message.

You can use these placeholders: `:attribute :min :max :size :value :values :other :date :format :input :index :position :ordinal-position`.
`:Attribute` and `:ATTRIBUTE` change the case.

`Validation.MessagesFrom` and `Validation.AttributesFrom` take functions that are called only when there is an error.

## Regular expressions

Write the pattern with its delimiters, as in `regex:/^[a-z|]+$/i`. A `|` inside the pattern does not split the rules.

The framework has its own linear-time engine, so neither a bad pattern nor hostile input can hang it. In exchange, there are no
backreferences (`\1`), lookbehind or possessive quantifiers. `$` is the real end of the text, so a trailing `\n` does not pass.

## Hooks

Some rules need help from another module. These variables make the connection:

| Variable | Who sets it |
|---|---|
| `PresenceVerifier` | `Clermont.Validation.Db` (just list the unit) |
| `CurrentPasswordVerifier(Password, Guard): Boolean` | the authentication module |
| `DnsLookup(Host, dnsMail or dnsAddress): Boolean` | your app, if you use `email:dns` or `active_url` |
| `UncompromisedVerifier(Password, Threshold): Boolean` | your app, if you use `Password.Uncompromised` |
| `ValidationNow: TDateTime` | tests |

## Behavior worth knowing

Numbers and dates:

- `integer` rejects `true`, `" 5"`, `"+5"` and `5.0`. `numeric` rejects spaces and numbers that don't fit in a Double. So
  whatever passes can always be read by `TryInt` or `TryFloat`.
- `decimal:2` counts the decimal places as they came in the JSON (`9.90` has 2).
- A date that can't be read fails `before` and all the other date rules.

Lists and objects:

- `gt:3` together with the `array` rule compares the number of items. `contains` does not accept `[true]` in place of the value.
- `in_array:items.*.name` looks only at that level, not deeper ones.
- If both `items.*.q` and `items.0.q` have rules, both apply, in any order.
- An object or list of the wrong size uses the "items" message, even without the `array` rule.
- If a key is repeated in the JSON, the last one wins.
- A list item with no validated field is left out of the result. `Key` keeps the original position.

Limits:

- In lists (`items.*.id` with `exists`), one query checks up to 500 values.
- One validation stops at 1000 messages (`MaxValidationErrors`) and 2000 queries (`MaxPresenceQueries`).

## Brazilian rules

List the unit `Clermont.Validation.BR` to validate Brazilian documents, phones and addresses:

| Rule | Checks |
|---|---|
| `cpf` | CPF, the personal tax ID |
| `cnpj` | CNPJ, the company tax ID, numeric or alphanumeric |
| `cpf_or_cnpj` | either of them |
| `cep` | CEP, the postal code |
| `phone_br`, `mobile_br` | phone and mobile numbers |
| `uf` | UF, the state code |
| `plate_br` | license plate |
| `pix_key` | Pix key |

They only accept text, either without a mask or in the official one. The functions (`IsCpf`, `IsCnpj` and so on) are public too.
