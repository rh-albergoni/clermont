unit OrderPolicy;

{$mode delphi}{$H+}

interface

uses
  Clermont.Gate, User, Order;

type
  { each seller sees their own orders; the administrator sees all of them }
  TOrderPolicy = class(TPolicy<TUser, TOrder>)
  public
    procedure Before(User: TUser; const Ability: string; var Access: TAccessResponse); override;
    function ViewAny(User: TUser): TAccessResponse; override;
    function View(User: TUser; Order: TOrder): TAccessResponse; override;
    function New(User: TUser): TAccessResponse; override;
    procedure Abilities; override;
    function Pay(User: TUser; Order: TOrder): TAccessResponse;
    function Cancel(User: TUser; Order: TOrder): TAccessResponse;
  end;

implementation

procedure TOrderPolicy.Before(User: TUser; const Ability: string; var Access: TAccessResponse);
begin
  if User.Admin then Access := True;
end;

function TOrderPolicy.ViewAny(User: TUser): TAccessResponse;
begin
  Result := True;
end;

function TOrderPolicy.New(User: TUser): TAccessResponse;
begin
  Result := True;
end;

{ 404 instead of 403: anyone but the owner does not even learn that the order exists }
function TOrderPolicy.View(User: TUser; Order: TOrder): TAccessResponse;
begin
  if Order.UserId = User.Id then Result := Allow else Result := DenyAsNotFound;
end;

procedure TOrderPolicy.Abilities;
begin
  Ability('pay', Pay);
  Ability('cancel', Cancel);
end;

function TOrderPolicy.Pay(User: TUser; Order: TOrder): TAccessResponse;
begin
  Result := View(User, Order);
end;

function TOrderPolicy.Cancel(User: TUser; Order: TOrder): TAccessResponse;
begin
  Result := View(User, Order);
end;

initialization
  RegisterPolicy(TOrderPolicy);

end.
