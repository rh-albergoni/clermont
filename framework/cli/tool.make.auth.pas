{ make:policy and install:api }
unit Tool.Make.Auth;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Config, Clermont.Console, Clermont.Make, Clermont.Commands.Local, Tool.Project, Tool.Generator;

type
  TMakePolicy = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
    function ExtraSignature: string; override;
    procedure Prepare; override;
  public
    function CommandName: string; override;
  end;

  { Ready-made authentication: User model, config, migrations, controllers and routes }
  TInstallApi = class(TCommand)
  private
    procedure Publish(const StubName, Target: string);
    procedure Migration(const Name: string);
    procedure LinkRoutes;
    procedure AddEnv(const Name, Value: string);
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

implementation

function TMakePolicy.CommandName: string; begin Result := 'make:policy'; end;
function TMakePolicy.Kind: string; begin Result := 'Policy'; end;
function TMakePolicy.Stub: string; begin Result := 'policy'; end;
function TMakePolicy.Folder: string; begin Result := 'app/Policies'; end;
function TMakePolicy.ExtraSignature: string; begin Result := '{--m|model= : Model; by default taken from the name}'; end;

procedure TMakePolicy.Prepare;
var
  M: string;
begin
  M := StudlyCase(Option('model'));
  if M = '' then
  begin
    { OrderPolicy -> Order }
    M := UnitName;
    if (Length(M) > 6) and (Copy(M, Length(M) - 5, 6) = 'Policy') then SetLength(M, Length(M) - 6);
  end;
  if not ValidName(M) or (M = UnitName) then Fail('Provide the model: --model=Order');
  if FindUnit(M) = '' then Warn('The unit ' + M + ' does not exist in app/Models yet; create it before you compile.');
  if FindUnit('User') = '' then Warn('The User model is missing: run clermont install:api.');
  { policy for User itself: the unit cannot appear twice in uses }
  if M = 'User' then
  begin
    Replace('model', 'Clermont.Orm');
    Replace('modelClass', 'TUser');
    Exit;
  end;
  Replace('model', M);
  Replace('modelClass', 'T' + M);
end;

{ ---------- install:api ---------- }

function TInstallApi.Signature: string;
begin
  Result := 'install:api {--jwt : Include the jwt guard (config/jwt.pas and JWT_SECRET)} {--force : Replace files that already exist}';
end;

function TInstallApi.Description: string;
begin
  Result := 'Install registration, login, API tokens, passwords and email verification';
end;

procedure TInstallApi.Publish(const StubName, Target: string);
begin
  if FileExists(BasePath(Target)) and not HasOption('force') then
  begin
    Comment(Target + ' already exists; kept.');
    Exit;
  end;
  RenderStub(StubName, BasePath(Target), [], True);
  Info('Created: ' + Target);
end;

procedure TInstallApi.Migration(const Name: string);
var
  R: TSearchRec;
  Found: Boolean;
begin
  Found := FindFirst(BasePath('database/migrations/m*_create_' + Name + '_table.pas'), faAnyFile, R) = 0;
  FindClose(R);
  if Found then Comment('Migration for ' + Name + ' already exists; kept.')
  else Info('Created: ' + ExtractRelativePath(BasePath, MakeStockMigration(Name)));
end;

{ adds the unit to uses and the call at the start of ApiRoutes. If the file has changed too much, only explains how }
procedure TInstallApi.LinkRoutes;
var
  FileName, Text, Head: string;
  Impl, U, Semi, Proc, Start: Integer;
begin
  FileName := BasePath('routes/api.pas');
  Text := '';
  if FileExists(FileName) then Text := ReadFile(FileName);
  if Pos('RegisterAuthRoutes', Text) > 0 then Exit;
  Impl := Pos(#10'implementation'#10, Text);
  U := 0;
  Semi := 0;
  Proc := 0;
  Start := 0;
  if Impl > 0 then U := Pos(#10'uses'#10, Text, Impl);
  if U > 0 then Semi := Pos(';', Text, U);
  if Semi > 0 then Proc := Pos(#10'procedure ApiRoutes;'#10, Text, Semi);
  if Proc > 0 then Start := Pos(#10'begin'#10, Text, Proc);
  if Start = 0 then
  begin
    Warn('In routes/api.pas, add AuthRoutes to uses and call RegisterAuthRoutes; inside ApiRoutes.');
    Exit;
  end;
  Head := Copy(Text, 1, Semi - 1) + ', AuthRoutes' + Copy(Text, Semi, Start + 7 - Semi);
  WriteFile(FileName, Head + '  RegisterAuthRoutes;'#10 + Copy(Text, Start + 7, MaxInt));
  Info('Updated: routes/api.pas');
end;

procedure TInstallApi.AddEnv(const Name, Value: string);
var
  F: string;
begin
  for F in TStringArray.Create('.env', '.env.example') do
    if FileExists(BasePath(F)) and (Pos(#10 + Name + '=', #10 + ReadFile(BasePath(F))) = 0) then
      if F = '.env' then SetEnvValue(BasePath(F), Name, Value) else SetEnvValue(BasePath(F), Name, '');
end;

function TInstallApi.Handle: Integer;
begin
  RequireProject;
  { the model belongs to the app: not even --force replaces it }
  if FindUnit('User') = '' then
  begin
    ForceDirectories(BasePath('app/Models'));
    WriteFile(BasePath('app/Models/User.pas'), ReadFile(FrameworkPath('skeleton/app/Models/User.pas')));
    Info('Created: app/Models/User.pas');
  end;
  Publish('auth.config', 'config/auth.pas');
  Publish('tokens.config', 'config/tokens.pas');
  Publish('auth.register.request', 'app/Http/Requests/RegisterRequest.pas');
  Publish('auth.controller', 'app/Http/Controllers/AuthController.pas');
  Publish('auth.password.controller', 'app/Http/Controllers/PasswordController.pas');
  Publish('auth.verification.controller', 'app/Http/Controllers/EmailVerificationController.pas');
  Publish('auth.routes', 'routes/AuthRoutes.pas');
  Migration('users');
  Migration('password_reset_tokens');
  Migration('personal_access_tokens');
  LinkRoutes;
  AddEnv('FRONTEND_URL', '');
  AddEnv('TOKENS_TOKEN_PREFIX', '');
  if HasOption('jwt') then
  begin
    Publish('jwt.config', 'config/jwt.pas');
    AddEnv('JWT_SECRET', '');
    Comment('Run ./clermont jwt:secret to create the key.');
  end;
  NewLine;
  Info('Done. Next step: ./clermont migrate');
  Result := 0;
end;

initialization
  Cli.Add([TMakePolicy, TInstallApi]);

end.
