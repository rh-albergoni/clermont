# Scope: a backend for REST APIs

Clermont answers JSON. Pages live in another project (Vue, Angular, React or any other) that calls this API.

## Never add

- Template engines, server-rendered pages, HTML components or form helpers
- Sessions, cookie login, CSRF tokens, flash messages or "remember me". Login uses tokens or JWT
- Asset bundling (Vite and the like), CSS, or JavaScript for pages

HTML is fine in two places: the body of an email and the documentation site in `docs/`.

If a request seems to need a page, build the API endpoint and leave the page to the frontend. Only change this scope when the owner of the project asks for it.

## What Pascal does not allow

Free Pascal 3.2.2 has no anonymous functions, no dynamic proxies and no method information at run time. Do not imitate them with hacks. Use what the project already does:

| Instead of | Use |
|---|---|
| A closure in a query | `WhereGroup`/`EndGroup`, `When(Condition)`, or a query passed as an argument |
| A closure in a queue, batch or chain | a job, or a function registered with `Bus.BatchCallback` |
| A closure in a route or a test | a method of the controller or of the test |
| Mocking a facade | the `Fake` versions, or a fake class with `Mock<T>` |
| A magic method (`hasPosts`) | the explicit call: `Has(TPostFactory.New)` |
| Finding classes at run time | registering them in `initialization` |

## When something is left out

Add it to `docs/en/limits.md` and `docs/pt-BR/limits.md`, with the reason and what to use instead.
