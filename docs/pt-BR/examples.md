# Exemplos

A pasta `examples` tem sete apps pequenos, prontos para ler, rodar e copiar. Cada um é um projeto completo, com os próprios testes. Assim você vê o recurso funcionando, e não só um pedaço dele.

## Por onde começar

Comece pelo `hello`, para ver como as peças se encaixam. Depois vá direto ao que mais parece com o que você precisa.

| Exemplo | O que mostra |
|---|---|
| [`hello`](../../examples/hello/README.md) | uma rota que responde em JSON, sem banco |
| [`auth`](../../examples/auth/README.md) | cadastro, login, tokens e uma rota protegida |
| [`blog`](../../examples/blog/README.md) | posts, comentários e tags: relações, busca, paginação e quem pode mudar o quê |
| [`queues`](../../examples/queues/README.md) | um job, novas tentativas, uma falha e uma tarefa agendada |
| [`notifications`](../../examples/notifications/README.md) | um e-mail de boas-vindas e uma notificação no banco, enviados pela fila |
| [`uploads`](../../examples/uploads/README.md) | validação de arquivo, download e um link que expira |
| [`store`](../../examples/store/README.md) | tudo junto: login, catálogo, pedidos, estoque, filas e testes |

## Rode qualquer um

Com Docker, rode `docker compose up -d --wait` e `docker compose exec app bash` na pasta raiz. Os bancos já existem, então pule a linha do `nano`.

Sem Docker, instale antes o Free Pascal, o mORMot 2 e o MySQL, e defina `MORMOT`. O `hello` não precisa do MySQL. A [Instalação](installation.md) mostra os dois jeitos.

```bash
cd examples/blog
cp .env.example .env
nano .env                       # DB_DATABASE, DB_USERNAME e DB_PASSWORD de um banco vazio
./clermont key:generate
./clermont migrate --seed
./clermont serve --watch         # http://127.0.0.1:8000
```

O `--seed` põe os dados de demonstração do `blog` e da `store`. Os outros exemplos começam vazios, então neles rode só `./clermont migrate`.

- O `requests.http` tem todas as requisições prontas, para a extensão REST Client do VS Code ou uma IDE da JetBrains.
- `queues`, `notifications` e `store` precisam do worker em outro terminal: `./clermont queue:work`.
- `./clermont route:list` lista as rotas.

O exemplo acha o framework sozinho em `../..`. Se você copiar o exemplo para outro lugar, defina `CLERMONT_HOME` ou crie o atalho `vendor/clermont`.

## Rode os testes

Cada exemplo tem um banco de testes próprio, definido no `.env.testing`. As tabelas dele são apagadas a cada execução.

```bash
DB_USERNAME=... DB_PASSWORD=... ./clermont test
```

## Loja

A loja é o exemplo completo: um pequeno comércio com login por token, clientes, produtos com foto e pedidos que dão baixa no estoque. Use esta tabela como índice quando quiser ver como algo é feito.

| Para ver | Abra |
|---|---|
| Rotas públicas, com token, com policy ou com limite | `routes/api.pas` |
| Um controller que só recebe e responde | `app/Http/Controllers/CustomerController.pas` |
| Um form request, regras brasileiras, `unique` que ignora a própria linha | `app/Http/Requests/UpdateCustomerRequest.pas` |
| Busca com filtros e paginação | `app/Http/Requests/SearchProductRequest.pas` e `app/Repositories/ProductRepository.pas` |
| Uma transação, a trava de estoque e uma regra de negócio | `app/Services/OrderService.pas` |
| Muitos-para-muitos, soft delete e escopos | `app/Models/Product.pas` |
| Dois models que se citam | `app/Models/Category.pas` e `app/Models/Product.pas` |
| JSON de saída com campos condicionais | `app/Http/Resources/` |
| Quem pode o quê | `app/Policies/OrderPolicy.pas` |
| Um evento depois do commit e um listener na fila | `app/Events/OrderCreated.pas` e `app/Listeners/SendOrderConfirmation.pas` |
| E-mail | `app/Mail/OrderConfirmed.pas` |
| Um job que tenta de novo, com interface trocável | `app/Jobs/RequestPickup.pas` e `app/Services/CarrierService.pas` |
| Um cache que se limpa sozinho | `app/Repositories/CategoryRepository.pas` e `app/Observers/CategoryObserver.pas` |
| Envio e entrega de arquivo | `app/Http/Controllers/ProductPhotoController.pas` |
| Um erro próprio (409) | `app/Exceptions/InsufficientStockException.pas` e `bootstrap/app.pas` |
| Limites de requisição, Gate e ligação de interfaces | `app/Providers/AppServiceProvider.pas` |
| Comandos e agendador | `app/Console/Commands/` e `routes/console.pas` |
| As mensagens do app | `lang/` |
| Dados de teste | `database/factories/` e `database/seeders/` |

### Nunca venda mais do que tem

`TOrderService.Place` abre uma transação e lê os produtos com `SELECT ... FOR UPDATE`. Uma segunda venda do mesmo produto espera a primeira terminar e só então lê o estoque novo.

As travas são pedidas sempre na ordem do id. Assim, dois pedidos com os mesmos produtos não travam um ao outro. A coluna sem sinal no banco é a última barreira.

### Tente de novo quando um serviço falha

Pagar um pedido põe `TRequestPickup` na fila. Com `CARRIER_URL` vazio, a transportadora é de mentira e sempre funciona.

Para ver as novas tentativas, aponte `CARRIER_URL` para um endereço que não responde. Depois acompanhe `queue:work` e `queue:failed`.
