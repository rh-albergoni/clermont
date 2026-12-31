unit CategorySeeder;

{$mode delphi}{$H+}

interface

uses
  Clermont.Seeder;

type
  TCategorySeeder = class(TSeeder)
  public
    procedure Run; override;
  end;

implementation

uses
  Category;

procedure TCategorySeeder.Run;
const
  Names: array[0..4] of string = ('Home and kitchen', 'Stationery', 'Electronics', 'Clothing', 'Sale');
var
  Name: string;
begin
  { FirstOrCreate: running the seeder again does not create duplicates }
  for Name in Names do TCategory.FirstOrCreate(['name', Name]);
end;

initialization
  RegisterSeeder(TCategorySeeder);

end.
