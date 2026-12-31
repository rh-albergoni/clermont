# Migrations

Uma migration é uma unit que descreve uma mudança no banco. Ela fica em `database/migrations`, e o `migrate` roda as pendentes em ordem.

## Escrevendo uma migration

A tabela é uma variável (`T := Schema.Create(...)`). Coluna de texto é `Str` e coluna de conjunto é `SetOf`.

```pascal
unit m2026_12_31_120000_create_orders_table;   { o nome registrado é o da unit sem o m }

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
  T: TBlueprint;
begin
  T := Schema.Create('orders');
  T.Id;
  T.ForeignId('customer_id').Constrained.CascadeOnDelete;        { customer_id -> customers.id }
  T.Enum('status', ['new', 'paid']).Default('new').Index;
  T.Decimal('total', 12, 2);
  T.Json('items').Default(Raw('(JSON_ARRAY())'));
  T.Timestamps;
  T.Index(['customer_id', 'created_at']);

  T := Schema.Table('customers');
  T.Str('nickname', 60).Nullable.After('name');
  T.Str('name', 150).Change;
  Db.Execute('UPDATE customers SET nickname = name');
end;

procedure TCreateOrdersTable.Down;
var
  T: TBlueprint;
begin
  Schema.DropIfExists('orders');
  T := Schema.Table('customers');
  T.DropColumn('nickname');
end;

initialization
  RegisterMigration('2026_12_31_120000_create_orders_table', TCreateOrdersTable);

end.
```

## Quando o SQL roda

Você não precisa mandar nada. O SQL de cada tabela roda sozinho antes da próxima consulta desta thread (`Db.Execute`,
`Schema.HasTable` e outras) ou no fim do `Up` ou do `Down`. Para rodar na hora, chame `T.Build` ou `Schema.Flush`.

- Depois de gravada a tabela, a variável `T` não aceita mais nada. Chame `Schema.Table` para continuar.
- Fora de uma migration, termine com `Schema.Flush`.
- `Schema.Create` gera um único `CREATE TABLE`, com índices e chaves. Ou a tabela nasce inteira, ou não nasce.
- `Schema.Table` junta tudo num único `ALTER TABLE` quando um passo não depende do outro. Renomear sai separado, e apagar e recriar o
  mesmo nome também.
- O MySQL não desfaz `CREATE` nem `ALTER`. Se a migration falhar no meio, o comando avisa quantos comandos já rodaram.
- `Db.BeginTransaction` grava antes o que estiver pendente. Uma migration que termina sem `Commit` falha.
- Dentro da migration, `Db` e `Schema` usam a conexão dela (`function Connection: string; override`).

## Opções de coluna e tabela

| Para | Escreva |
|---|---|
| Criar coluna de texto ou de conjunto | `T.Str('x', 50)` / `T.SetOf('x', [...])` |
| Usar valor padrão calculado | `.Default(Raw('...'))` |
| Usar valor padrão nulo | `.Default(DbNull)` (unit `Clermont.Db.Driver`) |
| Criar chave para um model | `T.ForeignIdFor(TUser)` |
| Definir a posição da coluna | `.After('x')` em cada coluna |
| Apagar coluna ou índice | `T.DropColumn(['a', 'b'])`, `T.DropIndex(['a'])` |
| Apagar chave estrangeira | `T.DropForeign('name')` com o nome da chave, ou `T.DropForeign(['column'])` com as colunas |
| Desligar as chaves por um momento | `Schema.WithoutForeignKeyConstraints(SomeMethod)` |
| Definir opções da tabela | `T.Engine('InnoDB')`, `T.Comment`, `T.Temporary` |
| Usar transação ou condição para rodar | `function WithinTransaction`, `function ShouldRun` |

Há também atalhos: `T.Money` (15,2), `T.BigInt`, `T.Int`, `T.Bool` e `T.Blob` (longblob).

`Id` e `ForeignId` são `bigint unsigned`. As colunas de `Timestamps` são `timestamp`, que só vai até 2038. Use `T.DateTime` se precisar
passar disso.

## Comandos

Cite `Clermont.Db.Register` no `uses` do programa e os comandos entram no `Clermont`. Você pode rodá-los no terminal (`./app migrate`) ou no
código (`Cli.Call('migrate', ['--force'])`).

```text
migrate [--pretend] [--step] [--seed] [--seeder=X] [--force] [--isolated] [--graceful] [--schema-path=F] [--schema-only]
migrate:rollback [--step=N | --batch=N] [--pretend]     migrate:reset     migrate:refresh [--step=N] [--seed]
migrate:fresh [--seed] [--drop-views]     migrate:status [--pending[=code]]     migrate:install
schema:dump [--path=F] [--prune] [--without-migration-data]
db:show [--counts] [--views] [--json]     db:table table [--json]     db:monitor [--databases=a,b] [--max=N]
db:wipe [--drop-views]     db:seed     model:prune [--model=X] [--except=X] [--chunk=N] [--pretend]
```

- Só um servidor migra por vez. Os outros esperam até 30 s. Com `--isolated` saem na hora, com código 0.
- Em produção (`APP_ENV` ausente ou `production`) o comando pergunta antes. Sem terminal, cancela com código 1. `--force` pula a
  pergunta.
- `migrate:status --pending=1` sai com 1 se houver pendentes, o que ajuda no deploy.
- Uma migration pode levar até 24 h por comando SQL (`MigrationTimeoutMs`). O limite das requisições continua o mesmo.

### Arquivo de schema

Com muitas migrations, começar de um schema salvo é mais rápido. `schema:dump` grava `database/schema/<connection>-schema.sql` só com
consultas, sem `mysqldump`. O arquivo tem tabelas, views, rotinas, gatilhos e as migrations já rodadas.

O `migrate` carrega o arquivo quando nenhuma migration rodou ainda. Arquivos feitos pelo `mysqldump` também servem.

## Consultando a estrutura

`Schema` também responde perguntas sobre o banco atual: `Schema.HasTable`, `HasView`, `HasColumn(s)`,
`HasIndex(table, name or [columns], kind)`, `GetTables`, `GetViews`, `GetColumns`, `GetColumnListing`, `GetColumnType`, `GetIndexes` e
`GetForeignKeys`.

## Usando outro banco

Todo o SQL de estrutura está em `TDbDialect`, em `clermont.db.driver.pas`. `CompileTable` recebe a tabela como dados e devolve os comandos.
O migrator, o blueprint e os comandos não mudam.
