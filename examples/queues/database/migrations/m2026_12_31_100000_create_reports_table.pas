unit m2026_12_31_100000_create_reports_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateReportsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateReportsTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('reports');
  Table.Id;
  Table.Str('title');
  Table.UnsignedInteger('failures').Default(0);
  Table.Enum('status', ['waiting', 'done', 'failed']).Default('waiting');
  Table.UnsignedInteger('attempts').Default(0);
  Table.Text('content').Nullable;
  Table.Timestamps;
end;

procedure TCreateReportsTable.Down;
begin
  Schema.DropIfExists('reports');
end;

initialization
  RegisterMigration('2026_12_31_100000_create_reports_table', TCreateReportsTable);

end.
