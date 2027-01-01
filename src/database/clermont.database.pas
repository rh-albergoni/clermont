{ Connects the database to the rest of the framework: connection from the database.* config, unique/exists rules, migrate/db:* commands
  in Clermont and statuses for database errors. Clermont.Providers already includes this unit. }
unit Clermont.Database;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Json, Clermont.Support, Clermont.Contracts, Clermont.Serializer, Clermont.Config, Clermont.Lang, Clermont.Hash, Clermont.Encryption, Clermont.Http, Clermont.Exceptions, Clermont.App,
  Clermont.Db, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db.Sqlite, Clermont.Db.Commands, Clermont.Db.Register, Clermont.Schema, Clermont.Pagination, Clermont.Orm, Clermont.Validation.Db;

type
  TDatabaseServiceProvider = class(TServiceProvider)
  public
    procedure Register; override;
  end;

implementation

function Convert(E: Exception; out Status: Integer; out Msg: string): Boolean;
begin
  Status := 409;
  Msg := '';
  if E is EDbDuplicate then Msg := Trans('http.duplicate')
  else if E is EDbForeignKey then Msg := Trans('http.foreign_key');
  Result := Msg <> '';
end;

procedure TDatabaseServiceProvider.Register;
var
  Settings: TDbConfig;
begin
  Clermont.Db.Commands.DatabasePath := Clermont.Config.BasePath('database');
  { if the program already called Db.Configure, it is left alone }
  if Db.Configured then Exit;
  { without a configured database the app still starts; the error only shows up if someone uses Db }
  if Config('database.database', Env('DB_DATABASE')) = '' then Exit;
  Settings := DefaultDbConfig;
  Settings.Driver := Config('database.default', Env('DB_CONNECTION', Env('DB_DRIVER', Settings.Driver)));
  Settings.Host := Config('database.host', Env('DB_HOST', Settings.Host));
  Settings.Port := ConfigInt('database.port', EnvInt('DB_PORT', 0));
  Settings.Database := Config('database.database', Env('DB_DATABASE'));
  { SQLite: a file inside the project, no matter where the program was started from }
  if SameText(Settings.Driver, 'sqlite') and not (Settings.Database[1] in ['/', ':']) then Settings.Database := BasePath(Settings.Database);
  Settings.User := Config('database.username', Env('DB_USERNAME'));
  Settings.Password := Config('database.password', Env('DB_PASSWORD'));
  Settings.Tls := Config('database.tls', Env('DB_TLS'));
  Settings.MaxConns := ConfigInt('database.pool', EnvInt('DB_POOL', Settings.MaxConns));
  Settings.ReadHosts := Config('database.read_host', Env('DB_READ_HOST'));
  Settings.Sticky := ConfigBool('database.sticky', EnvBool('DB_STICKY'));
  Db.Configure(Settings);
end;

function FindConnection(const Name: string): TDatabase;
begin
  Result := Db.Connection(Name);
end;

{ ForeignIdFor(TCustomer) }
function KeyOfModel(Model: TClass; out Info: TModelKeyInfo): Boolean;
var
  ModelInfo: TModelInfo;
begin
  Result := Model.InheritsFrom(TModelBase);
  if not Result then Exit;
  ModelInfo := InfoOf(TModelClass(Model));
  Info.Table := ModelInfo.TableName;
  Info.KeyName := ModelInfo.KeyColumn;
  Info.KeyType := ModelInfo.KeyType;
end;

{ database and JSON dates in the app.timezone time zone (Carbon.SetTimezone); without it, UTC }
function ZoneNow: TDateTime;
begin
  Result := Carbon.Now.ToDateTime;
end;

function ZoneOffset(Local: TDateTime): Integer;
begin
  if Carbon.DefaultTimezone = nil then Result := 0 else Result := Carbon.FromDateTime(Local).UtcOffset;
end;

{ pagination: path, page/cursor and query of the request on this thread }
function RequestPath: string;
begin
  if CurrentRequest = nil then Result := '/' else Result := CurrentRequest.Url;
end;

function RequestValue(const Name: string): string;
begin
  if CurrentRequest = nil then Result := '' else Result := CurrentRequest.Query(Name);
