{ Crypt: encrypts and decrypts text with APP_KEY.
  AES-256-CBC with HMAC (default) or AES-256-GCM. The 128-bit versions are available too. }
unit Clermont.Encryption;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts;

type
  EEncryption = class(Exception);
  { tampered content, wrong key or invalid format }
  EDecrypt = class(EEncryption);

  TEncrypter = class
  private
    FKey, FCipher: string;
    FPrevious: TStringArray;
    FGcm: Boolean;
    function Mac(const Iv, Value, Key: string): string;
    function RunCbc(const Data, Iv, Key: string; Encrypting: Boolean; out Res: string): Boolean;
    function RunGcm(const Data, Iv, Key: string; Encrypting: Boolean; var Tag: string; out Res: string): Boolean;
    procedure NeedKey;
    procedure Wipe;
  public
    destructor Destroy; override;
    { Key: 'base64:...' or the raw bytes. Cipher: aes-256-cbc, aes-256-gcm, aes-128-cbc, aes-128-gcm.
      Call it at boot; after that the object is read-only and works across threads }
    procedure Configure(const Key: string; const Cipher: string = 'aes-256-cbc'; const PreviousKeys: string = '');
    { APP_KEY, APP_PREVIOUS_KEYS (separated by commas), APP_CIPHER }
    procedure ConfigureFromEnv;
    { to read it back: DecryptString }
    function Encrypt(const Value: string): string;
    { raises EDecrypt. Tries the current key, then the previous ones }
    function Decrypt(const Payload: string): string;
    function TryDecrypt(const Payload: string; out Value: string): Boolean;
    { hexadecimal HMAC-SHA256 with APP_KEY; for signing URLs and tokens }
    function Sign(const Data: string): string;
    { checks in constant time; accepts the previous keys }
    function CheckSignature(const Data, Signature: string): Boolean;
    function HasKey: Boolean;
    { new key in the APP_KEY format (key:generate) }
    class function GenerateKey(const Cipher: string = 'aes-256-cbc'): string; static;
  end;

function Crypt: TEncrypter;

{ hash_hmac('sha256', Data, Key) in hexadecimal }
function HashHmac(const Data, Key: string): string;
{ the same, in bytes }
function HashHmacBytes(const Data, Key: string): string;
{ hash('sha256', Data) in hexadecimal }
function Sha256Hex(const Data: string): string;
{ hash_equals: the time does not depend on where the difference is }
function HashEquals(const Known, Given: string): Boolean;
{ cryptographic generator }
function RandomBytes(Count: Integer): string;
function RandomHex(Bytes: Integer): string;

implementation

uses
  mormot.core.base, mormot.core.buffers, mormot.core.text, mormot.crypt.core, Clermont.Scope, Clermont.Json, Clermont.Support;

var
  Instance: TEncrypter;

function Crypt: TEncrypter;
begin
  Result := Instance;
end;

function HashHmacBytes(const Data, Key: string): string;
var
  Digest: TSha256Digest;
begin
  HmacSha256(Pointer(Key), Pointer(Data), Length(Key), Length(Data), Digest);
  SetString(Result, PChar(@Digest), SizeOf(Digest));
end;

function HashHmac(const Data, Key: string): string;
var
  Digest: TSha256Digest;
begin
  HmacSha256(Pointer(Key), Pointer(Data), Length(Key), Length(Data), Digest);
  Result := BinToHexLower(@Digest, SizeOf(Digest));
end;

function Sha256Hex(const Data: string): string;
begin
  Result := Sha256(Data);
end;

function HashEquals(const Known, Given: string): Boolean;
var
  I: Integer;
  Diff: Byte;
begin
  { the size is not a secret }
  if Length(Known) <> Length(Given) then Exit(False);
  Diff := 0;
  for I := 1 to Length(Known) do Diff := Diff or (Ord(Known[I]) xor Ord(Given[I]));
  Result := Diff = 0;
end;

function RandomBytes(Count: Integer): string;
begin
  Result := '';
  if Count <= 0 then Exit;
  SetLength(Result, Count);
  TAesPrng.Main.FillRandom(Pointer(Result), Count);
end;

function RandomHex(Bytes: Integer): string;
begin
  Result := BinToHexLower(RandomBytes(Bytes));
end;

