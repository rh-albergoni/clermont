# Authorization: Gate and policies

Authentication says who the user is. Authorization says what they can do. A policy groups the rules for one model, and the Gate answers the questions.

## Writing a policy

```bash
./clermont make:policy OrderPolicy --model=Order
```

The unit goes in `app/Policies` and registers itself with `RegisterPolicy(TOrderPolicy)`. The model comes from the type. To register one by hand, use `Gate.Policy(TOrder, TOrderPolicy)`.

```pascal
TOrderPolicy = class(TPolicy<TUser, TOrder>)
public
  procedure Before(User: TUser; const Ability: string; var Access: TAccessResponse); override;
  function View(User: TUser; Order: TOrder): TAccessResponse; override;
  function New(User: TUser): TAccessResponse; override;                     { 'create' ability }
  function Update(User: TUser; Order: TOrder): TAccessResponse; override;
  procedure Abilities; override;                                            { your own }
  function Publish(User: TUser; Order: TOrder): TAccessResponse;
end;

procedure TOrderPolicy.Before(User: TUser; const Ability: string; var Access: TAccessResponse);
begin
  if User.Admin then Access := True;          { leave Access alone and the check goes on to the method }
end;

function TOrderPolicy.Update(User: TUser; Order: TOrder): TAccessResponse;
begin
  Result := User.Id = Order.UserId;           { a Boolean works directly }
end;

function TOrderPolicy.View(User: TUser; Order: TOrder): TAccessResponse;
begin
  if User.Id = Order.UserId then Result := Allow else Result := DenyAsNotFound;
end;

procedure TOrderPolicy.Abilities;
begin
  Ability('publish', Publish);
end;
```

- **Methods:** `ViewAny`, `View`, `New`, `Update`, `Delete`, `Restore`, `ForceDelete`. Anything you don't override is denied.
- **Responses:** `Allow`, `Deny('reason')`, `DenyWithStatus(402, 'reason')`, `DenyAsNotFound`.
- **Injection:** the container fills in the policy's `published` properties.

## Where to use it

You can check a permission from the user, the controller, the route or a validation rule. The user methods come from `Clermont.Auth`. `Gate` and the controller's `Authorize` come from `Clermont.Gate`.

| To | Use |
| --- | --- |
| Ask about the user | `User.Can('update', Order)`, `Cannot`, `CanAny` |
| Check an ability without an object | `User.Can('create', TOrder)` |
| Check an ability with arguments | `Gate.Allows('move', [Order, 3])`. In the method, `Args[1].Int` |
| Ask in other ways | `Gate.Authorize`, `Denies`, `Any`, `None`, `Check`, `Inspect`, `ForUser` |
| Require it in the controller | `Authorize('update', Order)` |
| Require it on the route | `.Middleware('can:update,order')` or `.Can('update', 'order')`. Without an object, `.Can('create', TOrder)` |
| Require it for every action | `Route.ApiResource('orders', TOrderController).AuthorizeResource(TOrder)` |
| Define an ability | `Gate.Define<TUser>('view-report', ViewReport)`, `Gate.Define<TUser, TOrder>('edit', CanEdit)` |
| Run code before and after every check | `Gate.Before(Proc)`, `Gate.After(Proc)` |
| Use it as a validation rule | `'can:use,TX'` (the value arrives in `Args[1]`) or `'can:use'` (in `Args[0]`) |

## Good to know

- Functions that return `TAccessResponse` use `Gate.DefineAccess<...>`.
- A guest is always denied without running any check. To let guests through, with `User = nil`, use `Gate.Define(...).AllowGuests` or override `AllowsGuests` in the policy.
- A wrong type is a programming error: another model, another user class, or a class where an object is expected. It gives a 500 and never grants access.
- The 404 from `DenyAsNotFound` has the same message as a record that doesn't exist.

## Resource routes

`AuthorizeResource` only covers the routes of the `ApiResource`. An extra route, such as `/orders/{order}/publish`, needs its own `Can`.

In a nested resource, it checks the child's policy and never the parent's. Add these two:

- `.Middleware('can:view,customer')` checks the parent.
- `.Scoped([])` requires the child to belong to that parent.
