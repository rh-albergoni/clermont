unit AppServiceProvider;

{$mode delphi}{$H+}

interface

uses
  Clermont.App;

type
  TAppServiceProvider = class(TServiceProvider)
  public
    procedure Register; override;
    procedure Boot; override;
  end;

implementation

{ Register interfaces and singletons: App.Bind(IPayment, TPixPayment); }
procedure TAppServiceProvider.Register;
begin
end;

{ By now everything has been registered: Route.Pattern('id', '[0-9]+'); }
procedure TAppServiceProvider.Boot;
begin
end;

initialization
  App.Provider(TAppServiceProvider);

end.
