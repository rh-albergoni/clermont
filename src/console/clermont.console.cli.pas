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
  Definition: TCommandDef;
  CliCommand: TCliCommand;
  Options: TOptions;
  I: Integer;
  Item: string;
  WasTarget: procedure(const Item: string) of object;
  WasColor: Boolean;
begin
  Definition := Command.Definition;
  Options := Default(TOptions);
  for I := 0 to High(Definition.Items) do
  begin
    if not Definition.Items[I].Given then Continue;
    if Definition.Items[I].IsOption and not Definition.Items[I].TakesValue then
    begin
      Options.Add(Definition.Items[I].Name);
      Continue;
    end;
    for Item in Definition.Items[I].Values do
      if Definition.Items[I].IsOption then Options.Add(Definition.Items[I].Name, Item) else Options.AddArg(Item);
  end;
  if not Command.Interactive then Options.Add('no-interaction');
  { a migration can call Cli.Call('db:seed') }
  WasTarget := CliTarget;
  WasColor := CliTargetColor;
  CliTarget := @Command.Output.Write;
  CliTargetColor := Command.Output.Color;
  try
    for CliCommand in All do
      if CliCommand.Name = Definition.Name then
      begin
        Command.ExitCode := RunCommand(CliCommand, Options);
        Break;
      end;
  finally
    CliTarget := WasTarget;
    CliTargetColor := WasColor;
  end;
end;

procedure RegisterCli(const List: TCliCommands);
var
  CliCommand: TCliCommand;
begin
  CliEnvironment := @Environment;
  for CliCommand in List do
  begin
    SetLength(All, Length(All) + 1);
    All[High(All)] := CliCommand;
    Cli.Command(Trim(CliCommand.Name + ' ' + CliCommand.Signature), @Dispatch).Purpose(CliCommand.Description);
  end;
end;

end.
