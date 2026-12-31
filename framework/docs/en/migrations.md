# Migrations

A migration is a unit that describes a change to the database. It lives in `database/migrations`, and `migrate` runs the pending ones in
order.

## Writing a migration

The table is a variable (`Table := Schema.Create(...)`). A text column is `Str` and a set column is `SetOf`.

```pascal
unit m2026_12_31_120000_create_orders_table;   { the registered name is the unit name without the m }

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateOrdersTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateOrdersTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('orders');
  Table.Id;
  Table.ForeignId('customer_id').Constrained.CascadeOnDelete;    { customer_id -> customers.id }
  Table.Enum('status', ['new', 'paid']).Default('new').Index;
  Table.Decimal('total', 12, 2);
  Table.Json('items').Default(Raw('(JSON_ARRAY())'));
  Table.Timestamps;
  Table.Index(['customer_id', 'created_at']);

  Table := Schema.Table('customers');
  Table.Str('nickname', 60).Nullable.After('name');
  Table.Str('name', 150).Change;
  Db.Execute('UPDATE customers SET nickname = name');
end;

procedure TCreateOrdersTable.Down;
var
  Table: TBlueprint;
begin
  Schema.DropIfExists('orders');
  Table := Schema.Table('customers');
  Table.DropColumn('nickname');
end;

initialization
  RegisterMigration('2026_12_31_120000_create_orders_table', TCreateOrdersTable);

end.
```

## When the SQL runs

You don't have to send anything. The SQL of each table runs by itself before the next query on this thread (`Db.Execute`,
`Schema.HasTable` and so on), or at the end of `Up` or `Down`. To run it right away, call `Table.Build` or `Schema.Flush`.

- Once the table is saved, the variable `Table` accepts nothing else. Call `Schema.Table` to continue.
- Outside a migration, finish with `Schema.Flush`.
- `Schema.Create` generates a single `CREATE TABLE`, with indexes and keys. The table is created whole or not at all.
- `Schema.Table` puts everything in a single `ALTER TABLE` when no step depends on another. A rename runs separately, and so does
  dropping and recreating the same name.
- MySQL does not roll back `CREATE` or `ALTER`. If a migration fails halfway, the command tells you how many statements already ran.
- `Db.BeginTransaction` first saves whatever is pending. A migration that ends without a `Commit` fails.
- Inside a migration, `Db` and `Schema` use the migration's own connection (`function Connection: string; override`).

## Column and table options

| To | Write |
|---|---|
| Add a text or set column | `Table.Str('x', 50)` / `Table.SetOf('x', [...])` |
| Use a computed default | `.Default(Raw('...'))` |
| Use a null default | `.Default(DbNull)` (unit `Clermont.Db.Driver`) |
| Add a key to a model | `Table.ForeignIdFor(TUser)` |
| Set the column position | `.After('x')` on each column |
| Drop a column or an index | `Table.DropColumn(['a', 'b'])`, `Table.DropIndex(['a'])` |
| Drop a foreign key | `Table.DropForeign('name')` with the key name, or `Table.DropForeign(['column'])` with the columns |
| Turn off foreign keys for a moment | `Schema.WithoutForeignKeyConstraints(SomeMethod)` |
| Set table options | `Table.Engine('InnoDB')`, `Table.Comment`, `Table.Temporary` |
| Use a transaction or a condition to run | `function WithinTransaction`, `function ShouldRun` |

There are also shortcuts: `Table.Money` (15,2), `Table.BigInt`, `Table.Int`, `Table.Bool` and `Table.Blob` (longblob).

`Id` and `ForeignId` are `bigint unsigned`. `Timestamps` columns are `timestamp`, which only goes up to 2038. Use `Table.DateTime` if you
need to go past that.

## Commands

List `Clermont.Db.Register` in the `uses` of your program and the commands become part of `Clermont`. You can run them from the terminal
(`./app migrate`) or from code (`Cli.Call('migrate', ['--force'])`).

```text
migrate [--pretend] [--step] [--seed] [--seeder=X] [--force] [--isolated] [--graceful] [--schema-path=F] [--schema-only]
migrate:rollback [--step=N | --batch=N] [--pretend]     migrate:reset     migrate:refresh [--step=N] [--seed]
migrate:fresh [--seed] [--drop-views]     migrate:status [--pending[=code]]     migrate:install
schema:dump [--path=F] [--prune] [--without-migration-data]
db:show [--counts] [--views] [--json]     db:table table [--json]     db:monitor [--databases=a,b] [--max=N]
db:wipe [--drop-views]     db:seed     model:prune [--model=X] [--except=X] [--chunk=N] [--pretend]
```

- Only one server migrates at a time. The others wait up to 30 s. With `--isolated` they leave right away, with code 0.
- In production (`APP_ENV` missing or `production`) the command asks first. Without a terminal it cancels with code 1. `--force` skips
  the question.
- `migrate:status --pending=1` exits with 1 if anything is pending, which is handy in a deploy.
- A migration can take up to 24 h per statement (`MigrationTimeoutMs`). The limit for requests stays the same.

### Schema file

With many migrations, starting from a saved schema is faster. `schema:dump` writes `database/schema/<connection>-schema.sql` with plain
queries, without `mysqldump`. The file has tables, views, routines, triggers and the migrations that already ran.

`migrate` loads the file when no migration has run yet. Files made by `mysqldump` work too.

## Inspecting the schema

`Schema` also answers questions about the current database: `Schema.HasTable`, `HasView`, `HasColumn(s)`,
`HasIndex(table, name or [columns], kind)`, `GetTables`, `GetViews`, `GetColumns`, `GetColumnListing`, `GetColumnType`, `GetIndexes` and
`GetForeignKeys`.

## Supporting another database

All the schema SQL is in `TDbDialect`, in `clermont.db.driver.pas`. `CompileTable` receives the table as data and returns the statements.
The migrator, the blueprint and the commands don't change.
