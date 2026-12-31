# Database queries

`Db.Table` builds SQL queries with chained methods, without writing the SQL by hand.

| Unit | What it has |
| --- | --- |
| `Clermont.Db` | connections and transactions |
| `Clermont.Query` | `Db.Table` |
| `Clermont.Db.MySql` | the driver |

List `Clermont.Database` in your program. It already brings the driver and connects pagination, locale, hashing and encryption.
The examples here are compiled in `tests/docs/examples_database.pas`.

## Building queries

Chain the methods and finish with one that runs the query, such as `Get` or `Update`:

```pascal
Orders := Db.Table('x_orders as p')
  .Join('x_customers as c', 'c.id', 'p.customer_id')
  .Where('p.paid', True)
  .WhereGroup.Where('p.total', '>=', 100).OrWhereNull('c.deleted_at').EndGroup
  .WhereIn('c.id', Db.Table('x_customers').Select(['id']).Where('active', True))
  .GroupBy(['c.id', 'c.name'])
  .Having('sum', '>', 0)
  .Select(['c.name']).SelectRaw('sum(p.total) as sum')
  .OrderByDesc('sum').Limit(10)
  .Get;                                        { TJson: an array of objects }

Changed := Db.Table('x_orders').Where('paid', False).Update(['paid', True, 'total', Db.Raw('total + 1')]);
Db.Table('x_roles').Upsert([['id', 1, 'name', 'admin'], ['id', 2, 'name', 'reader']], ['id'], ['name']);
Db.Table('x_roles').Where('id', 2).Increment('uses_count', 5);

for Line in Db.Table('x_orders').Lazy(500) do   { in batches; each batch frees the previous one }
  Inc(Total, Line.Get('id').AsInt);
```

These are the main methods:

- **Filters**: `Where`, `OrWhere`, `WhereNot`, `WhereAny/All/None`, `WhereIn`, `WhereBetween`, `WhereNull`, `WhereColumn`, `WhereExists`,
  `WhereLike`, `WhereFullText`, `WhereJsonContains/ContainsKey/Length`, `When`
- **Dates**: `WhereDate/Year/Month/Day/Time`, `WherePast/Future/Today`
- **Joins and unions**: `Join/LeftJoin/JoinSub/JoinLateral`, `Union`
- **Grouping and order**: `GroupBy`, `Having`, `OrderBy`, `Latest`, `InRandomOrder`, `InOrderOf`
- **Reading**: `Pluck`, `Chunk`, `ChunkById`, `Lazy`, `LockForUpdate`
- **Writing**: `Insert`, `InsertGetId`, `InsertOrIgnore`, `InsertUsing`, `Upsert`, `UpdateOrInsert`, `Increment`
- **Debugging**: `ToSql`, `ToRawSql`, `Dump`, `DD`

| To | Write |
| --- | --- |
| Put parentheses in a filter | `.WhereGroup. ... .EndGroup` (also `OrWhereGroup`, `WhereNotGroup`) |
| Filter under a condition | `.When(Condition).Where(...)`, which applies to the next method. For several, `.When(Condition).WhereGroup. ... .EndGroup` |
| Join with conditions | `.Join('t', JoinOn('a.id', 't.a_id').Where('t.paid', True))` |
| Use a subquery | `.WhereIn('id', Query)`, `.SelectSub(Query, 'x')` |
| Use a piece of SQL | `Db.Raw('votes + 1')` |
| Reach a field inside JSON | `.Where('options->theme', 'blue')`, also in `Update` and `OrderBy` |
| Run SQL directly | `Db.Select(Sql, [..])` and similar. `Select` returns `TJson` |
| Use another connection | `Db.Connection('x')`, registered at boot with `Db.AddConnection('x', Config)` |
| Watch the queries | `Db.Listen(Proc)`, `Db.WhenQueryingForLongerThan(500, Proc)` |

## Transactions

A transaction makes several changes count as one. `Commit` confirms them all:

```pascal
Tx := Db.BeginTransaction;                     { without Commit, it rolls back by itself at the end of the scope, even on an exception }
Db.Table('x_customers').Where('id', 1).LockForUpdate.First;
Db.Update('update x_customers set credit_limit = credit_limit - ? where id = ?', [10, 1]);
Tx.Commit;
```

| To | Write |
| --- | --- |
| Retry on a deadlock | `Db.Transaction(Proc, 3)`, with a plain procedure or a method |
| Run something after the commit | `Db.AfterCommit(Proc)` |

If `AfterCommit` fails, the transaction is not rolled back or repeated, because it was already saved. The exception goes on.

## Safety

- **Values** are always parameters.
- **Names** (table, column, direction, operator) are checked, and rejected if they have anything besides letters, numbers and `_`.
- Only `Raw` and the `...Raw` methods take your own SQL. Never add user text to them. Pass it in `[...]`.
- **Update and Delete without a Where** raise an error. If that is what you want, write `.AllRows.Delete`.

## Behavior worth knowing

- `Where('x', DbNull)` becomes `IS NULL`.
- `Update` and `Delete` return the rows they **found**, even those that already had the value.
- You can pass a `Carbon` as a value: `.Where('created_at', '<', Carbon.Now.SubHours(48))`.
- `WhereIn` also accepts a `TJson`, like the one from `Arr.Pluck(Items, 'product_id')`.
- `Sum` returns a `Double`. For money use `SumMoney`, which is exact.
- With `Lazy` and `Chunk`, each batch frees the previous one. Don't keep the rows after the loop.
- `Db.Listen` runs on the thread of the query, so your listener has to be thread-safe.

## Configuration

The connection comes from `.env`:

| Variable | What it sets |
| --- | --- |
| `DB_HOST`, `DB_PORT`, `DB_DATABASE`, `DB_USERNAME`, `DB_PASSWORD` | server, database and login |
| `DB_POOL` | number of connections |
| `DB_TLS` | encrypted connection |
| `DB_READ_HOST` | read servers, separated by commas |
| `DB_STICKY` | with `true`, after a write the rest of the request reads from the write server |

## COUNT(*) on a large table

MySQL 8 splits a `COUNT(*)` without a `WHERE` into 4 threads. That helps a one-off report, but it chokes an API with many requests at
the same time. So each connection starts with 1. For a heavy report, turn it on just there:

```pascal
var
  Pinned: TTransaction;
begin
  Pinned := Db.Reserve;                                            { the same connection until Commit }
  Db.Unprepared('SET SESSION innodb_parallel_read_threads=4');
  Total := TSale.Count;
  Db.Unprepared('SET SESSION innodb_parallel_read_threads=1');     { it goes back to the pool, so leave it as it was }
  Pinned.Commit;
end;
```
