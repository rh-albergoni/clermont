# Pagination

Pagination splits a long list into pages and builds the JSON your API needs. The unit is `Clermont.Pagination`. The page, the cursor and
the URL come from the request, as long as `Clermont.Database` is in the program.

## Paginating a query

There are three kinds: with a total, without a total, and by cursor.

```pascal
Json := ObjectToJson(TCustomer.OrderBy('name').Paginate(2));               { current_page, data, total, links... }
Json := ObjectToJson(TCustomer.OrderBy('name').SimplePaginate(2));         { without the total }
Json := ObjectToJson(Db.Table('x_customers').OrderBy('id').CursorPaginate(2)); { next_cursor, prev_cursor }
Json := TCustomerResource.Collection(TCustomer.Include('orders').Paginate(2).WithQueryString).ToJson; { data, links, meta }
```

| To | Write |
| --- | --- |
| Paginate | `Paginate(15)`, `SimplePaginate`, `CursorPaginate`, on `Db.Table`, models and relationships |
| Set the page and the parameter name | `Paginate(15, 3, 'page_number')` |
| Adjust the links | `WithQueryString`, `Appends`, `Fragment`, `WithPath`, `OnEachSide` |
| Read the result | `Items` (typed), `Total`, `LastPage`, `HasMorePages` |

## The JSON format

- Returned straight from the controller, a page uses the flat format.
- Inside a resource, it has `data`, `links` and `meta`.
- The labels of the links are `pagination.previous` and `pagination.next`, from the current locale.

## Cursor pagination

A cursor marks where the last page ended, so the query doesn't have to skip rows. A few rules apply:

- Without an `OrderBy`, `CursorPaginate` sorts by the primary key.
- With an `OrderBy`, use columns without NULL and end with one that never repeats (`.OrderBy('name').OrderBy('id')`). Otherwise tied
  rows can get lost between pages.
- A cursor that can't be read, or that came from another query, counts as the first page.
- A cursor with an impossible value (null, an object or a number that doesn't fit) returns 422.