end;

function RequestQuery: string;
begin
  if CurrentRequest = nil then Result := '' else Result := CurrentRequest.QueryString;
end;

function PageLabel(Next: Boolean): string;
begin
  if Next then Result := Trans('pagination.next') else Result := Trans('pagination.previous');
end;

function MakeHash(const Text: string): string;
begin
  Result := Hash.Make(Text);
end;

{ A "hash" sent by the client with cost 31 would tie up the CPU on every login: it only counts as already hashed
  when its cost is at most the configured one; anything else is treated as text }
function IsHash(const Text: string): Boolean;
var
  Info: THashInfo;
begin
  Info := Hash.Info(Text);
  Result := (Info.AlgoName = 'bcrypt') and (Info.Rounds <= Hash.Rounds);
end;

function Encrypt(const Text: string): string;
begin
  Result := Crypt.Encrypt(Text);
end;

function Decrypt(const Text: string): string;
begin
  Result := Crypt.Decrypt(Text);
end;

{ models in jobs, events and notifications: only the key is sent }
function QueueKey(Model: TBindable): string;
begin
  if not (Model is TModelBase) then Exit(Model.GetRouteKey);
  Result := TModelBase(Model).KeyValue.AsText;
end;

function QueueQuery(Cls: TBindableClass): TModelQuery;
begin
  Result := TModelQuery.CreateFor(TModelClass(TClass(Cls)));
  { the job was created with this record: global scopes (e.g. per company) and soft deletes do not hide it }
  Result.WithoutGlobalScopes_;
end;

function QueueFind(Cls: TBindableClass; const Key: string): TBindable;
begin
  if not Cls.InheritsFrom(TModelBase) then Exit(Cls.ResolveSoftDeletableRouteBinding(Key, ''));
  Result := QueueQuery(Cls).FetchKey(Key, False);
end;

type
  TListClass = class of TManagedList;

function QueueList(Cls: TClass): TManagedList;
begin
  if Cls.InheritsFrom(TModelCollection) then Result := TModelCollectionClass(Cls).Create
  else Result := TListClass(Cls).Create;
end;

function QueueType(Cls: TClass): string;
begin
  if Cls.InheritsFrom(TModelBase) then Result := TModelClass(Cls).GetMorphClass else Result := Cls.ClassName;
end;

procedure QueueLoad(Cls: TBindableClass; const Keys: TStringArray; List: TManagedList);
var
  ModelQuery: TModelQuery;
  Values: array of TDbValue;
  Bindable: TBindable;
  I: Integer;
begin
  if not Cls.InheritsFrom(TModelBase) then
  begin
    for I := 0 to High(Keys) do
    begin
      Bindable := Cls.ResolveSoftDeletableRouteBinding(Keys[I], '');
      if Bindable <> nil then List.Add(Bindable);
    end;
    Exit;
  end;
  Values := nil;
  SetLength(Values, Length(Keys));
  for I := 0 to High(Keys) do Values[I] := Keys[I];
  ModelQuery := QueueQuery(Cls);
  ModelQuery.DoWhereKeys(Values, False);
  ModelQuery.FetchInto(List);
end;

initialization
  ModelKeyHook := @QueueKey;
  ModelFindHook := @QueueFind;
  ModelLoadHook := @QueueLoad;
  ModelListHook := @QueueList;
  ModelTypeHook := @QueueType;
  Exceptions.ConvertUsing(@Convert);
  ConnectionResolver := @FindConnection;
  ModelKeyResolver := @KeyOfModel;
  AppNow := @ZoneNow;
  AppUtcOffset := @ZoneOffset;
  RequestStarting := @DbBeginRequest;
  CurrentPathResolver := @RequestPath;
  QueryValueResolver := @RequestValue;
  QueryStringResolver := @RequestQuery;
  PaginationLabel := @PageLabel;
  HashMake := @MakeHash;
  HashIsHashed := @IsHash;
  EncryptValue := @Encrypt;
  DecryptValue := @Decrypt;
  App.Provider(TDatabaseServiceProvider);

end.
