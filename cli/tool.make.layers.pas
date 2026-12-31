{ make:service, make:repository, make:observer, make:mail and make:rule }
unit Tool.Make.Layers;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Console, Tool.Project, Tool.Generator;

type
  TMakeService = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

  TMakeRepository = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

  TMakeObserver = class(TGeneratorCommand)
  private
    FModel: string;
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
    function ExtraSignature: string; override;
    procedure Prepare; override;
    procedure Done; override;
  public
    function CommandName: string; override;
  end;

  TMakeMail = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

  TMakeRule = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

implementation

function TMakeService.CommandName: string; begin Result := 'make:service'; end;
function TMakeService.Kind: string; begin Result := 'Service'; end;
function TMakeService.Stub: string; begin Result := 'service'; end;
function TMakeService.Folder: string; begin Result := 'app/Services'; end;

{ a repository is a service like any other; only the folder changes }
function TMakeRepository.CommandName: string; begin Result := 'make:repository'; end;
function TMakeRepository.Kind: string; begin Result := 'Repository'; end;
function TMakeRepository.Stub: string; begin Result := 'service'; end;
function TMakeRepository.Folder: string; begin Result := 'app/Repositories'; end;

function TMakeObserver.CommandName: string; begin Result := 'make:observer'; end;
function TMakeObserver.Kind: string; begin Result := 'Observer'; end;
function TMakeObserver.Stub: string; begin Result := 'observer'; end;
function TMakeObserver.Folder: string; begin Result := 'app/Observers'; end;
function TMakeObserver.ExtraSignature: string; begin Result := '{--m|model= : Model; by default taken from the name}'; end;

procedure TMakeObserver.Prepare;
begin
  FModel := StudlyCase(Option('model'));
  if FModel = '' then
  begin
    { OrderObserver -> Order }
    FModel := UnitName;
    if (Length(FModel) > 8) and (Copy(FModel, Length(FModel) - 7, 8) = 'Observer') then SetLength(FModel, Length(FModel) - 8);
  end;
  if not ValidName(FModel) or (FModel = UnitName) then Fail('Provide the model: --model=Order');
  if FindUnit(FModel) = '' then Warn('The unit ' + FModel + ' does not exist in app/Models yet; create it before you compile.');
  Replace('model', FModel);
  Replace('modelClass', 'T' + FModel);
end;

procedure TMakeObserver.Done;
begin
  Comment('Still to do, in the Boot of AppServiceProvider: T' + FModel + '.Observe(T' + UnitName + ');');
end;

function TMakeMail.CommandName: string; begin Result := 'make:mail'; end;
function TMakeMail.Kind: string; begin Result := 'Mailable'; end;
function TMakeMail.Stub: string; begin Result := 'mail'; end;
function TMakeMail.Folder: string; begin Result := 'app/Mail'; end;

function TMakeRule.CommandName: string; begin Result := 'make:rule'; end;
function TMakeRule.Kind: string; begin Result := 'Rule'; end;
function TMakeRule.Stub: string; begin Result := 'rule'; end;
function TMakeRule.Folder: string; begin Result := 'app/Rules'; end;

initialization
  Cli.Add([TMakeService, TMakeRepository, TMakeObserver, TMakeMail, TMakeRule]);

end.
