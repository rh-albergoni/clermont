unit m2026_12_31_083013_create_orders_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateOrdersTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateOrdersTable.Up;
var
  T: TBlueprint;
begin
  T := Schema.Create('orders');
  T.Id;
  T.ForeignId('user_id').Constrained;
  T.ForeignId('customer_id').Constrained;
  T.Enum('status', ['pending', 'paid', 'sent', 'canceled']).Default('pending');
  T.Decimal('total', 12, 2).Default(0);
  T.Str('tracking', 40).Nullable;
  T.Timestamps;
  T.Index(['status', 'created_at']);
end;

procedure TCreateOrdersTable.Down;
begin
  Schema.DropIfExists('orders');
end;

initialization
  RegisterMigration('2026_12_31_083013_create_orders_table', TCreateOrdersTable);

end.
