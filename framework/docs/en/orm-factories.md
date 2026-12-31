# Factories and Faker

A factory builds models filled with believable data, for your tests and seeders. You describe the defaults once and change only what matters in each case.

## Writing a factory

Set the default values in `Definition`. Add a method for each state you use often, like `Suspended` here:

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
  { creates the customer only if nobody gave one: ForModel, Has, Create(['customer_id', 5])... }
  Model.CustomerId := ParentId(TCustomerFactory);
  Model.Total := Faker.Price(10, 500);
end;
```

## Using a factory

Start with `.New` and finish with `Create`, which saves the model:

```pascal
Customer := TCustomerFactory.New.Create(['name', 'Anna']);
List := TCustomerFactory.New.Suspended.Count(3).Create;                { TCollection<TCustomer> }
Customer := TCustomerFactory.New.Has(TOrderFactory.New.Count(2)).Create;
Orders := TOrderFactory.New.Count(3).ForModel(Customer).Create;
```

| To | Use |
| --- | --- |
| Create several | `TUserFactory.New.Count(3).Create` |
| Change attributes | `.State(['x', 1])` / `.State(AMethod)` |
| Set attributes based on the owner | `.StateWithParent(Method)`, with `(Model: T; Parent: TObject)` |
| Alternate values | `.Sequence('a', [1, 2])` or `.Sequence(Method)`, with `(Model: T; Index: Integer)` |
| Set the owner | `.ForModel(User, 'author')` |
| Create the owner along with it | `Model.UserId := ParentId(TUserFactory)` |
| Set up the factory | `procedure Configure; override` |
| Do more | `HasAttached`, `Recycle`, `Trashed`, `AfterMaking`, `AfterCreating`, `Raw`, `CreateQuietly` |

- Call your own states before `Count`. After it, the type is the list.
- The methods change the factory itself, so start each use with `.New`.

## Faker

Faker generates the fake data. Inside a factory, call `Faker`. Anywhere else, use `Fake`, which is in US English (en_US), or `Fake('pt_BR')` for Brazilian data. Change the default with `APP_FAKER_LOCALE`. You can use it from several threads.

- `Fake.Unique.X` never repeats a value, and `Fake.Unique(True)` starts over.
- `Fake.Optional(0.7).X` sometimes returns `''` or 0.
- `Fake.Seed(1234)` repeats the same sequence.

These are the methods you'll use most. The full list is in `framework/src/clermont.faker.pas`.

- People and contact: `Name`, `SafeEmail`, `PhoneNumber`, `Company`
- Addresses: `Address`, `City`, `StateAbbr`, `Postcode`, `Cep`
- Text: `Sentence`, `Paragraph`, `Text(200)`
- Numbers and dates: `NumberBetween(1, 9)`, `RandomFloat`, `Price`, `Boolean(30)`, `DateTimeBetween`
- Miscellaneous: `RandomElement([...])`, `Uuid`, `HexColor`, `Numerify('###')`
- Brazilian documents with valid check digits: `Cpf`, `Cnpj`, `AlphanumericCnpj` (pass `False` to drop the mask)
