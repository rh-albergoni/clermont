unit m2026_12_31_083011_create_customers_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateCustomersTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateCustomersTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('customers');
  Table.Id;
  Table.Str('name', 120).Index;
  Table.Str('email').Unique;
  Table.Str('document', 18).Unique;
  Table.Str('phone', 20).Nullable;
  Table.Str('city', 80).Nullable;
  Table.Char('uf', 2).Nullable;
  Table.Timestamps;
  Table.SoftDeletes;
end;

procedure TCreateCustomersTable.Down;
begin
  Schema.DropIfExists('customers');
end;

initialization
  RegisterMigration('2026_12_31_083011_create_customers_table', TCreateCustomersTable);

end.
