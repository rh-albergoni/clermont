# ORM

A model is a class that maps to a table. You declare the columns as typed properties, and the ORM reads, saves and serializes them for you.

It lives in the `Clermont.Orm` unit. Add `Clermont.Nullable` for columns that need to tell NULL from empty. The examples here are compiled in `framework/tests/examples_database.pas`.

## Defining models

Declare the related models first (`TOrder = class;`), including the model itself. `TModel<TCustomer>` needs the name to be known already.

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
    { TNullable tells NULL from empty. Without it, NULL is read as '' or 0 }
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
    property Initial: string read GetInitial;              { accessor }
    property Orders: TCollection<TOrder> read FOrders;     { has many: x_orders.customer_id }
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
    property Customer: TCustomer read FCustomer;           { belongs to: customer_id }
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
  Model.Table('x_customers');              { without this: plural of the class name }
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

## Using models

Create, find, change, filter and delete:

```pascal
Customer := TCustomer.New(['name', 'Beth', 'email', 'BETH@x.com', 'password', 'secret']); { creates: only Fillable fields go in }
Customer.CreditLimit := 200;
Customer.Save;                                 { UPDATE of only what changed }
Customer := TCustomer.FindOrFail(Customer.Id); { 404 if there is none }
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

Everything in the [Queries](queries.md) chapter works directly on the class: `TCustomer.Where(...)`.

## Quick reference

| To | Use |
| --- | --- |
| Set the table, fillable fields, hidden fields and casts | `Model.Table`, `Model.Fillable`, `Model.Hidden`, `Model.Casts` in `Configure` |
| Create and save | `TCustomer.New([...])` (`Create` is the Pascal constructor) |
| Delete by key | `TCustomer.Delete([1, 2])` |
| Compare models, or leave some out of a list | `IsSame` / `IsNot` / `Except_` |
| Load relations | `Include('orders')` (`with` is a reserved word) |
| Write a scope | `class procedure OnlyActive(Query: TQuery<TCustomer>); static;` and `.Scope(TCustomer.OnlyActive)` |
| Write a scope with an argument | `class procedure InState(Query: TQuery<TCustomer>; const Args: array of TDbValue); static;` and `.Scope(TCustomer.InState, ['NY'])` |
| Add a global scope | `AddGlobalScope(Model, 'active', OnlyActive)` in `Configure` |
| Compute a field | a read-only property, which goes into the JSON with `Model.Appends` |
| Change a value as it is set | a `SetX` method |
| Choose the column type | the property type: `Int64`, `Boolean`, an enum, `TJson` |
| Store an enum | the item name, as written in Pascal: `TStatus = (pending, paid)` saves `'pending'`. Match it with `Table.Enum('status', ['pending', 'paid'])` |
| Cast with a rule | `hashed`, `encrypted`, `decimal:2`, `date:d/m/Y`, `datetime:Y-m-d H:i` |
| Use UUIDs, ULIDs and soft deletes | `Model.HasUuids`, `Model.HasUlids`, `Model.SoftDeletes` |
| Clean up old records regularly | `class function Prunable: TModelQuery; override`, and `PruneModels([TLog])` |
| Turn on strict mode | `TModelBase.ShouldBeStrict` |

## Events

To react when a model is saved or deleted, override `Creating`, `Created`, `Updating`, `Saving`, `Deleting` and so on in the model. You can also group them in an observer:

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

Register the observer at boot:

```pascal
TCustomer.Observe(TCustomerObserver);     { at boot }
```

- Call `CancelEvent` in an "-ing" event to abort the operation. `Save` then returns False.
- All threads share a single observer, so don't keep state in it.
- When `AfterCommit` returns True, the "-ed" events wait for the commit.
- Inside `Lazy` and `Chunk`, the observer gets a copy of the model, without its relations.

## Saving

These rules decide what reaches the database.

- **Without `Fillable` or `Guarded`, no field gets in** through `New`, `Fill` or `Update`. To allow everything, use `Model.Unguarded`.
- **Empty text you never set** stays out of the INSERT, so the column default applies.
- **Numbers, booleans, enums and `TNullable` always go in** (0, False, NULL), because Pascal can't tell whether anyone set them. If the column has a default, repeat it in `Model.Default`.
- **Saving a record that no longer exists** gives a 404.
- **In `Updated` and `Saved`, use `WasChanged`.** What was just saved is no longer `IsDirty`.
- **`Update` and `Delete` on a query** don't fire events.
- **`WithTrashed.Where(...).Delete`** is still a soft delete. To delete for good, use `ForceDelete`.

## Dates and money

Dates and `Currency` values follow a few rules on the way in and in the JSON.

- **A plain date (`TDate`) that arrives with a time and a zone** keeps the day as written: `2026-12-31T00:00:00Z` is the 31st. For a `TDateTime`, the time is converted to the application time zone.
- **Dates in the JSON** are ISO 8601 in UTC (`2026-12-31T15:00:00.000000Z`), converted from the `Carbon.SetTimezone` zone. A `TDate` comes out as `2026-12-31`. Change this with `Model.DateFormat` or a cast.
- **`Currency`** comes out as a number, or as text with `decimal:2`.

## Collections

`Get` returns a `TCollection<T>`, which you can loop over with `for Customer in Customers do`. These methods work in memory:

- Find: `Find`, `FindOrFail` (404), `Only`, `Except_`, `Diff`
- Filter and transform: `Filter`, `Reject`, `Map`, `Pluck`, `Sum`
- Sort and group: `SortBy`, `GroupBy('state')['NY']`, `KeyBy`, `Chunk`

`Fresh` and `Load` go back to the database, and `ToQuery` turns the collection into a query.
