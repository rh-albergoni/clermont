unit UserFactory;

{$mode delphi}{$H+}

interface

uses
  Clermont.Factory, User;

type
  TUserFactory = class(TFactory<TUser>)
  protected
    procedure BecomeAdmin(Model: TUser);
  public
    procedure Definition(Model: TUser); override;
    function Admin: TUserFactory;
  end;

implementation

procedure TUserFactory.Definition(Model: TUser);
begin
  Model.Name := Faker.Name;
  Model.Email := Faker.Unique.SafeEmail;
  Model.Password := 'store-password';   { the model's hashed cast creates the hash }
end;

procedure TUserFactory.BecomeAdmin(Model: TUser);
begin
  Model.Admin := True;
end;

function TUserFactory.Admin: TUserFactory;
begin
  State(BecomeAdmin);
  Result := Self;
end;

end.
