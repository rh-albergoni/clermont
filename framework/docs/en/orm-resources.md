# API resources

A resource decides what a model looks like in your API. You choose the fields, and the database columns stay out of sight.

Resources live in the `Clermont.Resources` unit. The examples are compiled in `framework/tests/examples_database.pas` and, with routes, in `framework/tests/test_app_orm.pas`.

## Writing a resource

Inherit from `TResource<T>` and override `ToArray`:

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
    'paid', WhenLoadedDo('orders', HowManyPaid),           { ...Do: only called if the relation was loaded }
    'orders_count', WhenCounted('orders'),
    'level', WhenPivotLoaded('x_customer_role', 'level'),
    MergeWhen(Model.Active, ['state', 'active'])]);
end;
```

## Returning a resource

In the controller, return one model, a list or a page:

```pascal
Result := TCustomerResource.Make(Customer);                                    { inside "data", and 201 if it was just created }
Result := TCustomerResource.Collection(TCustomer.Include('orders').Paginate);  { data, links, meta }
Result := TCustomerResource.Make(Customer).Additional(['version', 2]).Header('X-New', '1').Status(202);
```

## Quick reference

| To | Use |
| --- | --- |
| Read a column | `Model.Name` |
| Read a column that can be NULL | `Attr('name')`, which comes out as `null` (`Model.Name` would give `""`) |
| Include a field only sometimes | `When`, `Unless`, `MergeWhen`, `WhenLoaded`, `WhenCounted`, `WhenAggregated`, `WhenPivotLoaded`, `WhenHas`, `WhenNotNull` |
| Compute a value only when the condition holds | `WhenDo(Condition, Method)`, `WhenLoadedDo('p', Method)` |
| Add data at the top level | `function WithData: TJson; override` |
| Change the page's links and meta | override `PaginationInformation` |
| Write your own collection | inherit from `TResourceCollection` and set `Collects` |
| Remove or rename the `data` wrapper | `TResourceBase.WithoutWrapping` / `TResourceBase.Wrap('x')`, at boot |

## Values that depend on the condition

`When(Condition, Value)` always computes the value, even when the field is left out. If the value only makes sense when the condition holds, like `Model.Orders.Count`, use the `...Do` version. It takes a method and calls it only when needed.
