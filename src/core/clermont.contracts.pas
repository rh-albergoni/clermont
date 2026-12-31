{ Types that connect the modules without making one depend on another. A change here affects them all. }
unit Clermont.Contracts;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json;

type
  TStringArray = array of string;

  { Stops the request with a status }
  EHttp = class(Exception)
  public
    Status: Integer;
    { extra headers, "Name: value" separated by #13#10 (e.g. Retry-After) }
    Headers: string;
    { message only, even with APP_DEBUG=true: a routine client error (e.g. 401) }
    HideTrace: Boolean;
    constructor Create(AStatus: Integer; const Msg: string);
  end;
  EHttpClass = class of EHttp;
  { record that does not exist: 404 }
  ERecordNotFound = class(EHttp);

  { Base of everything that can reach the controller already resolved from the URL (models) }
  TBindable = class(TJsonAware)
  public
    { nil = 404. Empty Field = key }
    class function ResolveRouteBinding(const Value, Field: string): TBindable; virtual;
    { route with WithTrashed: also finds soft-deleted records }
    class function ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable; virtual;
    { Route with ScopeBindings: looks for Value only among the children of this object. Relation = name of the route parameter
      ('order' in /customers/{customer}/orders/{order}) }
    function ResolveChildRouteBinding(const Relation, Value, Field: string): TBindable; virtual;
    { value used in Url.Route(name, ['customer', Customer]) }
    function GetRouteKey: string; virtual;
    { status when the controller returns the object directly: 201 if it was just created }
    function ResponseStatus: Integer; virtual;
    { extra response headers, "Name: value" separated by #13#10; empty = none }
    function ResponseHeaders: string; virtual;
  end;
  TBindableClass = class of TBindable;

  { Authenticated user. The user model inherits this through TModelBase }
  TAuthenticatable = TBindable;

  { File uploaded as multipart/form-data }
  TUploadedFile = class(TManaged)
  public
    Field, ClientName, ClientMime: string;
    { whole content in memory (the body limit has already been applied) }
    Content: string;
    function Size: Int64;
    { extension of the original name, lowercase, without the dot }
    function ClientExtension: string;
  end;
  TUploadedFiles = array of TUploadedFile;

implementation

constructor EHttp.Create(AStatus: Integer; const Msg: string);
begin
  inherited Create(Msg);
  Status := AStatus;
end;

class function TBindable.ResolveRouteBinding(const Value, Field: string): TBindable;
begin
  raise Exception.Create(ClassName + ' does not resolve route parameters');
  Result := nil;
end;

class function TBindable.ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable;
begin
  Result := ResolveRouteBinding(Value, Field);
end;

function TBindable.ResolveChildRouteBinding(const Relation, Value, Field: string): TBindable;
begin
  raise Exception.Create(ClassName + ' does not implement ResolveChildRouteBinding (used by ScopeBindings)');
  Result := nil;
end;

function TBindable.GetRouteKey: string;
begin
  raise Exception.Create(ClassName + ' does not provide GetRouteKey');
  Result := '';
end;

function TBindable.ResponseStatus: Integer;
begin
  Result := 200;
end;

function TBindable.ResponseHeaders: string;
begin
  Result := '';
end;

function TUploadedFile.Size: Int64;
begin
  Result := Length(Content);
end;

function TUploadedFile.ClientExtension: string;
begin
  Result := LowerCase(Copy(ExtractFileExt(ClientName), 2, MaxInt));
end;

end.
