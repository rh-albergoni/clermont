# Relationships

Often a property is all you need to declare a relation. The rest goes in `Configure`.

- A `TCollection<TOrder>` property is a "has many".
- A `TCustomer` property is a "belongs to" if there is a `customer_id`, or a "has one" if there isn't.

The models used here are in the [ORM](orm.md) chapter, and the examples are compiled in `framework/tests/examples_database.pas`.

## Using relations

Load relations with the query, filter by them, or write through them:

```pascal
L := TCustomer.Include('orders').Include('roles').WithCount('orders').WithSum('orders', 'total').Get;   { 3 queries in all }
L := TCustomer.WhereHas('orders', TOrder.Where('total', '>', 50)).Get;
L := TCustomer.WhereRelation('orders', 'paid', True).WhereDoesntHave('roles').Get;

C := TCustomer.First;
C.OrdersQuery.New(['total', 30]);             { saves with customer_id filled in }
C.RolesQuery.Attach(1, ['level', 3]);
C.RolesQuery.Sync([1, PivotRow(2, ['level', 9])]);
C.Load('roles');
for P in C.Roles do WriteLn('      ', P.Name, ' ', P.Pivot['level'].AsInt);
```

## Declaring relations

When the convention isn't enough, declare the relation in `Configure`:

| To | Use, in `Configure` |
| --- | --- |
| One to one, one to many and the inverse | `M.HasOne('Profile', TProfile)`, `M.HasMany(...)`, `M.BelongsTo(...)`, with `.ForeignKey` and `.LocalKey` |
| Many to many | `M.BelongsToMany('Roles', TRole).WithPivot(['active']).WithTimestamps.PivotAs('membership')` |
| Go through another model | `M.HasManyThrough('Items', TItem, TOrder)` |
| Polymorphic | `M.MorphMany('Images', TImage, 'imageable')`, `M.MorphTo('Imageable')` (a `TModelBase` property) |
| Polymorphic, many to many | `M.MorphToMany('Tags', TTag, 'taggable')`, `M.MorphedByMany(...)` |
| Fine-tune | `LatestOfMany`, `OfMany`, `WithDefault`, `Chaperone`, chained |
| Name a polymorphic type | `MorphMap('order', TOrder)` at boot |
| Include a deleted owner | `M.BelongsTo('Customer', TCustomer).WithTrashed` |

- Call `MorphMap` for every model that is a polymorphic owner. Without it, the type is only known after the class is used for the first time. `EnforceMorphMap` makes the alias mandatory.
- `WithTrashed` on a relation applies to `Include`, `Load`, `WhereHas` and so on, but not to `MorphTo`.

## Reading and changing relations

| To | Use |
| --- | --- |
| Query the relation | `C.Related<TOrder>('orders')`. Wrap it in a method, like `OrdersQuery` |
| Read the relation | the property, which only holds what was loaded (`Include`, `Load`) |
| Load it on first read | a getter with `GetRelation('orders')` |
| Load with a filter | `.Include('orders', TOrder.Where('paid', True))` |
| Load nested levels, with chosen columns | `.Include('orders.items:id,name')` |
| Count and sum | `WithCount`, `WithSum`, `LoadCount` and similar |
| Read the count | `C.GetAttribute('orders_count')`, or declare the property and `M.Aggregate('OrdersCount')` |
| Filter by the relation | `.WhereHas('orders', TOrder.Where(...), '>=', 3)` |
| Attach and detach | `Attach`, `Detach`, `Sync`, `Toggle`, `UpdateExistingPivot` on the relation query |
| Set pivot values per row | `PivotRow(2, ['level', 9])` |
| Read a pivot table column | `P.Pivot['level'].AsInt` |

## Good to know

- A soft-deleted owner disappears from the relation, and the property is `nil`. If the child still needs it, like the customer of an old order, use `WithTrashed`.
- `Include` runs one query per relation, no matter how many models there are.
- `TModelBase.PreventLazyLoading` turns lazy loading into an error.

## Models that reference each other across units

Pascal doesn't let two units use each other in their `interface` sections. Declare one side as `TModelCollection` or `TModelBase` and give the class in `Configure`. The other unit goes in the `uses` of the `implementation`:

```pascal
property Products: TModelCollection read FProducts;      { unit Category. The Product unit already uses Category }

M.BelongsToMany('Products', TProduct);                   { in Configure }
```
