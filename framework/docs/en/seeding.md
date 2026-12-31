# Seeding

A seeder fills the database with starting or test data. Each one is a class with a `Run` method, in `database/seeders`.

## Writing a seeder

`DatabaseSeeder` is the one `db:seed` runs by default. It usually just calls the others:

```pascal
unit DatabaseSeeder;                       { database/seeders/DatabaseSeeder.pas }

{$mode delphi}{$H+}

interface

uses
  Clermont.Seeder, CustomerSeeder;

type
  TDatabaseSeeder = class(TSeeder)
  public
    procedure Run; override;
    function WithoutModelEvents: Boolean; override;   { optional: silences the events, here and in the seeders called }
  end;

implementation

procedure TDatabaseSeeder.Run;
begin
  Call([TCustomerSeeder]);                 { also CallSilent and CallOnce }
end;

function TDatabaseSeeder.WithoutModelEvents: Boolean;
begin
  Result := True;
end;

initialization
  RegisterSeeder(TDatabaseSeeder);

end.
```

| To | Write |
|---|---|
| Fire no events | `function WithoutModelEvents: Boolean; override` |
| Call other seeders | `Call([TUserSeeder])` |
| Run just one | `db:seed --class=UserSeeder` (with or without the `T`) |

## Services and memory

A seeder gets no injection. Ask for the service with `App.Make<TOrderService>`.

Each seeder runs in its own scope, so everything it creates is freed when it ends. For large volumes, split the work into several
seeders or use `BeginScope` and `EndScope` for each batch.
