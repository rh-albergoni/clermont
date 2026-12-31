unit CategoryFactory;

{$mode delphi}{$H+}

interface

uses
  Fw.Factory, Category;

type
  TCategoryFactory = class(TFactory<TCategory>)
  public
    procedure Definition(Model: TCategory); override;
  end;

implementation

uses
  Fw.Support;

procedure TCategoryFactory.Definition(Model: TCategory);
begin
  Model.Name := 'Category ' + Faker.Unique.Numerify('#####');
  Model.Slug := Str.Slug(Model.Name);
end;

end.
