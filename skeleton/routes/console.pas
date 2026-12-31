{ Short commands, written as a procedure. For bigger ones: clermont make:command }
unit Console;

{$mode delphi}{$H+}

interface

procedure ConsoleRoutes;

implementation

uses
  Clermont.Console, Clermont.Schedule;

procedure Inspire(Command: TCommand);
begin
  Command.Info('Simplicity is the ultimate sophistication.');
end;

procedure ConsoleRoutes;
begin
  Cli.Command('inspire', Inspire).Purpose('Show a quote');

  { Scheduled tasks. On the server, one line in cron: * * * * * /path/to/app schedule:run }
  { Schedule.Command('queue:prune-failed').Daily; }
end;

end.
