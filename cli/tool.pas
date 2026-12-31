{ Project tool. The commands registered here run directly; any other one compiles the app
  (if something changed) and is passed on to it. }
program ClermontTool;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Clermont.Contracts, Clermont.Config, Clermont.Console, Clermont.Commands.Local,
  Tool.Project, Tool.Generator, Tool.Build,
  { units with make:* commands; those of other modules go here }
  Tool.Make.Http, Tool.Make.Model, Tool.Make.Auth, Tool.Make.Queue, Tool.Make.Layers, Tool.Test, Clermont.Make, Clermont.Console.Cli;

var
  Args, Rest: TStringArray;
  First, Name: string;
  Watching: Boolean;
  Mode: TBuildMode;

{ first argument that is not an option }
function CommandOf(const List: TStringArray): string;
var
  Item: string;
begin
  for Item in List do
    if (Item <> '') and (Item[1] <> '-') then Exit(Item);
  Result := '';
end;

function AsksVersion(const List: TStringArray): Boolean;
var
  Item: string;
begin
  for Item in List do
    if (Item = '--version') or (Item = '-V') then Exit(True);
  Result := False;
end;

{ default migrations (users, cache, jobs, tokens). Used by new-project }
procedure InstallMigrations(Command: TCommand);
begin
  RequireProject;
  InstallDefaultMigrations;
  Command.Info('Default migrations in database/migrations.');
end;

begin
  SetMultiByteConversionCodePage(CP_UTF8);
  { without this, when output goes to a file or pipe (docker, tee), serve --watch messages would only show up at the end }
  TextRec(StdErr).FlushFunc := TextRec(StdErr).InOutFunc;
  RegisterLocalCommands;
  ProjectPath := BasePath;
  StubPath := FrameworkPath('stubs');
  RegisterCli(MakeCommands);
  Cli.Command('install:migrations', @InstallMigrations).Purpose('Write the default migrations of a new project');
  Args := CommandLine;
  try
    First := CommandOf(Args);
    if First = 'help' then First := CommandOf(Copy(Args, 1, MaxInt));
    if (First <> '') and Cli.Has(First) then
    begin
      ExitCode := Cli.Run(Args);
      Exit;
    end;
    if not InProject then
    begin
      ExitCode := Cli.Run(Args);
      Exit;
    end;
    Mode := DefaultMode;
    { the version is the app's: the tool's catalog is not needed }
    if ((First = '') and not AsksVersion(Args)) or (First = 'list') then
    begin
      { both catalogs: the tool's first, which is printed even if the app does not compile }
      Cli.Title := 'Project tool';
      Cli.Run(Args);
      WriteLn;
    end;
    Rest := nil;
    Watching := False;
    for Name in Args do
      if (First = 'serve') and (Name = '--watch') then Watching := True
      else
      begin
        SetLength(Rest, Length(Rest) + 1);
        Rest[High(Rest)] := Name;
      end;
    if Watching then ExitCode := Watch(Mode, Rest)
    else if Build(Mode, False) then ExitCode := ExecApp(Mode, Rest)
    else ExitCode := 1;
  except
    on E: Exception do
    begin
      if E is EConsole then WriteLn(StdErr, E.Message) else WriteLn(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.
