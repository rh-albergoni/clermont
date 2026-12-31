unit PruneReports;

{$mode delphi}{$H+}

interface

uses
  Clermont.Console;

type
  TPruneReports = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

implementation

uses
  SysUtils, Clermont.Support, Report;

function TPruneReports.Signature: string;
begin
  Result := 'reports:prune {--days=7 : How long a report is kept}';
end;

function TPruneReports.Description: string;
begin
  Result := 'Delete old reports';
end;

function TPruneReports.Handle: Integer;
var
  Total: Int64;
begin
  Total := TReport.Where('created_at', '<', Carbon.Now.SubDays(StrToIntDef(Option('days'), 7))).Delete;
  Info(IntToStr(Total) + ' report(s) deleted.');
  Result := 0;
end;

initialization
  Cli.Add(TPruneReports);

end.
