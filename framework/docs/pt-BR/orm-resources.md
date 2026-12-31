# API resources

Um resource decide como o model aparece na sua API. Você escolhe os campos, e as colunas do banco não ficam expostas.

Os resources ficam na unit `Clermont.Resources`. Os exemplos são compilados em `framework/tests/examples_database.pas` e, com rotas, em `framework/tests/test_app_orm.pas`.

## Como escrever um resource

Herde de `TResource<T>` e sobrescreva `ToArray`:

```pascal
type
  TOrderResource = class(TResource<TOrder>)
    function ToArray: TJson; override;
  end;

  TCustomerResource = class(TResource<TCustomer>)
    function HowManyPaid: TJsonValue;
    function ToArray: TJson; override;
  end;

function TOrderResource.ToArray: TJson;
begin
  Result := Obj(['id', Model.Id, 'total', Model.Total, 'customer', TCustomerResource.Make(WhenLoaded('customer'))]);
end;

function TCustomerResource.HowManyPaid: TJsonValue;
begin
  Result := Model.Orders.Where('paid', True).Count;
end;

function TCustomerResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'name', Model.Name,
    'credit_limit', When(Model.CreditLimit > 0, Model.CreditLimit),
    'visit_at', WhenNotNull(Model.VisitAt),
    'orders', TOrderResource.Collection(WhenLoaded('orders')),
    'paid', WhenLoadedDo('orders', HowManyPaid),           { ...Do: só chama se a relação foi carregada }
    'orders_count', WhenCounted('orders'),
    'level', WhenPivotLoaded('x_customer_role', 'level'),
    MergeWhen(Model.Active, ['state', 'active'])]);
end;
```

## Como devolver um resource

No controller, devolva um model, uma lista ou uma página:

```pascal
Result := TCustomerResource.Make(Customer);                                    { dentro de "data", e 201 se acabou de ser criado }
Result := TCustomerResource.Collection(TCustomer.Include('orders').Paginate);  { data, links, meta }
Result := TCustomerResource.Make(Customer).Additional(['version', 2]).Header('X-New', '1').Status(202);
```

## Referência rápida

| Para | Use |
| --- | --- |
| Ler uma coluna | `Model.Name` |
| Ler uma coluna que pode ser NULL | `Attr('name')`, que sai como `null` (`Model.Name` daria `""`) |
| Incluir um campo só em alguns casos | `When`, `Unless`, `MergeWhen`, `WhenLoaded`, `WhenCounted`, `WhenAggregated`, `WhenPivotLoaded`, `WhenHas`, `WhenNotNull` |
| Calcular um valor só quando a condição vale | `WhenDo(Condition, Method)`, `WhenLoadedDo('p', Method)` |
| Pôr dados extras no topo | `function WithData: TJson; override` |
| Mudar links e meta da página | sobrescreva `PaginationInformation` |
| Escrever sua própria coleção | herde de `TResourceCollection` e informe `Collects` |
| Tirar ou renomear o envelope `data` | `TResourceBase.WithoutWrapping` / `TResourceBase.Wrap('x')`, no boot |

## Valores que dependem da condição

`When(Condition, Value)` calcula o valor sempre, mesmo quando o campo fica de fora. Se o valor só faz sentido quando a condição vale, como `Model.Orders.Count`, use a versão `...Do`. Ela recebe um método e só o chama quando precisa.
