{ Brings the commands written with Clermont.Db.Cli into Clermont (database, make:migration...). }
unit Clermont.Console.Cli;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Config, Clermont.Db.Cli, Clermont.Console;

procedure RegisterCli(const List: TCliCommands);

implementation

var
  All: TCliCommands;

{ APP_ENV from the .env file counts too }
function Environment: string;
begin
  Result := Config('app.env', Env('APP_ENV', 'production'));
end;

procedure Dispatch(Command: TCommand);
var
  D: TCommandDef;
  C: TCliCommand;
  O: TOptions;
  I: Integer;
  S: string;
  WasTarget: procedure(const S: string) of object;
  WasColor: Boolean;
begin
  D := Command.Definition;
  O := Default(TOptions);
  for I := 0 to High(D.Items) do
  begin
    if not D.Items[I].Given then Continue;
    if D.Items[I].IsOption and not D.Items[I].TakesValue then
    begin
      O.Add(D.Items[I].Name);
      Continue;
    end;
    for S in D.Items[I].Values do
      if D.Items[I].IsOption then O.Add(D.Items[I].Name, S) else O.AddArg(S);
  end;
  if not Command.Interactive then O.Add('no-interaction');
  { a migration can call Cli.Call('db:seed') }
  WasTarget := CliTarget;
  WasColor := CliTargetColor;
  CliTarget := @Command.Output.Write;
  CliTargetColor := Command.Output.Color;
  try
    for C in All do
      if C.Name = D.Name then
      begin
        Command.ExitCode := RunCommand(C, O);
        Break;
      end;
  finally
    CliTarget := WasTarget;
    CliTargetColor := WasColor;
  end;
end;

procedure RegisterCli(const List: TCliCommands);
var
  C: TCliCommand;
begin
  CliEnvironment := @Environment;
  for C in List do
  begin
    SetLength(All, Length(All) + 1);
    All[High(All)] := C;
    Cli.Command(Trim(C.Name + ' ' + C.Signature), @Dispatch).Purpose(C.Description);
  end;
end;

end.
