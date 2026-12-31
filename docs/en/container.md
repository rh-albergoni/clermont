# Container, providers and configuration

The container creates your classes and hands each one what it needs. You declare what a class depends on, and it arrives filled in. This chapter also covers providers, where you register those choices, and the configuration files.

## Register a dependency

Tell the container what to build and how long it lives:

```pascal
App.Bind(IPayment, TPixPayment);           { a new one each time }
App.Scoped(TCart);                         { one per request, job or command }
App.Singleton(TQuote);                     { one for the whole app, must be thread-safe }
Payment := App.Make<IPayment>;
```

Registering again replaces the dependency on the spot, which is handy in tests.

## Receive a dependency

Declare a `published` property whose type is a class or an interface. The container fills it in:

```pascal
  TOrderService = class(TService)
  private
    FPayment: IPayment;
  public
    function Close(Total: Currency): string;
  published
    property Payment: IPayment read FPayment write FPayment;
  end;
```

- It works in controllers, middleware, services and commands, at any depth.
- Your class inherits from `TService`, which is another name for `TInjectable`. Other classes come in through a function: `App.Bind(TX, CreateX)`.
- The constructor does not see the dependencies yet. If you need them at startup, override `Injected`.

## Errors at startup

The container checks the registrations when the app starts, so these mistakes show up before the first request:

- a circular dependency
- an interface nobody registered
- a singleton that holds an object that lives for one request, even through an interface

## Providers

A provider is where the app registers its services. It inherits from `TServiceProvider` and has two methods, `Register` and `Boot`:

```pascal
procedure TAppServiceProvider.Register;
begin
  if Config('services.carrier.url') = '' then App.Bind(ICarrier, TLocalCarrier)
  else App.Bind(ICarrier, THttpCarrier);
end;
```

Providers in `app/Providers` join the program on their own. To create one, run `clermont make:provider`.

## Configuration

Values that change from one machine to another go in `.env`. The files in `config/*.pas` read them and give each one a name:

```pascal
Config.Put('app.name', Env('APP_NAME', 'API'));
```

- **Read the environment:** `Env('X', 'default')`, `EnvInt`, `EnvBool`.
- **Read the configuration:** `Config('app.name')`, `ConfigInt`, `ConfigBool`, `ConfigList`.
- **Who wins:** a system environment variable wins over `.env`.
- **Tests:** `APP_ENV=testing` in the system reads `.env.testing`.
- **Startup only:** once the server is running, `Config.Put` raises an error.

The `Clermont.Providers` unit passes `config/*.pas` on to log, cache, Redis, files, email and database.
