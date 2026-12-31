# Paginação

A paginação divide uma lista longa em páginas e monta o JSON de que a sua API precisa. A unit é `Clermont.Pagination`. A página, o cursor e a
URL vêm da requisição, desde que `Clermont.Database` esteja no programa.

## Paginando uma consulta

São três tipos: com o total, sem o total e por cursor.

```pascal
Json := ObjectToJson(TCustomer.OrderBy('name').Paginate(2));               { current_page, data, total, links... }
Json := ObjectToJson(TCustomer.OrderBy('name').SimplePaginate(2));         { sem o total }
Json := ObjectToJson(Db.Table('x_customers').OrderBy('id').CursorPaginate(2)); { next_cursor, prev_cursor }
Json := TCustomerResource.Collection(TCustomer.Include('orders').Paginate(2).WithQueryString).ToJson; { data, links, meta }
```

| Para | Escreva |
| --- | --- |
| Paginar | `Paginate(15)`, `SimplePaginate`, `CursorPaginate`, em `Db.Table`, em models e em relações |
| Definir a página e o nome do parâmetro | `Paginate(15, 3, 'page_number')` |
| Ajustar os links | `WithQueryString`, `Appends`, `Fragment`, `WithPath`, `OnEachSide` |
| Ler o resultado | `Items` (tipado), `Total`, `LastPage`, `HasMorePages` |

## O formato do JSON

- Devolvida direto pelo controller, a página sai no formato plano.
- Dentro de um resource, ela tem `data`, `links` e `meta`.
- Os rótulos dos links são `pagination.previous` e `pagination.next`, do idioma atual.

## Paginação por cursor

O cursor marca onde a última página terminou, então a consulta não precisa pular linhas. Algumas regras valem aqui:

- Sem `OrderBy`, `CursorPaginate` ordena pela chave primária.
- Com `OrderBy`, use colunas sem NULL e termine por uma que nunca se repete (`.OrderBy('name').OrderBy('id')`). Senão, linhas
  empatadas podem se perder entre uma página e outra.
- Um cursor ilegível, ou que veio de outra consulta, vale como primeira página.
- Um cursor com valor impossível (nulo, objeto ou número que não cabe) devolve 422.
