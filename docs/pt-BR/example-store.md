# Loja de exemplo

A pasta `examples/store` é a API completa de uma pequena loja. Tem login por token, clientes, categorias, produtos com foto e pedidos que dão baixa no estoque. O código é curto de propósito, para você ler e copiar.

## Rode

Instale antes o Free Pascal, o mORMot 2 e o MySQL, e defina `MORMOT`. A [Instalação](installation.md) mostra o passo a passo.

O exemplo acha o framework sozinho em `../..`. Se você copiar o exemplo para outro lugar, defina `CLERMONT_HOME` ou crie o atalho `vendor/clermont`.

```bash
cd examples/store
cp .env.example .env
nano .env                       # DB_DATABASE, DB_USERNAME e DB_PASSWORD de um banco vazio
./clermont key:generate
./clermont migrate --seed
./clermont serve --watch         # http://127.0.0.1:8000
```

Rode a fila e o agendador em outros dois terminais:

```bash
./clermont queue:work --queue=emails,default
./clermont schedule:work         # em produção, uma linha no cron com schedule:run
```

O seeder cria duas contas, as duas com a senha `store-password`:

| Conta | O que pode fazer |
|---|---|
| `admin@store.test` | mexe no catálogo e vê tudo |
| `seller@store.test` | vê só os próprios pedidos |

Essas contas são para desenvolvimento. Não leve para produção.

## Use

A busca de produtos é pública:

```bash
URL=http://127.0.0.1:8000/api
JSON='Content-Type: application/json'

curl "$URL/products?search=mug&price_max=300&available=1&sort=-price&per_page=5"
```

Para o resto, entre e guarde o token:

```bash
curl $URL/login -H "$JSON" -d '{"email":"admin@store.test","password":"store-password"}'
TOKEN='cole o token aqui'
AUTH="Authorization: Bearer $TOKEN"
```

Crie um cliente e um produto:

```bash
curl $URL/customers -H "$AUTH" -H "$JSON" \
  -d '{"name":"John Miller","email":"john@example.com","document":"529.982.247-25","uf":"SP"}'

curl $URL/products -H "$AUTH" -H "$JSON" \
  -d '{"name":"Blue vase","sku":"VASE-1","price":19.90,"stock":10,"categories":[1]}'
```

O cliente tem campos brasileiros, como exemplo de regras próprias de um país. `document` aceita CPF ou CNPJ, de pessoa ou de empresa, e `uf` é o estado.

Envie uma foto e baixe de volta:

```bash
curl $URL/products/1/photo -H "$AUTH" -F photo=@vase.png
curl $URL/products/1/photo -o photo.png
```

Venda, depois pague um pedido e cancele outro:

```bash
curl $URL/orders -H "$AUTH" -H "$JSON" \
  -d '{"customer_id":1,"items":[{"product_id":1,"quantity":1}]}'
curl -X POST $URL/orders/1/pay -H "$AUTH"
curl -X POST $URL/orders/2/cancel -H "$AUTH"
```

Vender além do estoque responde 409:

```json
{"message": "Not enough stock of Blue vase. Available: 10.", "error": "insufficient_stock", "product_id": 42, "requested": 11, "available": 10}
```

Todas as rotas estão em `examples/store/requests.http`, prontas para a extensão REST Client do VS Code ou uma IDE da JetBrains. Você também pode listar com `./clermont route:list`.

## Onde está cada coisa

Use esta tabela como índice quando quiser ver como algo é feito.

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

## Duas ideias que vale copiar

### Nunca venda mais do que tem

`TOrderService.Place` abre uma transação e lê os produtos com `SELECT ... FOR UPDATE`. Uma segunda venda do mesmo produto espera a primeira terminar e só então lê o estoque novo.

As travas são pedidas sempre na ordem do id. Assim, dois pedidos com os mesmos produtos não travam um ao outro. A coluna sem sinal no banco é a última barreira.

### Tente de novo quando um serviço falha

Pagar um pedido põe `TRequestPickup` na fila. Com `CARRIER_URL` vazio, a transportadora é de mentira e sempre funciona.

Para ver as novas tentativas, aponte `CARRIER_URL` para um endereço que não responde. Depois acompanhe `queue:work` e `queue:failed`.

## Rode os testes

```bash
DB_USERNAME=store DB_PASSWORD=... ./clermont test          # banco store_test, que tem as tabelas APAGADAS
./clermont test --filter=OrderTest
./clermont test --leaks                                    # reprova um teste que vaza memória
```

O banco está definido no `.env.testing`, que vai para o git. É por isso que a senha vem de fora.

## Publique

```bash
./clermont build --release
```

Leve para o servidor `build/release/app`, o `.env` e as pastas `lang/` e `storage/`. No `.env`, defina `APP_ENV=production` e `APP_DEBUG=false`.

No servidor:

```bash
./app migrate --force
./app serve
./app queue:work --queue=emails,default
./app schedule:run               # a cada minuto, pelo cron
```

Ponha o nginx na frente, com HTTPS.
