# Requests, responses and errors

Every controller method receives a request and returns an object. The framework turns that object into the response.
To see it all working together, from an empty project to an API, read [Your first CRUD](first-crud.md).

## Requests

`Request` gives you the body, the query string, the route, the headers and the files:

| To | Write |
|---|---|
| Read a field | `Request.Input('items.0.name', 'x')` |
| Read it with its type | `Str Integer Float Money Boolean Date Collect` |
| Filter and check fields | `Only Excluding Has Filled Merge(['a', 1])` |
| Read the query string, route and headers | `Query Route Header BearerToken Ip` |
| Read an uploaded file | `GetFile('photo')`, `HasFile` |
| Get the logged-in user | `Request.User` |
| Validate | `Request.Validate(['name', 'required'])` returns the validated data |
| Fill an object | `Data := Request.Bind<TData>` fills the published properties |

## Responses

Return whatever you have. The type decides the response:

| You return | The client gets |
|---|---|
| a `TResponse` | that response, untouched |
| `nil` | 204 |
| a model | JSON, with status 201 if it was just created |
| a `TResponsable` | the result of `ToResponse` |
| anything else | JSON with status 200 |

When you need more control, build the response yourself:

| To | Write |
|---|---|
| Send JSON | `Response.Json(['a', 1], 201)` |
| Send something else | `NoContent Header Cookie Download Inline Redirect` |
| Stop with an error | `Abort AbortIf AbortUnless` |

`Obj(['a', 1])` and `ListOf([1, 2])` build JSON. For dates use `Carbon.Now`, which follows the app time zone, and not `Now`.

`Response.Stream(Content, ContentType)` is a special case: the server reads and frees the stream on another thread. Never give it
something that depends on the request.

## Reading a TJson

`Request.Validated`, `All`, `Only`, `Db.Table(...).Get` and the HTTP client responses are all `TJson`:

```pascal
for Item in Request.Validated.Get('items') do      { list or object, nothing if the key was not sent }
  Total := Total + Item.Get('quantity').AsInt;
Name := Data.Get('customer.name').AsString;        { Get returns nil if there is none. Item.Key is the field name }
```

You also have `AsBool`, `TryFloat`, `Count` and `Data[0]`. For money coming from the request, use `Request.Money('price')`.

## Form requests

A form request keeps the validation out of the controller. Create one with `clermont make:request StoreCustomerRequest`.
It inherits from `TFormRequest`, so everything in `Request` works inside it:

| To | Write |
|---|---|
| Set permission, rules and texts | `Authorize`, `Rules`, `Messages`, `Attributes` |
| Act before and after validation | `PrepareForValidation`, `PassedValidation`, `After(Validator)` |
| Read the validated data | `Request.Validated` (a `TJson` you can pass straight to `TCustomer.New`), `Request.Safe` |
| Require a unique value, ignoring the current record | `Rule.Unique('customers', 'email').Ignore(RouteInt('customer'))` |

The request type goes in the route (`Route.Post<TSellRequest>(...)`) or in `TApiController<TModel, TStore, TUpdate>`.

`Index` in a `TApiController` always receives a plain `TRequest`. To validate the filters of a list, give the method another name
and register `Route.Get<TFindRequest>('/products', Products.Find)`.

## Input rules worth knowing

- Broken JSON, invalid UTF-8 or a body that is neither an object nor a list returns 400.
- `Integer('x')` with text that is not a number returns 422. A `null` value uses the default you gave.
- If a key is repeated in the JSON, the last one wins. `Merge` works the same way.
- A date with a time zone is converted to the app time zone (`app.timezone`).

## Errors

Errors go out as `{"message": ...}`, in the app locale. The texts are the `http.*` keys in `lang/`. Run `clermont lang:publish` to
get a copy you can edit.

With `APP_DEBUG=true` the response also has `exception`, `file`, `line` and `trace`. File and line only show up in the dev and
debug build modes.

You change how errors are handled in `bootstrap/app.pas`:

| To | Write |
|---|---|
| Build the response for an error class | `Exceptions.Render(EMyError, Func)` |
| Handle the logging of an error class | `Exceptions.Report(EMyError, Func)`, where returning False keeps it out of the log |
| Never log some classes | `Exceptions.DontReport([...])` |

Inside your code, `Report(E)` logs the error and moves on.
