# Container, providers e configuração

O container cria as suas classes e entrega a cada uma o que ela precisa. Você declara de que a classe depende, e isso chega preenchido. Este capítulo trata também dos providers, onde você registra essas escolhas, e dos arquivos de configuração.

## Registre uma dependência

Diga ao container o que criar e por quanto tempo aquilo vive:

```pascal
App.Bind(IPayment, TPixPayment);           { um novo a cada vez }
App.Scoped(TCart);                         { um por requisição, job ou comando }
App.Singleton(TQuote);                     { um para o app inteiro, precisa aguentar várias threads }
Payment := App.Make<IPayment>;
```

Registrar de novo troca a dependência na hora, o que ajuda nos testes.

## Receba uma dependência

Declare uma propriedade `published` cujo tipo seja uma classe ou uma interface. O container preenche:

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

- Funciona em controllers, middlewares, services e comandos, em qualquer profundidade.
- A sua classe herda de `TService`, que é outro nome de `TInjectable`. Outras classes entram por uma função: `App.Bind(TX, CreateX)`.
- O construtor ainda não vê as dependências. Se precisar delas ao iniciar, sobrescreva `Injected`.

## Erros ao subir

O container confere os registros quando o app sobe, então estes enganos aparecem antes da primeira requisição:

- uma dependência circular
- uma interface que ninguém registrou
- um singleton que guarda um objeto que só vive durante uma requisição, mesmo que por uma interface

## Providers

O provider é o lugar onde o app registra os seus serviços. Ele herda de `TServiceProvider` e tem dois métodos, `Register` e `Boot`:

```pascal
procedure TAppServiceProvider.Register;
begin
  if Config('services.carrier.url') = '' then App.Bind(ICarrier, TLocalCarrier)
  else App.Bind(ICarrier, THttpCarrier);
end;
```

Os providers de `app/Providers` entram sozinhos no programa. Para criar um, rode `clermont make:provider`.

## Configuração

Os valores que mudam de uma máquina para outra ficam no `.env`. Os arquivos de `config/*.pas` leem esses valores e dão um nome a cada um:

```pascal
Config.Put('app.name', Env('APP_NAME', 'API'));
```

- **Ler o ambiente:** `Env('X', 'default')`, `EnvInt`, `EnvBool`.
- **Ler a configuração:** `Config('app.name')`, `ConfigInt`, `ConfigBool`, `ConfigList`.
- **Quem ganha:** uma variável de ambiente do sistema ganha do `.env`.
- **Testes:** `APP_ENV=testing` no sistema lê `.env.testing`.
- **Só ao iniciar:** com o servidor no ar, `Config.Put` gera erro.

A unit `Clermont.Providers` leva `config/*.pas` a log, cache, Redis, arquivos, e-mail e banco.