{ strict base64: only accepts the text base64 itself would produce }
function Decode64(const Text: string; out Bytes: string): Boolean;
begin
  Bytes := '';
  if Text = '' then Exit(True);
  Bytes := Base64ToBin(Text);
  Result := (Bytes <> '') and (BinToBase64(Bytes) = Text);
end;

{ TEncrypter }

procedure WipeText(var Text: string);
begin
  if Text = '' then Exit;
  UniqueString(Text);
  FillChar(Text[1], Length(Text), 0);
  Text := '';
end;

procedure TEncrypter.Wipe;
var
  I: Integer;
begin
  WipeText(FKey);
  for I := 0 to High(FPrevious) do WipeText(FPrevious[I]);
  FPrevious := nil;
end;

destructor TEncrypter.Destroy;
begin
  Wipe;
  inherited Destroy;
end;

procedure TEncrypter.Configure(const Key, Cipher, PreviousKeys: string);
var
  Size, I: Integer;
  Items: TStringArray;

  function Parse(const Text: string): string;
  begin
    if Copy(Text, 1, 7) = 'base64:' then
    begin
      if not Decode64(Copy(Text, 8, MaxInt), Result) then Result := '';
    end
    else
      Result := Text;
    if Length(Result) <> Size then
      raise EEncryption.CreateFmt('Invalid APP_KEY: %s needs %d bytes. Generate one with key:generate', [Cipher, Size]);
  end;

begin
  FCipher := LowerCase(Cipher);
  case FCipher of
    'aes-256-cbc', 'aes-256-gcm': Size := 32;
    'aes-128-cbc', 'aes-128-gcm': Size := 16;
  else
    raise EEncryption.Create('Unsupported cipher: ' + Cipher);
  end;
  Wipe;
  FGcm := Copy(FCipher, 9, 3) = 'gcm';
  FKey := Parse(Key);
  UniqueString(FKey);
  if PreviousKeys <> '' then
  begin
    Items := PreviousKeys.Split([',']);
    for I := 0 to High(Items) do
      if Trim(Items[I]) <> '' then
      begin
        SetLength(FPrevious, Length(FPrevious) + 1);
        FPrevious[High(FPrevious)] := Parse(Trim(Items[I]));
      end;
  end;
end;

procedure TEncrypter.ConfigureFromEnv;
begin
  Configure(EnvStr('APP_KEY'), EnvStr('APP_CIPHER', 'aes-256-cbc'), EnvStr('APP_PREVIOUS_KEYS'));
end;

function TEncrypter.HasKey: Boolean;
begin
  Result := FKey <> '';
end;

procedure TEncrypter.NeedKey;
begin
  if FKey = '' then
    raise EEncryption.Create('No encryption key: set APP_KEY');
end;

class function TEncrypter.GenerateKey(const Cipher: string): string;
begin
  if Pos('128', Cipher) > 0 then Result := 'base64:' + BinToBase64(RandomBytes(16))
  else Result := 'base64:' + BinToBase64(RandomBytes(32));
end;

function TEncrypter.Mac(const Iv, Value, Key: string): string;
begin
  Result := HashHmac(Iv + Value, Key);
end;

function TEncrypter.RunCbc(const Data, Iv, Key: string; Encrypting: Boolean; out Res: string): Boolean;
var
  AesAbstract: TAesAbstract;
  Raw: RawByteString;
begin
  Res := '';
  AesAbstract := TAesFast[mCbc].Create(Pointer(Key)^, Length(Key) * 8, PAesBlock(Pointer(Iv)));
  try
    if Encrypting then
    begin
      Raw := AesAbstract.EncryptPkcs7(Data);
      Result := Raw <> '';
    end
    else
    begin
      Raw := '';
      Result := (Length(Data) and 15 = 0) and (Data <> '') and AesAbstract.DecryptPkcs7Var(Pointer(Data), Length(Data), False, Raw);
    end;
    Res := Raw;
  finally
    AesAbstract.Free;
  end;
end;

function TEncrypter.RunGcm(const Data, Iv, Key: string; Encrypting: Boolean; var Tag: string; out Res: string): Boolean;
var
  Aes: TAesGcm;
  AesBlock, CurrentAesBlock: TAesBlock;
