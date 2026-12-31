# HTTP client

Use the client to call other APIs from your app. The unit is `Clermont.HttpClient`.

## Send a request

`Http` creates a new request each time you use it, and it needs a scope:

```pascal
Id := Http.WithToken(Token).AcceptJson.Timeout(5).Retry(3, 100, OnlyFive)
  .Post('https://api.example.com/users', ['name', 'Anna']).Throw.Value('user.id');
```

`OnlyFive` is a function of yours that decides whether to try again.

### Several at the same time

A pool sends many requests at once. Here, at most 5 at a time:

```pascal
Pool := Http.Pool;
Pool.Add.Get('https://api.example.com/1');
Pool.Add('two').Get('https://api.example.com/2');
Pool.Send(5);
if Pool[0].Ok and Pool.Named('two').Ok then ...
```

### Request and response methods

To build the request:

- **Headers and login**: `WithHeaders`, `WithToken`, `WithBasicAuth`, `Accept`, `AcceptJson`
- **Body**: `AsForm`, `AsJson`, `Attach`, `WithBody`
- **Time and retries**: `Timeout`, `ConnectTimeout`, `Retry`
- **URL**: `BaseUrl`, `WithQueryParameters`, `WithUrlParameters`
- **Connection**: `WithoutVerifying`, `WithoutRedirecting`, `WithOptions(['verify', CA, 'proxy', Proxy, 'max_body', Bytes])`

To read the response:

- **Content**: `Status`, `Body`, `Json`, `Json('a.0.b')`, `Value('a.b')`, `Header`
- **Result**: `Ok`, `Successful`, `Failed`, `ClientError`, `ServerError`
- **Errors**: `Throw`, `ThrowIf`

## Errors and limits

- A 4xx or 5xx raises `EHttpRequest` only with `Throw`, or when `Retry` runs out of attempts. No response at all raises `EHttpConnection`.
- `Timeout` (30 s) covers the whole response, even if the server sends one byte at a time.
- Headers can be up to 1 MB and the response up to 64 MB. Change the second limit with `WithOptions(['max_body', Bytes])`. 0 removes it.
- Connections stay open for 20 s so they can be reused.

## Security

- TLS is always checked, both the certificate and the name, unless you call `WithoutVerifying`.
- On a redirect to another server, `Authorization` and `Cookie` aren't sent. The client never goes from https to http.
- If the URL comes from a user, check the destination first. The client can reach your internal network.

## Test without the network

Fake the responses, then check what was sent:

- `Http.Fake('api.x/*', '{"a":1}')` answers the URLs that match. `Http.Fake` alone answers everything with 200.
- `Http.FakeSequence('x/*').Push(...).PushStatus(500)` gives a different answer each time.
- `Http.PreventStrayRequests` raises an error on any request without a fake response.
- `Http.AssertSent(...)`, `AssertNotSent`, `AssertSentCount` and `Http.Recorded(0)` check the requests.
- `Http.StopFaking` goes back to normal.
