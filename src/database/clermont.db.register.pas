{ Adds the database commands to Clermont: ./app migrate --step. Clermont.Database already includes this unit.
  They also work from inside the app: Cli.Call('migrate', ['--force']). }
unit Clermont.Db.Register;

{$mode objfpc}{$H+}

interface

implementation

uses
  Clermont.Db.Commands, Clermont.Console.Cli;

initialization
  RegisterCli(DbCommands);

end.
