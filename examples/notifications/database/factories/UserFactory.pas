unit UserFactory;

{$mode delphi}{$H+}

interface

uses
  Clermont.Factory, User;

type
  TUserFactory = class(TFactory<TUser>)
  public
    procedure Definition(Model: TUser); override;
  end;

implementation

procedure TUserFactory.Definition(Model: TUser);
begin
  Model.Name := Faker.Name;
  Model.Email := Faker.Unique.SafeEmail;
end;

end.
