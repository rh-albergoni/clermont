# Seeders

Um seeder preenche o banco com dados iniciais ou de teste. Cada um é uma classe com um método `Run`, em `database/seeders`.

## Escrevendo um seeder

O `DatabaseSeeder` é o que o `db:seed` roda por padrão. Em geral ele só chama os outros:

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
    function WithoutModelEvents: Boolean; override;   { opcional: cala os eventos, aqui e nos seeders chamados }
  end;

implementation

procedure TDatabaseSeeder.Run;
begin
  Call([TCustomerSeeder]);                 { também CallSilent e CallOnce }
end;

function TDatabaseSeeder.WithoutModelEvents: Boolean;
begin
  Result := True;
end;

initialization
  RegisterSeeder(TDatabaseSeeder);

end.
```

| Para | Escreva |
|---|---|
| Não disparar eventos | `function WithoutModelEvents: Boolean; override` |
| Chamar outros seeders | `Call([TUserSeeder])` |
| Rodar um só | `db:seed --class=UserSeeder` (com ou sem o `T`) |

## Services e memória

Um seeder não recebe injeção. Peça o service com `App.Make<TOrderService>`.

Cada seeder roda no próprio escopo, então tudo o que ele cria é liberado ao terminar. Em volume grande, divida o trabalho em vários
seeders ou use `BeginScope` e `EndScope` em cada lote.
