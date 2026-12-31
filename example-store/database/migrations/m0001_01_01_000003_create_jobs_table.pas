unit m0001_01_01_000003_create_jobs_table;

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
  T: TBlueprint;
begin
  T := Schema.Create('jobs');
  T.Id;
  T.Str('queue').Index;
  T.LongText('payload');
  T.UnsignedSmallInteger('attempts');
  T.UnsignedInteger('reserved_at').Nullable;
  T.UnsignedInteger('available_at');
  T.UnsignedInteger('created_at');

  T := Schema.Create('job_batches');
  T.Str('id').Primary;
  T.Str('name');
  T.Integer('total_jobs');
  T.Integer('pending_jobs');
  T.Integer('failed_jobs');
  T.LongText('failed_job_ids');
  T.MediumText('options').Nullable;
  T.Integer('cancelled_at').Nullable;
  T.Integer('created_at');
  T.Integer('finished_at').Nullable;

  T := Schema.Create('failed_jobs');
  T.Id;
  T.Str('uuid').Unique;
  T.Str('connection');
  T.Str('queue');
  T.LongText('payload');
  T.LongText('exception');
  T.Timestamp('failed_at').UseCurrent;
  T.Index(['connection', 'queue', 'failed_at']);
end;

procedure TCreateJobsTable.Down;
begin
  Schema.DropIfExists('jobs');
  Schema.DropIfExists('job_batches');
  Schema.DropIfExists('failed_jobs');
end;

initialization
  RegisterMigration('0001_01_01_000003_create_jobs_table', TCreateJobsTable);

end.
