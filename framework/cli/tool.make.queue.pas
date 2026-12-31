{ make:job, make:job-middleware, make:event, make:listener and make:notification }
unit Tool.Make.Queue;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Console, Tool.Project, Tool.Generator;

type
  TMakeJob = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

  TMakeJobMiddleware = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

  TMakeEvent = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

  TMakeListener = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
    function ExtraSignature: string; override;
    procedure Prepare; override;
  public
    function CommandName: string; override;
  end;

  TMakeNotification = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

implementation

function TMakeJob.CommandName: string; begin Result := 'make:job'; end;
function TMakeJob.Kind: string; begin Result := 'Job'; end;
function TMakeJob.Stub: string; begin Result := 'job'; end;
function TMakeJob.Folder: string; begin Result := 'app/Jobs'; end;

function TMakeJobMiddleware.CommandName: string; begin Result := 'make:job-middleware'; end;
function TMakeJobMiddleware.Kind: string; begin Result := 'Job middleware'; end;
function TMakeJobMiddleware.Stub: string; begin Result := 'job-middleware'; end;
function TMakeJobMiddleware.Folder: string; begin Result := 'app/Jobs/Middleware'; end;

function TMakeEvent.CommandName: string; begin Result := 'make:event'; end;
function TMakeEvent.Kind: string; begin Result := 'Event'; end;
function TMakeEvent.Stub: string; begin Result := 'event'; end;
function TMakeEvent.Folder: string; begin Result := 'app/Events'; end;

function TMakeListener.CommandName: string; begin Result := 'make:listener'; end;
function TMakeListener.Kind: string; begin Result := 'Listener'; end;
function TMakeListener.Folder: string; begin Result := 'app/Listeners'; end;

function TMakeListener.Stub: string;
begin
  Result := 'listener';
  if HasOption('queued') then Result := 'listener.queued';
end;

function TMakeListener.ExtraSignature: string;
begin
  Result := '{--e|event= : Event to listen for, e.g. OrderCreated} {--queued : Run through the queue}';
end;

procedure TMakeListener.Prepare;
var
  E: string;
begin
  E := Option('event');
  if E = '' then Fail('Provide the event: --event=OrderCreated (its type is part of the class)');
  if (Length(E) > 1) and (E[1] = 'T') and (E[2] in ['A'..'Z']) then System.Delete(E, 1, 1);
  E := StudlyCase(E);
  if not ValidName(E) then Fail('Invalid event name: ' + Option('event'));
  if FindUnit(E) = '' then Fail('Event ' + E + ' not found: create it first with make:event ' + E);
  Replace('eventUnit', E);
  Replace('event', 'T' + E);
end;

function TMakeNotification.CommandName: string; begin Result := 'make:notification'; end;
function TMakeNotification.Kind: string; begin Result := 'Notification'; end;
function TMakeNotification.Stub: string; begin Result := 'notification'; end;
function TMakeNotification.Folder: string; begin Result := 'app/Notifications'; end;

initialization
  Cli.Add([TMakeJob, TMakeJobMiddleware, TMakeEvent, TMakeListener, TMakeNotification]);

end.
