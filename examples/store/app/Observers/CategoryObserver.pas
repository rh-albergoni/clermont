unit CategoryObserver;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Category;

type
  TCategoryObserver = class(TObserver<TCategory>)
  public
    procedure Saving(Model: TCategory); override;
    procedure Saved(Model: TCategory); override;
    procedure Deleted(Model: TCategory); override;
  end;

implementation

uses
  Clermont.Support, CategoryRepository;

procedure TCategoryObserver.Saving(Model: TCategory);
begin
  if Model.IsDirty('name') then Model.Slug := Str.Slug(Model.Name);
end;

procedure TCategoryObserver.Saved(Model: TCategory);
begin
  TCategoryRepository.Forget;
end;

procedure TCategoryObserver.Deleted(Model: TCategory);
begin
  TCategoryRepository.Forget;
end;

end.
