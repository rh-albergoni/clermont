{ test: compiles the app together with tests/ and runs the tests. make:test: creates a test. }
unit Tool.Test;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Console, Clermont.Testing.Options, Tool.Project, Tool.Generator;

type
  TRunTests = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TMakeTest = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
    function ExtraSignature: string; override;
  public
    function CommandName: string; override;
  end;

implementation

{ ---- test ---- }

function TRunTests.Signature: string; begin Result := TestSignature; end;
function TRunTests.Description: string; begin Result := TestDescription; end;

function TRunTests.Handle: Integer;
var
  Mode: TBuildMode;
begin
  RequireProject;
  Mode := bmTest;
  if HasOption('leaks') then Mode := bmTestDebug;
  if not Build(Mode, False) then Exit(1);
  { APP_ENV=testing makes the app read .env.testing; the test program refuses any other }
  Result := ExecApp(Mode, CommandLine, 'testing');
end;

{ ---- make:test ---- }

function TMakeTest.CommandName: string; begin Result := 'make:test'; end;
function TMakeTest.Kind: string; begin Result := 'Test'; end;

function TMakeTest.ExtraSignature: string;
begin
  Result := '{--u|unit : In tests/Unit, without requests}';
end;

function TMakeTest.Stub: string;
begin
  if HasOption('unit') then Result := 'test.unit' else Result := 'test';
end;

function TMakeTest.Folder: string;
begin
  if HasOption('unit') then Result := 'tests/Unit' else Result := 'tests/Feature';
end;

initialization
  Cli.Add([TRunTests, TMakeTest]);

end.
