{ build: compiles without running }
unit Tool.Build;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Console, Tool.Project;

type
  TBuildCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

implementation

function TBuildCommand.Signature: string;
begin
  Result := 'build {--release : Optimized, for production} {--debug : Report memory leaks and use across threads}' +
    ' {--force : Compile even if nothing changed} {--show : Show the compiler command}';
end;

function TBuildCommand.Description: string;
begin
  Result := 'Compile the app without running it';
end;

function TBuildCommand.Handle: Integer;
var
  Mode: TBuildMode;
begin
  Mode := DefaultMode;
  if HasOption('release') then Mode := bmRelease;
  if HasOption('debug') then Mode := bmDebug;
  if not Tool.Project.Build(Mode, HasOption('force'), HasOption('show')) then Exit(1);
  Info('Done: ' + BinaryPath(Mode));
  if Mode = bmRelease then Comment('On the server, also bring the .env (or its variables) and the lang/ and storage/ folders.');
  Result := 0;
end;

initialization
  Cli.Add(TBuildCommand);

end.
