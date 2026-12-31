unit CategoryFactory;

{$mode delphi}{$H+}

interface

uses
  Clermont.Factory, Category;

type
  TCategoryFactory = class(TFactory<TCategory>)
  public
    procedure Definition(Model: TCategory); override;
  end;

implementation

uses
  Clermont.Support;

procedure TCategoryFactory.Definition(Model: TCategory);
begin
  Model.Name := 'Category ' + Faker.Unique.Numerify('#####');
  Model.Slug := Str.Slug(Model.Name);
end;

end.