begin
  Res := '';
  SetLength(Res, Length(Data));
  FillChar(AesBlock, SizeOf(AesBlock), 0);
  Move(Iv[1], AesBlock, 12);
  Aes := TAesGcm.Create(Pointer(Key)^, Length(Key) * 8, @AesBlock);
  try
    if Encrypting then
    begin
      Aes.Encrypt(Pointer(Data), Pointer(Res), Length(Data));
      Result := Aes.AesGcmFinal(CurrentAesBlock, 16);
      SetString(Tag, PChar(@CurrentAesBlock), SizeOf(CurrentAesBlock));
    end
    else
    begin
      Move(Tag[1], CurrentAesBlock, 16);
      Aes.Decrypt(Pointer(Data), Pointer(Res), Length(Data));
      Result := Aes.AesGcmFinal(CurrentAesBlock, 16);
    end;
  finally
    Aes.Free;
  end;
  if not Result then WipeText(Res);
end;

function TEncrypter.Encrypt(const Value: string): string;
var
  Iv, Raw, Tag, Iv64, Value64, Text: string;
  Good: Boolean;
begin
  NeedKey;
  Tag := '';
  if FGcm then
  begin
    Iv := RandomBytes(12);
    Good := RunGcm(Value, Iv, FKey, True, Tag, Raw);
  end
  else
  begin
    Iv := RandomBytes(16);
    Good := RunCbc(Value, Iv, FKey, True, Raw);
  end;
  if not Good then raise EEncryption.Create('Encryption failed');
  Iv64 := BinToBase64(Iv);
  Value64 := BinToBase64(Raw);
  Text := '';
  if not FGcm then Text := Mac(Iv64, Value64, FKey);
  Result := BinToBase64('{"iv":"' + Iv64 + '","value":"' + Value64 + '","mac":"' + Text + '","tag":"' + BinToBase64(Tag) + '"}');
end;

function TEncrypter.TryDecrypt(const Payload: string; out Value: string): Boolean;
var
  Json: TJson;
  Text, Iv64, Value64, Message, Iv, Data, Tag: string;
  I, Found: Integer;
  Good: Boolean;

  function Field(const Name: string; out Value: string): Boolean;
  var
    Node: TJson;
  begin
    Value := '';
    Node := Json.Find(Name);
    Result := (Node <> nil) and (Node.Kind = jkString);
    if Result then Value := Node.AsString;
  end;

  function KeyAt(Count: Integer): string;
  begin
    if Count < 0 then Result := FKey else Result := FPrevious[Count];
  end;

begin
  Value := '';
  NeedKey;
  if not Decode64(Payload, Text) or (Text = '') then Exit(False);
  BeginScope;
  try
    try
      Json := ParseJson(Text);
    except
      on EJson do Exit(False);
    end;
    if not Field('iv', Iv64) or not Field('value', Value64) or not Field('mac', Message) then Exit(False);
    if not Field('tag', Text) and (Json.Find('tag') <> nil) then Exit(False);
    if not Decode64(Iv64, Iv) or not Decode64(Value64, Data) or not Decode64(Text, Tag) then Exit(False);
  finally
    EndScope;
  end;
  if FGcm then
  begin
    if (Length(Iv) <> 12) or (Length(Tag) <> 16) then Exit(False);
    for I := -1 to High(FPrevious) do
    begin
      Text := Tag;
      if RunGcm(Data, Iv, KeyAt(I), False, Text, Value) then Exit(True);
    end;
    Exit(False);
  end;
  if (Length(Iv) <> 16) or (Tag <> '') then Exit(False);
  { checks every key: the time does not reveal which one matched }
  Found := -2;
  for I := -1 to High(FPrevious) do
  begin
    Good := HashEquals(Mac(Iv64, Value64, KeyAt(I)), Message);
    if Good and (Found = -2) then Found := I;
  end;
  Result := (Found > -2) and RunCbc(Data, Iv, KeyAt(Found), False, Value);
end;

function TEncrypter.Decrypt(const Payload: string): string;
begin
  if not TryDecrypt(Payload, Result) then
    raise EDecrypt.Create('Invalid encrypted content');
end;

function TEncrypter.Sign(const Data: string): string;
begin
  NeedKey;
  Result := HashHmac(Data, FKey);
end;

function TEncrypter.CheckSignature(const Data, Signature: string): Boolean;
var
  I: Integer;
begin
  NeedKey;
  Result := HashEquals(HashHmac(Data, FKey), Signature);
  for I := 0 to High(FPrevious) do
    if HashEquals(HashHmac(Data, FPrevious[I]), Signature) then Result := True;
end;

initialization
  Instance := TEncrypter.Create;

finalization
  FreeAndNil(Instance);

end.
