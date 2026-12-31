# Relações

Muitas vezes basta uma propriedade para declarar a relação. O resto vai em `Configure`.

- Uma propriedade `TCollection<TOrder>` é "tem muitos".
- Uma propriedade `TCustomer` é "pertence a" se houver `customer_id`, ou "tem um" se não houver.

Os models usados aqui estão no capítulo [ORM](orm.md), e os exemplos são compilados em `framework/tests/examples_database.pas`.

## Como usar as relações

Carregue as relações junto com a consulta, filtre por elas ou grave através delas:

```pascal
Customers := TCustomer.Include('orders').Include('roles').WithCount('orders').WithSum('orders', 'total').Get; { 3 consultas ao todo }
Customers := TCustomer.WhereHas('orders', TOrder.Where('total', '>', 50)).Get;
Customers := TCustomer.WhereRelation('orders', 'paid', True).WhereDoesntHave('roles').Get;

Customer := TCustomer.First;
Customer.OrdersQuery.New(['total', 30]);      { grava com customer_id preenchido }
Customer.RolesQuery.Attach(1, ['level', 3]);
Customer.RolesQuery.Sync([1, PivotRow(2, ['level', 9])]);
Customer.Load('roles');
for Role in Customer.Roles do WriteLn('      ', Role.Name, ' ', Role.Pivot['level'].AsInt);
```

## Como declarar as relações

Quando a convenção não basta, declare a relação em `Configure`:

| Para | Use, em `Configure` |
| --- | --- |
| Um para um, um para muitos e o inverso | `Model.HasOne('Profile', TProfile)`, `Model.HasMany(...)`, `Model.BelongsTo(...)`, com `.ForeignKey` e `.LocalKey` |
| Muitos para muitos | `Model.BelongsToMany('Roles', TRole).WithPivot(['active']).WithTimestamps.PivotAs('membership')` |
| Passar por outro model | `Model.HasManyThrough('Items', TItem, TOrder)` |
| Polimórfica | `Model.MorphMany('Images', TImage, 'imageable')`, `Model.MorphTo('Imageable')` (propriedade `TModelBase`) |
| Polimórfica, muitos para muitos | `Model.MorphToMany('Tags', TTag, 'taggable')`, `Model.MorphedByMany(...)` |
| Fazer ajustes | `LatestOfMany`, `OfMany`, `WithDefault`, `Chaperone`, encadeados |
| Dar apelido a um tipo polimórfico | `MorphMap('order', TOrder)` no boot |
| Trazer o dono apagado | `Model.BelongsTo('Customer', TCustomer).WithTrashed` |

- Chame `MorphMap` para todo model que é dono polimórfico. Sem isso, o tipo só é conhecido depois do primeiro uso da classe. `EnforceMorphMap` torna o apelido obrigatório.
- `WithTrashed` na relação vale em `Include`, `Load`, `WhereHas` e afins, menos em `MorphTo`.

## Como ler e alterar as relações

| Para | Use |
| --- | --- |
| Consultar a relação | `Customer.Related<TOrder>('orders')`. Coloque num método, como `OrdersQuery` |
| Ler a relação | a propriedade, que só tem o que foi carregado (`Include`, `Load`) |
| Carregar na primeira leitura | um getter com `GetRelation('orders')` |
| Carregar com filtro | `.Include('orders', TOrder.Where('paid', True))` |
| Carregar em níveis, escolhendo colunas | `.Include('orders.items:id,name')` |
| Contar e somar | `WithCount`, `WithSum`, `LoadCount` e similares |
| Ler a contagem | `Customer.GetAttribute('orders_count')`, ou declare a propriedade e `Model.Aggregate('OrdersCount')` |
| Filtrar pela relação | `.WhereHas('orders', TOrder.Where(...), '>=', 3)` |
| Ligar e desligar | `Attach`, `Detach`, `Sync`, `Toggle`, `UpdateExistingPivot` na consulta da relação |
| Informar valores da tabela de ligação por linha | `PivotRow(2, ['level', 9])` |
| Ler uma coluna da tabela de ligação | `Role.Pivot['level'].AsInt` |

## Bom saber

- Um dono com soft delete some da relação, e a propriedade fica `nil`. Se o filho precisa dele mesmo assim, como o cliente de um pedido antigo, use `WithTrashed`.
- `Include` faz uma consulta por relação, qualquer que seja o número de models.
- `TModelBase.PreventLazyLoading` transforma em erro a carga feita na hora da leitura.

## Models que se citam em units separadas

O Pascal não deixa duas units se usarem uma à outra na `interface`. Declare um dos lados como `TModelCollection` ou `TModelBase` e informe a classe em `Configure`. A outra unit entra no `uses` da `implementation`:

```pascal
property Products: TModelCollection read FProducts;      { unit Category. A unit Product já usa Category }

Model.BelongsToMany('Products', TProduct);               { em Configure }
```
