# Routing, controllers and middleware

Routes live in `routes/api.pas`. Each one points a URL to a controller method, and middleware runs around it.
A complete example, compiled with the framework, is in `docs/examples/http.pas`.

## Defining routes

`Route.Controller<T>` gives you something to point methods at. Then you register the routes:

```pascal
procedure ApiRoutes;
var
  Orders: TOrderController;
begin
  Orders := Route.Controller<TOrderController>;
  Route.ApiResource('customers', TCustomerController).Only(['index', 'store', 'show']);
  Route.Post<TStoreCustomerRequest, TCustomer>('/customers/{customer}/close', Orders.Close).Name('orders.close').Middleware('role:cashier');
  Route.Prefix('admin').Name('admin.').Middleware(['throttle:api']).Group(AdminRoutes);   { AdminRoutes is a procedure }
end;
```

| To | Write |
|---|---|
| Route to a method | `Orders := Route.Controller<TOrderController>; Route.Get('/orders', Orders.Index)` |
| Use a single-action controller | `Route.Post('/x', TPayController)` (method `Invoke`) |
| Route without a controller | a plain `function(Request: TRequest): TObject`: `Route.Get('/x', Ping)` |
| Receive a form request and a model | `Route.Post<TSellRequest, TProduct>('/products/{product}/sell', Sales.Sell)` |
| Restrict a parameter | `.Where('id', '[0-9]+')`, `.WhereNumber('id')`, `.WhereIn(...)` |
| Group routes | `Route.Prefix('a').Name('a.').Middleware([...]).Group(Routes)`, where `Routes` is a procedure |
| Register a whole CRUD | `Route.ApiResource('photos', TX).Only([...])`, or `.Excluding([...])` to leave actions out |
| Nest a CRUD inside another | controller `TNestedApiController<TParent, TModel, TStore, TUpdate>`, or `.Shallow` with `TApiController` |
| Register a single resource | `Route.ApiSingleton('profile', TX)`, controller `TApiSingletonController<TStore, TUpdate>` |
| Bind parameters to models | `Route.Bind`, `Route.Model`, `.Missing`, `.ScopeBindings`, then read with `Request.Model<TUser>('user')` |
| Generate and sign URLs | `Url.Route('x', ['id', 5])`, `Url.SignedRoute`, `Url.TemporarySignedRoute('x', Now + 1/24, [...])` |

## How routes behave

A few rules explain most surprises:

- `Route.Controller<T>` returns a prototype. It only serves to point to methods. Each request gets a new object, with its
  published properties injected.
- In a `TApiController`, only the methods you override become routes. The `destroy` action is the method `Delete`, and the route
  is still named `x.destroy`.
- Models are bound by name (`{customer}` for `TCustomer`). If the names don't match, they are bound by order, as long as there is
  no ambiguity. If there is, the app fails to start.
- A fixed segment beats a parameter, no matter which one you registered first.
- Duplicate routes, duplicate names and unknown middleware are errors at startup, not at request time.
- A parameter takes the whole segment between slashes, so `/{name}.pdf` is not supported. `.*` only works in the last parameter.

## Middleware

A middleware runs code before and after the controller. Inherit from `TMiddleware` and call `Next`:

```pascal
function TEnsureUserHasRole.Handle(Request: TRequest; Next: TNext): TResponse;
begin
  if Request.Header('X-Role') <> Arg(0) then Abort(403);
  Result := Next(Request).Header('X-Role-Verified', Arg(0));
end;
```

- The arguments given in the route (`role:cashier`) are in `Arg(0)`, `Arg(1)` and so on.
- `Terminate(Request, Response)` runs after the response is sent. For responses over 8 KB, files and streams, it runs right
  before sending.
- If you only act before the controller, use `TBeforeMiddleware`. It's cheaper because it creates no object, but it gets no
  injection either.
- An error in an inner middleware reaches the outer ones as a finished response.

### Registering middleware

Register it in `bootstrap/app.pas`, with `Middleware.Alias`, `Append`, `Prepend`, `Remove`, `Group`, `Api([...])`, `Priority`,
`TrustProxies([...])` and `ThrottleApi`.

If your app runs behind a proxy, set `TRUSTED_PROXIES` in `.env`. The value `*` trusts only whoever connected, so `Request.Ip` is
the last address in `X-Forwarded-For`. With two proxies in a row, list the addresses or ranges of both.

### Built-in middleware

These always run: trusted proxies, CORS, maintenance mode, body size, TrimStrings and ConvertEmptyStringsToNull.

These you add by name:

| Name | What it does |
|---|---|
| `throttle` | limits how many requests a client can make |
| `signed` | rejects URLs that were not signed by `Url.SignedRoute` |
| `cache.headers:public;max_age=60;etag` | sets the cache headers |
| `locale` | picks the locale from `Accept-Language` |
| `request.id` | reuses or creates `X-Request-Id` |
| `security.headers` | adds the security headers |
| `force.json` | treats every request as if it asked for JSON |
| `max.body:1048576` | limits the body size, in bytes |

### Rate limits

`throttle` takes numbers or the name of a limiter:

- `throttle:60,1` allows 60 requests per minute.
- `throttle:10|60,1` allows 10 for guests and 60 for logged-in users.
- `throttle:api` uses a limiter you created with `RateLimiter.Define('api', ApiLimit)`.

### Maintenance mode

`clermont down --with-secret` takes the app offline and generates a secret. To get in anyway, send the secret in the
`X-Maintenance-Secret` header. It is not a cookie.
