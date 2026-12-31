{ Authentication events for Event.Listen. Add this unit to the app's uses, next to Clermont.Auth:
    Event.Listen(TFailed, NotifyAttempt);     TAuthenticationEvent listens to all of them }
unit Clermont.Auth.Events;

{$mode objfpc}{$H+}

interface

uses
  Clermont.Contracts, Clermont.Events;

type
  { User is nil when the account does not exist (TFailed, TLockout) }
  TAuthenticationEvent = class(TEvent)
  private
    FUser: TAuthenticatable;
    FGuard: string;
  published
    property User: TAuthenticatable read FUser write FUser;
    property Guard: string read FGuard write FGuard;
  end;
  TLogin = class(TAuthenticationEvent) end;
  TLogout = class(TAuthenticationEvent) end;
  TFailed = class(TAuthenticationEvent) end;
  TLockout = class(TAuthenticationEvent) end;
  TRegistered = class(TAuthenticationEvent) end;
  TPasswordReset = class(TAuthenticationEvent) end;
  TPasswordResetLinkSent = class(TAuthenticationEvent) end;
  TVerified = class(TAuthenticationEvent) end;

implementation

uses
  Clermont.Auth.Core;

const
  Classes: array[TAuthEvent] of TEventClass = (TLogin, TLogout, TFailed, TLockout, TRegistered, TPasswordReset,
    TPasswordResetLinkSent, TVerified);

procedure Fire(Kind: TAuthEvent; User: TAuthenticatable; const Guard: string);
var
  Event: TAuthenticationEvent;
begin
  Event := TAuthenticationEvent(Classes[Kind].Create);
  Event.FUser := User;
  Event.FGuard := Guard;
  Event.Dispatch;
end;

initialization
  RegisterEvent([TLogin, TLogout, TFailed, TLockout, TRegistered, TPasswordReset, TPasswordResetLinkSent, TVerified]);
  AuthEventHook := @Fire;

end.
