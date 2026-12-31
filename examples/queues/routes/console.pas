{ Scheduled tasks. On the server, one line in cron: * * * * * /path/to/app schedule:run }
unit Console;

{$mode delphi}{$H+}

interface

procedure ConsoleRoutes;

implementation

uses
  Clermont.Schedule;

procedure ConsoleRoutes;
begin
  Schedule.Command('reports:prune --days=7').DailyAt('3:00');
  Schedule.Command('queue:prune-failed --hours=168').Daily;
end;

end.
