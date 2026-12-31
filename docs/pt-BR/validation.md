# Validação

As regras são textos separados por `|`, ou montadas com `Rule`. A unit é `Clermont.Validation` e não depende de HTTP, então também serve
em um comando ou em um job.

## Escrevendo regras

Na maioria das vezes as regras ficam num form request, em pares de campo e regras:

```pascal
uses Clermont.Json, Clermont.Contracts, Clermont.Validation, Clermont.Validation.BR, Clermont.Validation.Db;

function TStoreCustomerRequest.Rules: TStringArray;   { pares campo, regras }
begin
  Result := [
    'name', 'required|string|max:100',
    { na alteração, ignora o próprio registro: RouteInt('customer') é o id que veio na URL }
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

Os construtores são records que viram texto de regra, com os argumentos entre aspas. Não há nada para liberar, e valores com `,` `|` ou
`"` são seguros. Nunca concatene texto do usuário numa regra. Use o construtor.

| Para | Escreva |
|---|---|
| Usar uma regra pronta | `Rule.InList`, `NotInList`, `Str`, `Int`, `Numeric`, `List`, `Date`, `Email` |
| Aceitar um enumerado | `Rule.Enum(TypeInfo(TX)).Only([Ord(a)]).AllExcept([Ord(b)])`, em que o valor é o nome do item |
| Conferir um arquivo | `Rule.FileTypes([...])`, `Rule.Image`, `Rule.AnyFile` (`File` é palavra reservada) |
| Aceitar uma regra ou outra | `Rule.AnyOf(['string\|email', 'string\|min:6'])` |
| Exigir um campo conforme a condição | `Rule.RequiredIf(Cond)`, `Rule.When(Cond, 'rules', 'otherwise')` |
| Usar uma regra em classe | `Rule.Use(TMyRule.Create(5))` |
| Registrar uma regra com nome | `Validator.Extend('cpf', TCpfRule)` ou uma função, no boot |

## Usando o validador direto

Fora de um form request, crie o validador e peça o que precisar:

| Para | Escreva |
|---|---|
| Criar o validador | `Validator.Make(Data, Rules, Messages, Attributes)` |
| Validar e obter os dados | `Validation.Fails`, `Validation.Passes`, `Validation.Validate`, `Validation.Validated` |
| Ler os erros | `Validation.Errors.First('email')`, `Get`, `Has`, `All`, `Count`, `ToJson` (as buscas aceitam `items.*`) |
| Filtrar os dados validados | `Validation.Safe.Only([...])`, `Validation.Safe.AllExcept([...])`, `Validation.Safe.Merge(['owner_id', 7])` |
| Fazer uma conferência extra | `Validation.After(Method)`, e dentro do método `Validation.Errors.Add('field', 'text')` |
| Tornar uma regra condicional | `Validation.Sometimes('x', 'required', Method)` ou um `Boolean` |
| Parar no primeiro erro | `Validation.StopOnFirstFailure` |
| Recusar campos desconhecidos | `Validation.FailOnUnknownFields` |
| Lançar um erro seu | `raise EValidation.WithMessages(['email', 'Already registered'])` |

## Regras próprias

Quando nenhuma regra serve, escreva uma classe com o método `Validate` e chame `Fail` se o valor estiver errado:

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

- `Fail` aceita um texto ou uma chave de tradução (`Fail('validation.uppercase')`).
- `Validator.Data` dá os outros campos, e `Params` dá os argumentos.
- Para rodar mesmo com o campo ausente, sobrescreva `class function Implicit: Boolean`. Nesse caso `Value` pode ser nil.

## Mensagens

O validador procura a mensagem nesta ordem:

1. `'field.rule'`, `'rule'` ou `'field'` nas mensagens que você passou. Elas aceitam `items.*.qty`.
2. `custom` no arquivo de idioma.
3. A mensagem padrão.

Você pode usar estes marcadores: `:attribute :min :max :size :value :values :other :date :format :input :index :position :ordinal-position`.
`:Attribute` e `:ATTRIBUTE` mudam as maiúsculas.

`Validation.MessagesFrom` e `Validation.AttributesFrom` recebem funções que só são chamadas quando há erro.

## Expressões regulares

Escreva o padrão com os delimitadores, como em `regex:/^[a-z|]+$/i`. Um `|` dentro do padrão não separa as regras.

O framework tem motor próprio, de tempo linear, então nem um padrão ruim nem uma entrada hostil conseguem travá-lo. Em troca, não há
referências (`\1`), lookbehind nem quantificadores possessivos. `$` é o fim do texto mesmo, então um `\n` sobrando não passa.

## Ganchos

Algumas regras precisam da ajuda de outro módulo. Estas variáveis fazem a ligação:

| Variável | Quem preenche |
|---|---|
| `PresenceVerifier` | `Clermont.Validation.Db` (basta citar a unit) |
| `CurrentPasswordVerifier(Password, Guard): Boolean` | o módulo de autenticação |
| `DnsLookup(Host, dnsMail or dnsAddress): Boolean` | o seu app, se usar `email:dns` ou `active_url` |
| `UncompromisedVerifier(Password, Threshold): Boolean` | o seu app, se usar `Password.Uncompromised` |
| `ValidationNow: TDateTime` | os testes |

## Comportamentos que vale saber

Números e datas:

- `integer` recusa `true`, `" 5"`, `"+5"` e `5.0`. `numeric` recusa espaços e números que não cabem em um Double. Assim, o que
  passa sempre pode ser lido por `TryInt` ou `TryFloat`.
- `decimal:2` conta as casas como vieram no JSON (`9.90` tem 2).
- Uma data ilegível reprova em `before` e em todas as outras regras de data.

Listas e objetos:

- `gt:3` junto com a regra `array` compara a quantidade de itens. `contains` não aceita `[true]` no lugar do valor.
- `in_array:items.*.name` olha só esse nível, não os mais fundos.
- Se `items.*.q` e `items.0.q` têm regras, as duas valem, em qualquer ordem.
- Um objeto ou lista com tamanho errado usa a mensagem de "itens", mesmo sem a regra `array`.
- Se uma chave se repete no JSON, vale a última.
- Um item de lista sem nenhum campo validado sai do resultado. `Key` guarda a posição original.

Limites:

- Em listas (`items.*.id` com `exists`), uma consulta confere até 500 valores.
- Uma validação para em 1000 mensagens (`MaxValidationErrors`) e em 2000 consultas (`MaxPresenceQueries`).

## Regras brasileiras

Cite a unit `Clermont.Validation.BR` para validar documentos, telefones e endereços do Brasil:

| Regra | Confere |
|---|---|
| `cpf` | CPF |
| `cnpj` | CNPJ, numérico ou alfanumérico |
| `cpf_or_cnpj` | qualquer um dos dois |
| `cep` | CEP |
| `phone_br`, `mobile_br` | telefone e celular |
| `uf` | UF, a sigla do estado |
| `plate_br` | placa de veículo |
| `pix_key` | chave Pix |

Elas só aceitam texto, sem máscara ou na máscara oficial. As funções (`IsCpf`, `IsCnpj` e as demais) também são públicas.
