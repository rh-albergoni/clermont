unit CategoryRepository;

{$mode delphi}{$H+}

interface

uses
  Clermont.Container, Clermont.Json, Clermont.Cache;

type
  TCategoryRepository = class(TService)
  private
    function Build: TCacheValue;
  public
    { the whole list, already in JSON; CategoryObserver drops it when something changes }
    function CachedList: TJson;
    class procedure Forget; static;
  end;

implementation

uses
  Category, CategoryResource;

const
  Key = 'categories.list';

function TCategoryRepository.CachedList: TJson;
begin
  Result := Cache.Remember(Key, 3600, Build);
end;

function TCategoryRepository.Build: TCacheValue;
begin
  Result := TCategoryResource.Collection(TCategory.OrderBy('name').Get);
end;

class procedure TCategoryRepository.Forget;
begin
  Cache.Forget(Key);
end;

end.
