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

function ValidRounds(Remainder: Integer): Integer;
begin
  if (Remainder < 4) or (Remainder > 31) then raise EHash.Create('The bcrypt cost ranges from 4 to 31');
  Result := Remainder;
end;

{ $2y$12$ + 22 of salt + 31 of result }
function ParseBcrypt(const Text: string; out Rounds: Integer): Boolean;
var
  I: Integer;
begin
  Rounds := 0;
  Result := False;
  if (Length(Text) <> 60) or (Text[1] <> '$') or (Text[2] <> '2') or not (Text[3] in ['a', 'b', 'y']) or (Text[4] <> '$') or
    not (Text[5] in ['0'..'3']) or not (Text[6] in ['0'..'9']) or (Text[7] <> '$') then Exit;
  for I := 8 to 60 do
    if not (Text[I] in ['.', '/', '0'..'9', 'A'..'Z', 'a'..'z']) then Exit;
  Rounds := (Ord(Text[5]) - 48) * 10 + Ord(Text[6]) - 48;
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
  Remainder: Integer;
begin
  if not ParseBcrypt(Hashed, Remainder) or (Pos(#0, Value) > 0) then Exit(False);
  Result := HashEquals(Copy(Hashed, 30, 31), Copy(BCryptHash(Value, Copy(Hashed, 8, 22), Remainder), 30, 31));
end;

function THasher.NeedsRehash(const Hashed: string; Rounds: Integer): Boolean;
var
  Remainder: Integer;
begin
  if Rounds = 0 then Rounds := FRounds;
  Result := not ParseBcrypt(Hashed, Remainder) or (Remainder <> Rounds) or (Hashed[3] <> 'y');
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
