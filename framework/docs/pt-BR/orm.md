# ORM

Um model é uma classe que representa uma tabela. Você declara as colunas como propriedades com tipo, e o ORM lê, grava e gera o JSON.

Ele fica na unit `Clermont.Orm`. Use também `Clermont.Nullable` nas colunas que precisam distinguir NULL de vazio. Os exemplos daqui são compilados em `framework/tests/examples_database.pas`.

## Como definir os models

Declare antes os models relacionados (`TOrder = class;`), inclusive o próprio. `TModel<TCustomer>` precisa do nome já conhecido.

```pascal
type
  TOrder = class;
  TRole = class;
  TCustomer = class;

  TCustomer = class(TModel<TCustomer>)
  private
    FId: Int64;
    FName, FEmail, FPassword: string;
    FCreditLimit: Currency;
    FActive: Boolean;
    FVisitAt: TNullable<TDateTime>;
    FCreatedAt, FUpdatedAt, FDeletedAt: TDateTime;
    FOrders: TCollection<TOrder>;
    FRoles: TCollection<TRole>;
    function GetInitial: string;
  protected
    class procedure Configure(Model: TModelInfo); override;
    procedure Creating; override;
    class procedure OnlyActive(Query: TQuery<TCustomer>); static;
  public
    { TNullable distingue NULL de vazio. Sem ele, NULL é lido como '' ou 0 }
    property VisitAt: TNullable<TDateTime> read FVisitAt write FVisitAt;
    function OrdersQuery: TQuery<TOrder>;
    function RolesQuery: TQuery<TRole>;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Password: string read FPassword write FPassword;
    property CreditLimit: Currency read FCreditLimit write FCreditLimit;
    property Active: Boolean read FActive write FActive;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
    property Initial: string read GetInitial;              { campo calculado }
    property Orders: TCollection<TOrder> read FOrders;     { tem muitos: x_orders.customer_id }
    property Roles: TCollection<TRole> read FRoles;
  end;

  TOrder = class(TModel<TOrder>)
  private
    FId, FCustomerId: Int64;
    FTotal: Currency;
    FPaid: Boolean;
    FCustomer: TCustomer;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property Total: Currency read FTotal write FTotal;
    property Paid: Boolean read FPaid write FPaid;
    property Customer: TCustomer read FCustomer;           { pertence a: customer_id }
  end;

  TRole = class(TModel<TRole>)
  private
    FId: Int64;
    FName: string;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

class procedure TCustomer.Configure(Model: TModelInfo);
begin
  Model.Table('x_customers');              { sem isto: plural do nome da classe }
  Model.Fillable(['name', 'email', 'password', 'credit_limit', 'active', 'visit_at']);
  Model.Hidden(['password', 'deleted_at']);
  Model.Appends(['initial']);
  Model.Casts(['password', 'hashed']);
  Model.Default('active', True);
  Model.Nullable<TDateTime>('VisitAt', TCustomer(nil).FVisitAt);
  Model.SoftDeletes;
  Model.BelongsToMany('Roles', TRole).Table('x_customer_role').WithPivot(['level']);
end;

procedure TCustomer.Creating;
begin
  if Name = '' then CancelEvent;
  Email := LowerCase(Email);
end;

class procedure TCustomer.OnlyActive(Query: TQuery<TCustomer>);
begin
  Query.Where('active', True);
end;

function TCustomer.GetInitial: string;
begin
  Result := Copy(Name, 1, 1);
end;

function TCustomer.OrdersQuery: TQuery<TOrder>;
begin
  Result := Related<TOrder>('orders');
end;

function TCustomer.RolesQuery: TQuery<TRole>;
begin
  Result := Related<TRole>('roles');
end;

class procedure TOrder.Configure(Model: TModelInfo);
begin
  Model.Table('x_orders');
  Model.Unguarded;
end;

class procedure TRole.Configure(Model: TModelInfo);
begin
  Model.Table('x_roles');
  Model.Unguarded;
end;
```

## Como usar os models

Criar, buscar, alterar, filtrar e apagar:

```pascal
Customer := TCustomer.New(['name', 'Beth', 'email', 'BETH@x.com', 'password', 'secret']); { cria: só entram os campos de Fillable }
Customer.CreditLimit := 200;
Customer.Save;                                 { UPDATE só do que mudou }
Customer := TCustomer.FindOrFail(Customer.Id); { 404 se não houver }
Customer.VisitAt := Now;
if Customer.IsDirty('visit_at') then Customer.Save;
Customer.Update(['name', 'Bethany']);
TCustomer.UpdateOrCreate(['email', 'carl@x.com'], ['name', 'Carl']);

Customers := TCustomer.Scope(TCustomer.OnlyActive).WhereNull('visit_at').OrderBy('name').Get;
for Customer in Customers do WriteLn('      ', Customer.Name);
Names := Customers.Where('credit_limit', '>', 0).SortBy('name').Pluck('name');

TCustomer.Where('email', 'carl@x.com').First.Delete;      { soft delete }
TCustomer.OnlyTrashed.Restore;
```

Tudo do capítulo [Consultas](queries.md) vale direto na classe: `TCustomer.Where(...)`.

