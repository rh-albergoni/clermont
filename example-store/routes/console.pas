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
  Schedule.Command('orders:expire --hours=48').EveryMinute.WithoutOverlapping;
  Schedule.Command('stock:low --limit=5').Weekdays.At('8:00').AppendOutputTo('storage/logs/stock.log');
  Schedule.Command('tokens:prune-expired --hours=24').Daily;
  Schedule.Command('queue:prune-failed --hours=168').Daily;
end;

end.
