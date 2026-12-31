unit EmailVerificationController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Json, Clermont.Routing, Clermont.Auth;

type
  TEmailVerificationController = class(TController)
  public
    { email link: the URL signature is the proof, so no token is required }
    function Verify(Request: TRequest): TObject;
    { sends it again }
    function Send(Request: TRequest): TObject;
  end;

implementation

uses
  Clermont.Passwords;

function TEmailVerificationController.Verify(Request: TRequest): TObject;
begin
  EmailVerification.Fulfill(Request);
  { with a front end: Result := Response.Redirect(Config('app.frontend_url') + '/email-confirmed'); }
  Result := Obj(['verified', True]);
end;

function TEmailVerificationController.Send(Request: TRequest): TObject;
begin
  if not EmailVerification.HasVerifiedEmail(Request.User) then EmailVerification.SendNotification(Request.User);
  Result := Response.NoContent(202);
end;

end.