## Referência rápida

| Para | Use |
| --- | --- |
| Definir tabela, campos liberados, campos ocultos e conversões | `Model.Table`, `Model.Fillable`, `Model.Hidden`, `Model.Casts` em `Configure` |
| Criar e gravar | `TCustomer.New([...])` (`Create` é o construtor do Pascal) |
| Apagar pela chave | `TCustomer.Delete([1, 2])` |
| Comparar models ou tirar alguns da lista | `IsSame` / `IsNot` / `Except_` |
| Carregar relações | `Include('orders')` (`with` é palavra reservada) |
| Escrever um escopo | `class procedure OnlyActive(Query: TQuery<TCustomer>); static;` e `.Scope(TCustomer.OnlyActive)` |
| Escrever um escopo com argumento | `class procedure InState(Query: TQuery<TCustomer>; const Args: array of TDbValue); static;` e `.Scope(TCustomer.InState, ['NY'])` |
| Criar um escopo global | `AddGlobalScope(Model, 'active', OnlyActive)` em `Configure` |
| Calcular um campo | uma propriedade só de leitura, que entra no JSON com `Model.Appends` |
| Tratar um valor na atribuição | um método `SetX` |
| Escolher o tipo da coluna | o tipo da propriedade: `Int64`, `Boolean`, um enumerado, `TJson` |
| Gravar um enumerado | o nome do item, como está no Pascal: `TStatus = (pending, paid)` grava `'pending'`. Combine com `Table.Enum('status', ['pending', 'paid'])` |
| Converter com regra | `hashed`, `encrypted`, `decimal:2`, `date:d/m/Y`, `datetime:Y-m-d H:i` |
| Usar UUID, ULID e soft delete | `Model.HasUuids`, `Model.HasUlids`, `Model.SoftDeletes` |
| Limpar registros antigos de tempos em tempos | `class function Prunable: TModelQuery; override`, e `PruneModels([TLog])` |
| Ligar o modo rigoroso | `TModelBase.ShouldBeStrict` |

## Eventos

Para reagir quando um model é gravado ou apagado, sobrescreva `Creating`, `Created`, `Updating`, `Saving`, `Deleting` e os demais no próprio model. Você também pode reunir tudo num observer:

```pascal
type
  TCustomerObserver = class(TObserver<TCustomer>)
    procedure Deleted(Model: TCustomer); override;
  end;

procedure TCustomerObserver.Deleted(Model: TCustomer);
begin
  Model.OrdersQuery.Delete;
end;
```

Registre o observer no boot:

```pascal
TCustomer.Observe(TCustomerObserver);     { no boot }
```

- Chame `CancelEvent` num evento "-ing" para desistir da operação. Nesse caso `Save` devolve False.
- O observer é um só para todas as threads, então não guarde estado nele.
- Quando `AfterCommit` devolve True, os eventos "-ed" esperam o commit.
- Dentro de `Lazy` e `Chunk`, o observer recebe uma cópia do model, sem as relações.

## Gravação

Estas regras decidem o que chega ao banco.

- **Sem `Fillable` nem `Guarded`, nenhum campo entra** por `New`, `Fill` ou `Update`. Para liberar tudo, use `Model.Unguarded`.
- **Texto vazio que você não informou** fica fora do INSERT, e vale o padrão da coluna.
- **Número, booleano, enumerado e `TNullable` vão sempre** (0, False, NULL), porque o Pascal não sabe se alguém os preencheu. Se a coluna tem um padrão, repita em `Model.Default`.
- **Gravar um registro que não existe mais** gera 404.
- **Em `Updated` e `Saved`, use `WasChanged`.** O que acabou de ser gravado já não está `IsDirty`.
- **`Update` e `Delete` pela consulta** não disparam eventos.
- **`WithTrashed.Where(...).Delete`** continua sendo soft delete. Para apagar de vez, use `ForceDelete`.

## Datas e dinheiro

Datas e valores `Currency` seguem algumas regras na entrada e no JSON.

- **Data pura (`TDate`) que chega com hora e fuso** guarda o dia escrito: `2026-12-31T00:00:00Z` é dia 31. Em `TDateTime`, o horário é convertido para o fuso da aplicação.
- **Datas no JSON** saem em ISO 8601 UTC (`2026-12-31T15:00:00.000000Z`), convertidas a partir do fuso de `Carbon.SetTimezone`. Um `TDate` sai como `2026-12-31`. Mude com `Model.DateFormat` ou com uma conversão.
- **`Currency`** sai como número, ou como texto com `decimal:2`.

## Coleções

`Get` devolve uma `TCollection<T>`, que você percorre com `for Customer in Customers do`. Estes métodos trabalham na memória:

- Buscar: `Find`, `FindOrFail` (404), `Only`, `Except_`, `Diff`
- Filtrar e transformar: `Filter`, `Reject`, `Map`, `Pluck`, `Sum`
- Ordenar e agrupar: `SortBy`, `GroupBy('state')['NY']`, `KeyBy`, `Chunk`

`Fresh` e `Load` voltam ao banco, e `ToQuery` transforma a coleção em consulta.
