unit GenerateReport;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Queue, Report;

type
  TGenerateReport = class(TJob)
  private
    FReport: TReport;
  public
    constructor Create(AReport: TReport); reintroduce; overload;
    procedure Configure; override;
    procedure Handle; override;
    procedure Failed(E: Exception); override;
  published
    property Report: TReport read FReport write FReport;   { only the id goes to the queue }
  end;

implementation

constructor TGenerateReport.Create(AReport: TReport);
begin
  inherited Create;
  FReport := AReport;
end;

{ 3 attempts: right away, 5 seconds after the first error and 30 seconds after the second }
procedure TGenerateReport.Configure;
begin
  Tries := 3;
  Backoff := [5, 30];
  Timeout := 20;
end;

{ any exception sends the job back to the queue, until the attempts run out }
procedure TGenerateReport.Handle;
begin
  Report.Attempts := Attempts;
  Report.Save;
  if Attempts <= Report.Failures then raise Exception.Create('The report server did not answer');
  Report.Content := 'Report "' + Report.Title + '", ready after ' + IntToStr(Attempts) + ' attempt(s).';
  Report.Status := done;
  Report.Save;
end;

{ out of attempts. The job is now in failed_jobs: see queue:failed and queue:retry }
procedure TGenerateReport.Failed(E: Exception);
begin
  Report.Status := TReportStatus.failed;
  Report.Save;
end;

initialization
  RegisterJob([TGenerateReport]);

end.
