# Consultas ao banco

`Db.Table` monta consultas SQL com métodos encadeados, sem você escrever o SQL à mão.

| Unit | O que tem |
| --- | --- |
| `Clermont.Db` | conexões e transações |
| `Clermont.Query` | `Db.Table` |
| `Clermont.Db.MySql` | o driver |

Cite `Clermont.Database` no programa. Ela já traz o driver e liga paginação, idioma, hash e criptografia.
Os exemplos daqui são compilados em `tests/docs/examples_database.pas`.

## Montando consultas

Encadeie os métodos e termine com um que executa a consulta, como `Get` ou `Update`:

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
  .Get;                                        { TJson: um array de objetos }

Changed := Db.Table('x_orders').Where('paid', False).Update(['paid', True, 'total', Db.Raw('total + 1')]);
Db.Table('x_roles').Upsert([['id', 1, 'name', 'admin'], ['id', 2, 'name', 'reader']], ['id'], ['name']);
Db.Table('x_roles').Where('id', 2).Increment('uses_count', 5);

for Line in Db.Table('x_orders').Lazy(500) do   { em lotes, e cada um libera o anterior }
  Inc(Total, Line.Get('id').AsInt);
```

Estes são os principais métodos:

- **Filtros**: `Where`, `OrWhere`, `WhereNot`, `WhereAny/All/None`, `WhereIn`, `WhereBetween`, `WhereNull`, `WhereColumn`, `WhereExists`,
  `WhereLike`, `WhereFullText`, `WhereJsonContains/ContainsKey/Length`, `When`
- **Datas**: `WhereDate/Year/Month/Day/Time`, `WherePast/Future/Today`
- **Joins e uniões**: `Join/LeftJoin/JoinSub/JoinLateral`, `Union`
- **Agrupamento e ordem**: `GroupBy`, `Having`, `OrderBy`, `Latest`, `InRandomOrder`, `InOrderOf`
- **Leitura**: `Pluck`, `Chunk`, `ChunkById`, `Lazy`, `LockForUpdate`
- **Gravação**: `Insert`, `InsertGetId`, `InsertOrIgnore`, `InsertUsing`, `Upsert`, `UpdateOrInsert`, `Increment`
- **Depuração**: `ToSql`, `ToRawSql`, `Dump`, `DD`

| Para | Escreva |
| --- | --- |
| Pôr parênteses no filtro | `.WhereGroup. ... .EndGroup` (também `OrWhereGroup`, `WhereNotGroup`) |
| Filtrar conforme uma condição | `.When(Condition).Where(...)`, que vale para o próximo método. Para vários, `.When(Condition).WhereGroup. ... .EndGroup` |
| Fazer join com condições | `.Join('t', JoinOn('a.id', 't.a_id').Where('t.paid', True))` |
| Usar uma subconsulta | `.WhereIn('id', Query)`, `.SelectSub(Query, 'x')` |
| Usar um trecho de SQL | `Db.Raw('votes + 1')` |
| Chegar a um campo dentro de JSON | `.Where('options->theme', 'blue')`, também em `Update` e `OrderBy` |
| Rodar SQL direto | `Db.Select(Sql, [..])` e similares. `Select` devolve `TJson` |
| Usar outra conexão | `Db.Connection('x')`, registrada no boot com `Db.AddConnection('x', Config)` |
| Acompanhar as consultas | `Db.Listen(Proc)`, `Db.WhenQueryingForLongerThan(500, Proc)` |

## Transações

Uma transação faz várias mudanças valerem como uma só. O `Commit` confirma todas:

```pascal
Tx := Db.BeginTransaction;                     { sem Commit, desfaz sozinha no fim do escopo, inclusive com exceção }
Db.Table('x_customers').Where('id', 1).LockForUpdate.First;
Db.Update('update x_customers set credit_limit = credit_limit - ? where id = ?', [10, 1]);
Tx.Commit;
```

| Para | Escreva |
| --- | --- |
| Tentar de novo em caso de deadlock | `Db.Transaction(Proc, 3)`, com procedure comum ou método |
| Rodar algo depois do commit | `Db.AfterCommit(Proc)` |

Se o `AfterCommit` falhar, a transação não é desfeita nem repetida, porque já foi gravada. A exceção segue adiante.

## Segurança

- **Valores** são sempre parâmetros.
- **Nomes** (tabela, coluna, direção, operador) são conferidos, e recusados se tiverem algo além de letras, números e `_`.
- Só `Raw` e os métodos `...Raw` levam SQL seu. Nunca junte texto do usuário neles. Passe em `[...]`.
- **Update e Delete sem Where** geram erro. Se for isso mesmo que você quer, escreva `.AllRows.Delete`.

## Comportamentos que vale saber

- `Where('x', DbNull)` vira `IS NULL`.
- `Update` e `Delete` devolvem as linhas **encontradas**, mesmo as que já tinham o valor.
- Um `Carbon` entra direto como valor: `.Where('created_at', '<', Carbon.Now.SubHours(48))`.
- `WhereIn` aceita também um `TJson`, como o de `Arr.Pluck(Items, 'product_id')`.
- `Sum` devolve `Double`. Para dinheiro use `SumMoney`, que é exato.
- Com `Lazy` e `Chunk`, cada lote libera o anterior. Não guarde as linhas para depois do laço.
- `Db.Listen` roda na thread da consulta, então o seu ouvinte precisa ser seguro para várias threads.

## Configuração

A conexão vem do `.env`:

| Variável | O que define |
| --- | --- |
| `DB_HOST`, `DB_PORT`, `DB_DATABASE`, `DB_USERNAME`, `DB_PASSWORD` | servidor, banco e login |
| `DB_POOL` | quantidade de conexões |
| `DB_TLS` | conexão criptografada |
| `DB_READ_HOST` | servidores de leitura, separados por vírgula |
| `DB_STICKY` | com `true`, depois de uma gravação o resto da requisição lê do servidor de escrita |

## COUNT(*) em tabela grande

O MySQL 8 divide um `COUNT(*)` sem `WHERE` em 4 threads. Isso ajuda um relatório solto, mas trava uma API com vários acessos ao mesmo
tempo. Por isso cada conexão nasce com 1. Para um relatório pesado, ligue só ali:

```pascal
var
  Pinned: TTransaction;
begin
  Pinned := Db.Reserve;                                            { a mesma conexão até o Commit }
  Db.Unprepared('SET SESSION innodb_parallel_read_threads=4');
  Total := TSale.Count;
  Db.Unprepared('SET SESSION innodb_parallel_read_threads=1');     { ela volta para o pool, então deixe como estava }
  Pinned.Commit;
end;
```
