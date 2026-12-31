{ Password hashing with bcrypt, in the $2y$ format.
  Argon2id is not included: see docs/en/limits.md }
unit Clermont.Hash;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  EHash = class(Exception);

  THashInfo = record
    AlgoName: string; { 'bcrypt', 'argon2id'... or 'unknown' }
    Rounds: Integer;
  end;

  THasher = class
  private
    FRounds: Integer;
  public
    constructor Create;
    { Rounds from 4 to 31. Each unit doubles the time }
    procedure Configure(Rounds: Integer);
    { BCRYPT_ROUNDS (12) }
    procedure ConfigureFromEnv;
    { Rounds = 0 uses the configured value. A password over 72 bytes is truncated }
    function Make(const Value: string; Rounds: Integer = 0): string;
    { False for a hash that is empty, malformed or from another algorithm }
    function Check(const Value, Hashed: string): Boolean;
    { True if the cost or algorithm of the hash is not the current one }
    function NeedsRehash(const Hashed: string; Rounds: Integer = 0): Boolean;
    function Info(const Hashed: string): THashInfo;
    function IsHashed(const Value: string): Boolean;
    property Rounds: Integer read FRounds;
  end;

function Hash: THasher;

implementation

uses
  mormot.crypt.other, Clermont.Encryption, Clermont.Support;

var
  Instance: THasher;

function Hash: THasher;
begin
  Result := Instance;
end;

function ValidRounds(R: Integer): Integer;
begin
  if (R < 4) or (R > 31) then raise EHash.Create('The bcrypt cost ranges from 4 to 31');
  Result := R;
end;

{ $2y$12$ + 22 of salt + 31 of result }
function ParseBcrypt(const S: string; out Rounds: Integer): Boolean;
var
  I: Integer;
begin
  Rounds := 0;
  Result := False;
  if (Length(S) <> 60) or (S[1] <> '$') or (S[2] <> '2') or not (S[3] in ['a', 'b', 'y']) or (S[4] <> '$') or
    not (S[5] in ['0'..'3']) or not (S[6] in ['0'..'9']) or (S[7] <> '$') then Exit;
  for I := 8 to 60 do
    if not (S[I] in ['.', '/', '0'..'9', 'A'..'Z', 'a'..'z']) then Exit;
  Rounds := (Ord(S[5]) - 48) * 10 + Ord(S[6]) - 48;
  Result := (Rounds >= 4) and (Rounds <= 31);
end;

constructor THasher.Create;
begin
  FRounds := 12;
end;

procedure THasher.Configure(Rounds: Integer);
begin
  FRounds := ValidRounds(Rounds);
end;

procedure THasher.ConfigureFromEnv;
begin
  Configure(EnvInt('BCRYPT_ROUNDS', 12));
end;

function THasher.Make(const Value: string; Rounds: Integer): string;
begin
  if Rounds = 0 then Rounds := FRounds;
  if Pos(#0, Value) > 0 then raise EHash.Create('The password cannot contain a zero byte');
  Result := BCryptHash(Value, '', ValidRounds(Rounds));
  if Length(Result) <> 60 then raise EHash.Create('Failed to generate the hash');
  Result[3] := 'y';
end;

function THasher.Check(const Value, Hashed: string): Boolean;
var
  R: Integer;
begin
  if not ParseBcrypt(Hashed, R) or (Pos(#0, Value) > 0) then Exit(False);
  Result := HashEquals(Copy(Hashed, 30, 31), Copy(BCryptHash(Value, Copy(Hashed, 8, 22), R), 30, 31));
end;

function THasher.NeedsRehash(const Hashed: string; Rounds: Integer): Boolean;
var
  R: Integer;
begin
  if Rounds = 0 then Rounds := FRounds;
  Result := not ParseBcrypt(Hashed, R) or (R <> Rounds) or (Hashed[3] <> 'y');
end;

function THasher.Info(const Hashed: string): THashInfo;
begin
  Result.Rounds := 0;
  Result.AlgoName := 'unknown';
  if ParseBcrypt(Hashed, Result.Rounds) then Result.AlgoName := 'bcrypt'
  else if Copy(Hashed, 1, 10) = '$argon2id$' then Result.AlgoName := 'argon2id'
  else if Copy(Hashed, 1, 9) = '$argon2i$' then Result.AlgoName := 'argon2i';
end;

function THasher.IsHashed(const Value: string): Boolean;
begin
  Result := Info(Value).AlgoName <> 'unknown';
end;

initialization
  Instance := THasher.Create;

finalization
  FreeAndNil(Instance);

end.
