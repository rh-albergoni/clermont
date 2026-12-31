unit ReportTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, TestCase;

type
  TReportTest = class(TTestCase)
  private
    { orders a report and returns its address }
    function Ask(Failures: Integer): string;
    procedure Work;
  published
    procedure TestControllerOnlyDispatches;
    procedure TestWorkerWritesTheReport;
    procedure TestTriesAgainAfterTheBackoff;
    procedure TestFailsAfterThreeAttempts;
    procedure TestOldReportsArePruned;
  end;

implementation

uses
  SysUtils, Clermont.Queue, Report, GenerateReport;

function TReportTest.Ask(Failures: Integer): string;
begin
  Result := '/api/reports/' + IntToStr(PostJson('/api/reports', ['title', 'Sales', 'failures', Failures])
    .AssertStatus(202).AssertJsonPath('status', 'waiting').JsonInt('id'));
end;

procedure TReportTest.Work;
begin
  Cli('queue:work --once').AssertExitCode(0);
end;

procedure TReportTest.TestControllerOnlyDispatches;
begin
  Queue.Fake;
  Ask(0);
  Queue.AssertPushed(TGenerateReport, 1);
end;

procedure TReportTest.TestWorkerWritesTheReport;
var
  Path: string;
begin
  Path := Ask(0);
  Work;
  GetJson(Path).AssertOk.AssertJsonPath('status', 'done').AssertJsonPath('attempts', 1);
end;

procedure TReportTest.TestTriesAgainAfterTheBackoff;
var
  Path: string;
begin
  Path := Ask(1);
  Work;
  Work;   { too early: the job is still waiting its 5 seconds }
  GetJson(Path).AssertJsonPath('status', 'waiting').AssertJsonPath('attempts', 1);
  Travel(6).Seconds;
  Work;
  GetJson(Path).AssertJsonPath('status', 'done').AssertJsonPath('attempts', 2);
end;

procedure TReportTest.TestFailsAfterThreeAttempts;
var
  Path: string;
  Attempt: Integer;
begin
  Path := Ask(3);
  for Attempt := 1 to 3 do
  begin
    Work;
    Travel(31).Seconds;
  end;
  GetJson(Path).AssertJsonPath('status', 'failed').AssertJsonPath('attempts', 3);
  AssertDatabaseCount('failed_jobs', 1);
end;

procedure TReportTest.TestOldReportsArePruned;
begin
  TReport.New(['title', 'Old']);
  Travel(8).Days;
  TReport.New(['title', 'Recent']);
  Cli('reports:prune --days=7').ExpectsOutput('1 report(s) deleted.').AssertExitCode(0);
  AssertDatabaseMissing(TReport, ['title', 'Old']);
  AssertDatabaseHas(TReport, ['title', 'Recent']);
end;

initialization
  RegisterTest(TReportTest);

end.
