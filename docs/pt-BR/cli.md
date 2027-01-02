# Linha de comando

O `./clermont` é a ferramenta que você usa o dia todo. Ele cria arquivos, roda migrations, sobe o servidor, roda os testes e gera o executável de produção.

## Crie um projeto

```bash
clermont new store               # roda no Docker, com SQLite
clermont new store --mysql       # com um MySQL só para ele
clermont update                  # baixa a versão mais nova do framework
```

A [Instalação](installation.md) mostra como ter o comando `clermont`, e como trabalhar sem Docker. Para o caminho todo, até uma API com banco, siga o [Primeiro CRUD](first-crud.md).

Dentro de um projeto, `clermont` e `./clermont` são a mesma coisa. Com Docker, cada comando roda em um contêiner que é removido no fim. Uma variável definida no terminal é repassada quando o nome dela está no `.env.example`, como em `APP_ENV=testing ./clermont migrate`.

O projeto segue a última versão que você baixou. Para ficar em uma só, troque `latest` pelo número dela no arquivo `clermont` do projeto.

## Comandos do dia a dia

Rode dentro da pasta do projeto:

```text
./clermont serve --watch       recompila e reinicia quando algo muda, inclusive .env e lang/
./clermont route:list          --json --path= --name= --method= -v
./clermont make:controller CustomerController --model=Customer --requests
./clermont test                compila o app com tests/ e roda os testes
./clermont build --release     build/release/app, para produção: ./app serve
./clermont build --debug       acusa vazamento de memória e objeto usado em outra thread
./clermont list                todos os comandos
```

Se o seu código não compilar com o `serve --watch` rodando, a versão anterior continua no ar.

## O que roda onde

Alguns comandos rodam na própria ferramenta, sem compilar o app: `make:*`, `install:api`, `build`, `down`, `up`, `env`, `key:generate`, `lang:publish` e `stub:publish`.

Todo o resto precisa do seu app. A ferramenta compila, só se algo mudou, e repassa o comando. O código de saída que você recebe é o do app.

`APP_ENV=production` usa o modo release.

## Geradores

O `make:model` é o que você mais vai usar. Com `-a` ele cria também tudo o que fica em volta do model.

| Para quê | Geradores |
|---|---|
| HTTP | `controller`, `request`, `resource`, `middleware`, `policy`, `rule` |
| Banco | `model`, `migration`, `factory`, `seeder`, `observer` |
| Código do negócio | `service`, `repository`, `provider`, `exception`, `command` |
| Segundo plano | `job`, `event`, `listener`, `mail`, `notification` |
| Testes | `test` |

Ponha `make:` antes do nome, como em `make:service`. Tanto `service` quanto `repository` criam uma classe `TService`, pronta para receber injeção, em `app/Services` ou `app/Repositories`.

## Seu próprio comando

```bash
./clermont make:command SendEmails --command=mail:send
```

A assinatura declara os argumentos e as opções:

```pascal
function TSendEmails.Signature: string;
begin
  Result := 'mail:send {user} {ids?*} {--F|queue=default : Queue name}';
end;
```

Para rodar um comando de dentro do app, use `Cli.Call('mail:send', ['1'])`.

## Units que entram sozinhas

Você não precisa citar cada unit no programa. As destas pastas entram sozinhas:

- `config`
- `app/Providers`, `app/Policies` e `app/Console/Commands`
- `app/Events`, `app/Listeners`, `app/Jobs` e `app/Notifications`
- `database/migrations`, `database/seeders` e `database/factories`

O nome da unit é único no projeto inteiro, mesmo em pastas diferentes.

## Publicação

Leve para o servidor `build/release/app`, o `.env` e as pastas `lang/` e `storage/`.

Sem `lang/`, as mensagens do seu app saem como a chave, por exemplo `store.no_photo`. As do framework já estão no executável.

## Adicione um gerador ao framework

Esta parte é para quem mexe no próprio Clermont.

1. Crie `stubs/NAME.stub`, com os marcadores `{{ unit }}` e `{{ class }}`.
2. Escreva uma classe como as de `cli/tool.make.http.pas`.
3. Coloque a unit dela no `uses` de `cli/tool.pas`.

Se criar uma pasta nova com units que se registram sozinhas, adicione uma linha em `AutoloadFolders`, no arquivo `cli/tool.project.pas`.
