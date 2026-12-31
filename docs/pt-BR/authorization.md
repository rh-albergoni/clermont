# Autorização: Gate e policies

A autenticação diz quem é o usuário. A autorização diz o que ele pode fazer. Uma policy reúne as regras de um model, e o Gate responde às perguntas.

## Como escrever uma policy

```bash
./clermont make:policy OrderPolicy --model=Order
```

A unit fica em `app/Policies` e se registra sozinha com `RegisterPolicy(TOrderPolicy)`. O model sai do tipo. Para registrar à mão, use `Gate.Policy(TOrder, TOrderPolicy)`.

```pascal
TOrderPolicy = class(TPolicy<TUser, TOrder>)
public
  procedure Before(User: TUser; const Ability: string; var Access: TAccessResponse); override;
  function View(User: TUser; Order: TOrder): TAccessResponse; override;
  function New(User: TUser): TAccessResponse; override;                     { habilidade 'create' }
  function Update(User: TUser; Order: TOrder): TAccessResponse; override;
  procedure Abilities; override;                                            { as suas }
  function Publish(User: TUser; Order: TOrder): TAccessResponse;
end;

procedure TOrderPolicy.Before(User: TUser; const Ability: string; var Access: TAccessResponse);
begin
  if User.Admin then Access := True;          { sem mexer em Access, segue para o método }
end;

function TOrderPolicy.Update(User: TUser; Order: TOrder): TAccessResponse;
begin
  Result := User.Id = Order.UserId;           { Boolean entra direto }
end;

function TOrderPolicy.View(User: TUser; Order: TOrder): TAccessResponse;
begin
  if User.Id = Order.UserId then Result := Allow else Result := DenyAsNotFound;
end;

procedure TOrderPolicy.Abilities;
begin
  Ability('publish', Publish);
end;
```

- **Métodos:** `ViewAny`, `View`, `New`, `Update`, `Delete`, `Restore`, `ForceDelete`. O que você não sobrescrever é negado.
- **Respostas:** `Allow`, `Deny('reason')`, `DenyWithStatus(402, 'reason')`, `DenyAsNotFound`.
- **Injeção:** o container preenche as propriedades `published` da policy.

## Onde usar

Você pode conferir uma permissão pelo usuário, no controller, na rota ou numa regra de validação. Os métodos do usuário vêm de `Clermont.Auth`. O `Gate` e o `Authorize` do controller vêm de `Clermont.Gate`.

| Para | Use |
| --- | --- |
| Perguntar pelo usuário | `User.Can('update', Order)`, `Cannot`, `CanAny` |
| Conferir uma habilidade sem objeto | `User.Can('create', TOrder)` |
| Conferir uma habilidade com argumentos | `Gate.Allows('move', [Order, 3])`. No método, `Args[1].Int` |
| Perguntar de outras formas | `Gate.Authorize`, `Denies`, `Any`, `None`, `Check`, `Inspect`, `ForUser` |
| Exigir no controller | `Authorize('update', Order)` |
| Exigir na rota | `.Middleware('can:update,order')` ou `.Can('update', 'order')`. Sem objeto, `.Can('create', TOrder)` |
| Exigir em todas as ações | `Route.ApiResource('orders', TOrderController).AuthorizeResource(TOrder)` |
| Definir uma habilidade | `Gate.Define<TUser>('view-report', ViewReport)`, `Gate.Define<TUser, TOrder>('edit', CanEdit)` |
| Rodar código antes e depois de toda consulta | `Gate.Before(Proc)`, `Gate.After(Proc)` |
| Usar como regra de validação | `'can:use,TX'` (o valor chega em `Args[1]`) ou `'can:use'` (em `Args[0]`) |

## Bom saber

- Funções que devolvem `TAccessResponse` usam `Gate.DefineAccess<...>`.
- Um visitante é sempre negado, sem consultar nada. Para deixar passar, com `User = nil`, use `Gate.Define(...).AllowGuests` ou sobrescreva `AllowsGuests` na policy.
- Tipo errado é erro de programação: outro model, outra classe de usuário ou uma classe no lugar do objeto. Gera 500 e nunca libera o acesso.
- O 404 de `DenyAsNotFound` tem a mesma mensagem de um registro que não existe.

## Rotas de recurso

`AuthorizeResource` cobre só as rotas do `ApiResource`. Uma rota extra, como `/orders/{order}/publish`, precisa do seu próprio `Can`.

Num recurso aninhado, ele consulta a policy do filho e nunca a do pai. Acrescente estes dois:

- `.Middleware('can:view,customer')` confere o pai.
- `.Scoped([])` exige que o filho seja daquele pai.
