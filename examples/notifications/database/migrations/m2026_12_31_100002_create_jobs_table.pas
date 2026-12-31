unit m2026_12_31_100002_create_jobs_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateJobsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateJobsTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('jobs');
  Table.Id;
  Table.Str('queue').Index;
  Table.LongText('payload');
  Table.UnsignedSmallInteger('attempts');
  Table.UnsignedInteger('reserved_at').Nullable;
  Table.UnsignedInteger('available_at');
  Table.UnsignedInteger('created_at');
end;

procedure TCreateJobsTable.Down;
begin
  Schema.DropIfExists('jobs');
end;

initialization
  RegisterMigration('2026_12_31_100002_create_jobs_table', TCreateJobsTable);

end.
