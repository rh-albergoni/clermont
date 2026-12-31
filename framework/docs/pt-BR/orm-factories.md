# Factories e Faker

Uma factory monta models com dados que parecem reais, para os seus testes e seeders. Você descreve os valores padrão uma vez e muda só o que importa em cada caso.

## Como escrever uma factory

Defina os valores padrão em `Definition`. Crie um método para cada estado que você usa bastante, como o `Suspended` daqui:

```pascal
type
  TCustomerFactory = class(TFactory<TCustomer>)
  protected
    procedure Suspend(Model: TCustomer);
  public
    procedure Definition(Model: TCustomer); override;
    function Suspended: TCustomerFactory;
  end;

  TOrderFactory = class(TFactory<TOrder>)
  public
    procedure Definition(Model: TOrder); override;
  end;

procedure TCustomerFactory.Definition(Model: TCustomer);
begin
  Model.Name := Faker.Name;
  Model.Email := Faker.Unique.SafeEmail;
  Model.Cnpj := Faker.AlphanumericCnpj;
  Model.Active := True;
end;

procedure TCustomerFactory.Suspend(Model: TCustomer);
begin
  Model.Active := False;
end;

function TCustomerFactory.Suspended: TCustomerFactory;
begin
  State(Suspend);
  Result := Self;
end;

procedure TOrderFactory.Definition(Model: TOrder);
begin
  { cria o cliente só se ninguém deu um: ForModel, Has, Create(['customer_id', 5])... }
  Model.CustomerId := ParentId(TCustomerFactory);
  Model.Total := Faker.Price(10, 500);
end;
```

## Como usar uma factory

Comece com `.New` e termine com `Create`, que grava o model:

```pascal
Customer := TCustomerFactory.New.Create(['name', 'Anna']);
List := TCustomerFactory.New.Suspended.Count(3).Create;                { TCollection<TCustomer> }
Customer := TCustomerFactory.New.Has(TOrderFactory.New.Count(2)).Create;
Orders := TOrderFactory.New.Count(3).ForModel(Customer).Create;
```

| Para | Use |
| --- | --- |
| Criar vários | `TUserFactory.New.Count(3).Create` |
| Mudar atributos | `.State(['x', 1])` / `.State(AMethod)` |
| Definir atributos a partir do dono | `.StateWithParent(Method)`, com `(Model: T; Parent: TObject)` |
| Alternar valores | `.Sequence('a', [1, 2])` ou `.Sequence(Method)`, com `(Model: T; Index: Integer)` |
| Definir o dono | `.ForModel(User, 'author')` |
| Criar o dono junto | `Model.UserId := ParentId(TUserFactory)` |
| Configurar a factory | `procedure Configure; override` |
| Fazer mais | `HasAttached`, `Recycle`, `Trashed`, `AfterMaking`, `AfterCreating`, `Raw`, `CreateQuietly` |

- Chame os seus estados antes de `Count`. Depois dele, o tipo é a lista.
- Os métodos alteram a própria factory, então comece cada uso com `.New`.

## Faker

O Faker gera os dados falsos. Dentro da factory, chame `Faker`. Em qualquer outro lugar, use `Fake`, que vem em inglês dos EUA (en_US), ou `Fake('pt_BR')` para dados brasileiros. O padrão muda em `APP_FAKER_LOCALE`. Pode ser usado em várias threads.

- `Fake.Unique.X` nunca repete um valor, e `Fake.Unique(True)` recomeça.
- `Fake.Optional(0.7).X` às vezes devolve `''` ou 0.
- `Fake.Seed(1234)` repete a mesma sequência.

Estes são os métodos que você mais vai usar. A lista completa está em `framework/src/clermont.faker.pas`.

- Pessoas e contato: `Name`, `SafeEmail`, `PhoneNumber`, `Company`
- Endereços: `Address`, `City`, `StateAbbr`, `Postcode`, `Cep`
- Texto: `Sentence`, `Paragraph`, `Text(200)`
- Números e datas: `NumberBetween(1, 9)`, `RandomFloat`, `Price`, `Boolean(30)`, `DateTimeBetween`
- Diversos: `RandomElement([...])`, `Uuid`, `HexColor`, `Numerify('###')`
- Documentos brasileiros com dígitos válidos: `Cpf`, `Cnpj`, `AlphanumericCnpj` (passe `False` para tirar a máscara)
