{ Localized text: Trans('validation.required', ['attribute', 'name']), TransChoice and a locale per request.

  en and pt_BR ship in the binary. Project files, read once by Lang.Load('lang') at boot:
    lang/en/messages.json        { "hello": "Hi, :name", "errors": { "shipping": "..." } }  ->  messages.hello, messages.errors.shipping
    lang/pt_BR.json              { "I love programming.": "Adoro programar." }        ->  the key is the text itself
  Locale: the one of the thread (SetLocale, valid until the current scope ends), or the default; a missing text comes from the fallback, or returns the key. }
unit Clermont.Lang;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Unicode, Clermont.Lang.Data;

type
  ELang = class(Exception);

  { Texts of one locale. Immutable once published }
  TCatalog = class
  private
    FLocale: string;
    FKeys, FValues: array of string;
    FSlots: array of Integer; { index + 1 }
    FCount: Integer;
    FWild: TStringArray;      { keys with "*" }
    procedure Rehash;
    procedure Put(const Key, Value: string);
    function IndexOf(const Key: string): Integer;
  public
    function Find(const Key: string; out Value: string): Boolean;
    { exact key or, failing that, one with a wildcard: Prefix + 'items.*.qty' works for 'items.3.qty' }
    function FindPattern(const Prefix, Name: string; out Value: string): Boolean;
    property Locale: string read FLocale;
  end;

  { App.SetLocale etc. may point here }
  Lang = class
  public
    { at boot. Dir: folder with pt_BR/, en/, pt_BR.json... }
    class procedure Load(const Dir: string); static;
    { adds or replaces texts in code, at boot: Lang.AddLines('en', ['messages.hello', 'Hi']) }
    class procedure AddLines(const ALocale: string; const Pairs: array of string); static;
    { application default: en, falling back to en. At boot }
    class procedure SetDefault(const ALocale: string; const AFallback: string = 'en'); static;
    { locale of this request. Accepts pt-BR, pt, en_US...; False (and nothing changes) if there is no translation }
    class function SetLocale(const ALocale: string): Boolean; static;
    class function Locale: string; static;
    class function IsLocale(const ALocale: string): Boolean; static;
    { best available locale for the Accept-Language header; '' if none }
    class function Preferred(const AcceptLanguage: string): string; static;
    class function Available: TStringArray; static;
    class function Has(const Key: string): Boolean; static;
    { only looks it up: False if it does not exist in any of the current locales }
    class function Find(const Key: string; out Value: string): Boolean; static;
    class function FindPattern(const Prefix, Name: string; out Value: string): Boolean; static;
    { writes the framework texts to Dir, without replacing existing files. Returns how many were written }
    class function Publish(const Dir: string): Integer; static;
  end;

{ Name, value pairs: they replace :name, :Name (first letter uppercase) and :NAME }
function Trans(const Key: string): string;
function Trans(const Key: string; const Pairs: array of const): string;
function Trans(const Key: string; const Pairs: array of const; const Locale: string): string;
{ 'One apple|:count apples' or '(0) None|[1,19] Some|[20,*] Many', with braces instead of the parentheses }
function TransChoice(const Key: string; Number: Int64): string;
function TransChoice(const Key: string; Number: Int64; const Pairs: array of const): string;
function TransChoice(const Key: string; Number: Int64; const Pairs: array of const; const Locale: string): string;
{ same as Trans }
function __(const Key: string): string;
function __(const Key: string; const Pairs: array of const): string;

{ replaces the placeholders in a single pass: a value containing ":other" is not replaced again }
function ReplaceVars(const Line: string; const Pairs: array of string): string;
function ChoosePlural(const Line: string; Number: Int64; const Locale: string): string;
{ converts an array of const to texts }
function ConstToStrings(const A: array of const): TStringArray;
function ConstToString(const V: TVarRec): string;
{ 'items.*.qty' works for 'items.3.qty'; the "*" does not go past the dot }
function MatchesPattern(const Pattern, Name: string): Boolean;

implementation

type
  TState = class
  public
    Catalogs: array of TCatalog;
    Default, Fallback: TCatalog;
  end;

  { restores the previous locale when the scope (the request) ends }
  TLocaleGuard = class(TManaged)
  public
    Before: TCatalog;
    destructor Destroy; override;
  end;

var
  State: TState;                 { replaced as a whole, never modified }
  Lock: TRTLCriticalSection;
  Retired: TFPList;              { old states and catalogs: some thread may still be reading them }

threadvar
  Current: TCatalog;

destructor TLocaleGuard.Destroy;
begin
  Current := Before;
  inherited Destroy;
end;

{ ---------- TCatalog ---------- }

function HashOf(const S: string): Cardinal;
var
  I: Integer;
begin
  {$push}{$Q-}{$R-}
  Result := 2166136261;
  for I := 1 to Length(S) do Result := (Result xor Ord(S[I])) * 16777619;
  {$pop}
end;

function TCatalog.IndexOf(const Key: string): Integer;
var
  H: Cardinal;
begin
  if FSlots = nil then Exit(-1);
  H := HashOf(Key) and Cardinal(High(FSlots));
  while FSlots[H] <> 0 do
  begin
    Result := FSlots[H] - 1;
    if FKeys[Result] = Key then Exit;
    H := (H + 1) and Cardinal(High(FSlots));
  end;
  Result := -1;
end;

procedure TCatalog.Rehash;
var
  I, Size: Integer;
  H: Cardinal;
begin
  Size := 64;
  while Size < FCount * 2 + 2 do Size := Size * 2;
  FSlots := nil;
  SetLength(FSlots, Size);
  for I := 0 to FCount - 1 do
  begin
    H := HashOf(FKeys[I]) and Cardinal(Size - 1);
    while FSlots[H] <> 0 do H := (H + 1) and Cardinal(Size - 1);
    FSlots[H] := I + 1;
  end;
end;

procedure TCatalog.Put(const Key, Value: string);
var
  I: Integer;
  H: Cardinal;
begin
  I := IndexOf(Key);
  if I >= 0 then
  begin
    FValues[I] := Value;
    Exit;
  end;
  if FCount = Length(FKeys) then
  begin
    SetLength(FKeys, FCount * 2 + 32);
    SetLength(FValues, Length(FKeys));
  end;
  FKeys[FCount] := Key;
  FValues[FCount] := Value;
  Inc(FCount);
  if FCount * 2 + 2 > Length(FSlots) then Rehash
  else
  begin
    H := HashOf(Key) and Cardinal(High(FSlots));
    while FSlots[H] <> 0 do H := (H + 1) and Cardinal(High(FSlots));
    FSlots[H] := FCount;
  end;
  if Pos('*', Key) > 0 then
  begin
    SetLength(FWild, Length(FWild) + 1);
    FWild[High(FWild)] := Key;
  end;
end;

function TCatalog.Find(const Key: string; out Value: string): Boolean;
var
  I: Integer;
begin
  I := IndexOf(Key);
  Result := I >= 0;
  if Result then Value := FValues[I];
end;

function MatchesPattern(const Pattern, Name: string): Boolean;
var
  P, N: PChar;
begin
  P := PChar(Pattern);
  N := PChar(Name);
  while P^ <> #0 do
  begin
    if P^ = '*' then
    begin
      Inc(P);
      { the segment goes up to the next dot; "*" followed by text in the same segment is not used }
      while not (N^ in [#0, '.']) do Inc(N);
    end
    else
    begin
      if P^ <> N^ then Exit(False);
      Inc(P);
      Inc(N);
    end;
  end;
  Result := N^ = #0;
end;

function TCatalog.FindPattern(const Prefix, Name: string; out Value: string): Boolean;
var
  I: Integer;
  Full: string;
begin
  Full := Prefix + Name;
  Result := Find(Full, Value);
  if Result then Exit;
  for I := 0 to High(FWild) do
    if MatchesPattern(FWild[I], Full) then Exit(Find(FWild[I], Value));
end;

{ ---------- state ---------- }

{ pt-BR, pt_br -> as it is in the catalog }
function SameLocale(const A, B: string): Boolean;
begin
  Result := SameText(StringReplace(A, '-', '_', [rfReplaceAll]), B);
end;

function CatalogOf(S: TState; const ALocale: string): TCatalog;
var
  C: TCatalog;
  P: Integer;
  Base: string;
begin
  for C in S.Catalogs do
    if SameLocale(ALocale, C.FLocale) then Exit(C);
  { language only: pt matches pt_BR, en_US matches en. The default takes precedence }
  P := 1;
  while (P <= Length(ALocale)) and not (ALocale[P] in ['-', '_']) do Inc(P);
  Base := Copy(ALocale, 1, P - 1);
  if Base = '' then Exit(nil);
  Result := nil;
  for C in S.Catalogs do
    if SameText(Copy(C.FLocale, 1, Length(Base)), Base) and
      ((Length(C.FLocale) = Length(Base)) or (C.FLocale[Length(Base) + 1] = '_')) and
      ((Result = nil) or (C = S.Default)) then
      Result := C;
end;

{ copies the state so it can be changed; publish it with Publish }
function CloneState: TState;
var
  I: Integer;
  C, N: TCatalog;
begin
  Result := TState.Create;
  if State = nil then Exit;
  SetLength(Result.Catalogs, Length(State.Catalogs));
  for I := 0 to High(State.Catalogs) do
  begin
    C := State.Catalogs[I];
    N := TCatalog.Create;
    N.FLocale := C.FLocale;
    N.FKeys := Copy(C.FKeys);
    N.FValues := Copy(C.FValues);
    N.FSlots := Copy(C.FSlots);
    N.FWild := Copy(C.FWild);
    N.FCount := C.FCount;
    Result.Catalogs[I] := N;
    if C = State.Default then Result.Default := N;
    if C = State.Fallback then Result.Fallback := N;
  end;
end;

procedure FreeState(S: TState);
var
  C: TCatalog;
begin
  if S = nil then Exit;
  for C in S.Catalogs do C.Free;
  S.Free;
end;

procedure PublishState(S: TState);
begin
  if State <> nil then Retired.Add(State);
  WriteBarrier;
  State := S;
end;

function NeedCatalog(S: TState; const ALocale: string): TCatalog;
var
  C: TCatalog;
  Ch: Char;
begin
  for C in S.Catalogs do
    if SameLocale(ALocale, C.FLocale) then Exit(C);
  if ALocale = '' then raise ELang.Create('Locale without a name');
  for Ch in ALocale do
    if not (Ch in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-']) then raise ELang.Create('Invalid locale name: ' + ALocale);
  Result := TCatalog.Create;
  Result.FLocale := StringReplace(ALocale, '-', '_', [rfReplaceAll]);
  SetLength(S.Catalogs, Length(S.Catalogs) + 1);
  S.Catalogs[High(S.Catalogs)] := Result;
end;

procedure PutPairs(C: TCatalog; const Pairs: array of string);
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise ELang.Create('Lang: expected key, text pairs');
  for I := 0 to Length(Pairs) div 2 - 1 do C.Put(Pairs[I * 2], Pairs[I * 2 + 1]);
end;

{ ---------- Lang ---------- }

procedure Flatten(C: TCatalog; const Prefix: string; Node: TJson);
var
  Item: TJson;
  I: Integer;
  Key: string;
begin
  Item := Node.First;
  I := 0;
  while Item <> nil do
  begin
    if Node.Kind = jkObject then Key := Prefix + Item.Key else Key := Prefix + IntToStr(I);
    case Item.Kind of
      jkObject, jkArray: Flatten(C, Key + '.', Item);
      jkNull: ;
    else
      C.Put(Key, Item.AsString);
    end;
    Inc(I);
    Item := Item.Next;
  end;
end;

procedure LoadFile(C: TCatalog; const FileName, Prefix: string);
var
  F: TFileStream;
  Text: string;
  Root: TJson;
begin
  Text := '';
  F := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Text, F.Size);
    if Text <> '' then F.ReadBuffer(Text[1], Length(Text));
  finally
    F.Free;
  end;
  if Copy(Text, 1, 3) = #$EF#$BB#$BF then Delete(Text, 1, 3);
  BeginScope;
  try
    try
      Root := ParseJson(Text);
    except
      on EJson do raise ELang.Create('Invalid JSON in ' + FileName);
    end;
    if Root.Kind <> jkObject then raise ELang.Create('Expected a JSON object in ' + FileName);
    Flatten(C, Prefix, Root);
  finally
    EndScope;
  end;
end;

class procedure Lang.Load(const Dir: string);
var
  S: TState;
  Root: string;

  procedure Scan(const Path: string; ALocale: string);
  var
    R: TSearchRec;
    Names: TStringList;
    I: Integer;
  begin
    Names := TStringList.Create;
    try
      Names.Sorted := True;
      if FindFirst(Path + '*', faAnyFile, R) = 0 then
      begin
        repeat
          if (R.Name <> '.') and (R.Name <> '..') then Names.AddObject(R.Name, TObject(PtrUInt(R.Attr and faDirectory)));
        until FindNext(R) <> 0;
        FindClose(R);
      end;
      for I := 0 to Names.Count - 1 do
        if Names.Objects[I] <> nil then
        begin
          { vendor/ and other folders are not locales }
          if (ALocale = '') and (Names[I] <> 'vendor') then Scan(Path + Names[I] + PathDelim, Names[I]);
        end
        else if LowerCase(ExtractFileExt(Names[I])) = '.json' then
          if ALocale = '' then LoadFile(NeedCatalog(S, ChangeFileExt(Names[I], '')), Path + Names[I], '')
          else LoadFile(NeedCatalog(S, ALocale), Path + Names[I], ChangeFileExt(Names[I], '') + '.');
    finally
      Names.Free;
    end;
  end;

begin
  Root := IncludeTrailingPathDelimiter(Dir);
  if not DirectoryExists(Root) then Exit;
  EnterCriticalSection(Lock);
  try
    S := CloneState;
    try
      Scan(Root, '');
    except
      FreeState(S);
      raise;
    end;
    PublishState(S);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Lang.AddLines(const ALocale: string; const Pairs: array of string);
var
  S: TState;
begin
  EnterCriticalSection(Lock);
  try
    S := CloneState;
    try
      PutPairs(NeedCatalog(S, ALocale), Pairs);
    except
      FreeState(S);
      raise;
    end;
    PublishState(S);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Lang.SetDefault(const ALocale: string; const AFallback: string);
var
  S: TState;
begin
  EnterCriticalSection(Lock);
  try
    S := CloneState;
    S.Default := CatalogOf(S, ALocale);
    S.Fallback := CatalogOf(S, AFallback);
    if (S.Default = nil) or ((S.Fallback = nil) and (AFallback <> '')) then
    begin
      FreeState(S);
      raise ELang.Create('Locale without translations: ' + ALocale + ', ' + AFallback);
    end;
    PublishState(S);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function Active: TCatalog; inline;
begin
  Result := Current;
  if Result = nil then Result := State.Default;
end;

class function Lang.SetLocale(const ALocale: string): Boolean;
var
  C: TCatalog;
  G: TLocaleGuard;
begin
  C := CatalogOf(State, ALocale);
  Result := C <> nil;
  if not Result or (C = Active) then Exit;
  if CurrentScope <> nil then
  begin
    G := TLocaleGuard.Create;
    G.Before := Current;
  end;
  Current := C;
end;

class function Lang.Locale: string;
begin
  Result := Active.FLocale;
end;

class function Lang.IsLocale(const ALocale: string): Boolean;
begin
  Result := SameLocale(ALocale, Active.FLocale);
end;

class function Lang.Available: TStringArray;
var
  I: Integer;
  S: TState;
begin
  S := State;
  Result := nil;
  SetLength(Result, Length(S.Catalogs));
  for I := 0 to High(S.Catalogs) do Result[I] := S.Catalogs[I].FLocale;
end;

class function Lang.Preferred(const AcceptLanguage: string): string;
var
  P, Start: PChar;
  Tag: string;
  Q, Best, Scale: Integer;
  Count: Integer;
  C: TCatalog;
  S: TState;
begin
  Result := '';
  Best := 0;
  Count := 0;
  S := State;
  P := PChar(AcceptLanguage);
  while (P^ <> #0) and (Count < 20) do
  begin
    Inc(Count);
    while P^ in [' ', #9, ','] do Inc(P);
    Start := P;
    while P^ in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_', '*'] do Inc(P);
    SetString(Tag, Start, P - Start);
    Q := 1000;
    while not (P^ in [#0, ',']) do
    begin
      if (P^ = 'q') and (P[1] = '=') then
      begin
        Inc(P, 2);
        Q := 0;
        Scale := 1000;
        while P^ in ['0'..'9', '.'] do
        begin
          if P^ <> '.' then
          begin
            Inc(Q, (Ord(P^) - 48) * Scale);
            Scale := Scale div 10;
          end;
          Inc(P);
        end;
        Continue;
      end;
      Inc(P);
    end;
    if Q <= Best then Continue;
    if Tag = '*' then C := S.Default else C := CatalogOf(S, Tag);
    if C <> nil then
    begin
      Best := Q;
      Result := C.FLocale;
    end;
  end;
end;

class function Lang.Find(const Key: string; out Value: string): Boolean;
var
  S: TState;
  C: TCatalog;
begin
  S := State;
  C := Active;
  Result := C.Find(Key, Value) or ((S.Fallback <> nil) and (S.Fallback.FLocale <> C.FLocale) and S.Fallback.Find(Key, Value));
end;

class function Lang.FindPattern(const Prefix, Name: string; out Value: string): Boolean;
var
  S: TState;
  C: TCatalog;
begin
  S := State;
  C := Active;
  Result := C.FindPattern(Prefix, Name, Value) or
    ((S.Fallback <> nil) and (S.Fallback.FLocale <> C.FLocale) and S.Fallback.FindPattern(Prefix, Name, Value));
end;

class function Lang.Has(const Key: string): Boolean;
var
  V: string;
begin
  Result := Find(Key, V);
end;

class function Lang.Publish(const Dir: string): Integer;
var
  Written: Integer;

  procedure Save(const FileName, Prefix: string; const Pairs: array of string);
  var
    W: TJsonWriter;
    I: Integer;
    First: Boolean;
    F: TFileStream;
  begin
    if FileExists(FileName) then Exit;
    if not ForceDirectories(ExtractFilePath(FileName)) then raise ELang.Create('Could not create ' + ExtractFilePath(FileName));
    W.Buf := '';
    W.Len := 0;
    W.Add('{');
    First := True;
    for I := 0 to Length(Pairs) div 2 - 1 do
    begin
      if Copy(Pairs[I * 2], 1, Length(Prefix)) <> Prefix then Continue;
      if not First then W.Ch(',');
      First := False;
      W.Add(#10'    ');
      W.Text(Copy(Pairs[I * 2], Length(Prefix) + 1, MaxInt));
      W.Add(': ');
      W.Text(Pairs[I * 2 + 1]);
    end;
    if Prefix = 'validation.' then
      W.Add(','#10#10'    "custom": {},'#10'    "attributes": {},'#10'    "values": {}');
    W.Add(#10'}'#10);
    F := TFileStream.Create(FileName, fmCreate);
    try
      F.WriteBuffer(W.Buf[1], W.Len);
    finally
      F.Free;
    end;
    Inc(Written);
  end;

  procedure Groups(const ALocale: string; const Pairs: array of string);
  begin
    Save(Dir + PathDelim + ALocale + PathDelim + 'auth.json', 'auth.', Pairs);
    Save(Dir + PathDelim + ALocale + PathDelim + 'http.json', 'http.', Pairs);
    Save(Dir + PathDelim + ALocale + PathDelim + 'pagination.json', 'pagination.', Pairs);
    Save(Dir + PathDelim + ALocale + PathDelim + 'passwords.json', 'passwords.', Pairs);
    Save(Dir + PathDelim + ALocale + PathDelim + 'validation.json', 'validation.', Pairs);
  end;

begin
  Written := 0;
  Groups('pt_BR', LangPtBr);
  Groups('en', LangEn);
  Save(Dir + PathDelim + 'pt_BR.json', '', LangPtBrJson);
  Result := Written;
end;

{ ---------- text ---------- }

function ConstToString(const V: TVarRec): string;
var
  F: TFormatSettings;
begin
  Result := '';
  case V.VType of
    vtInteger: Result := IntToStr(V.VInteger);
    vtInt64: Result := IntToStr(V.VInt64^);
    vtQWord: Result := UIntToStr(V.VQWord^);
    vtBoolean: if V.VBoolean then Result := '1' else Result := '0';
    vtChar: Result := V.VChar;
    vtWideChar: Result := UTF8Encode(UnicodeString(V.VWideChar));
    vtString: Result := V.VString^;
    vtAnsiString: Result := AnsiString(V.VAnsiString);
    vtPChar: Result := V.VPChar;
    vtUnicodeString: Result := UTF8Encode(UnicodeString(V.VUnicodeString));
    vtWideString: Result := UTF8Encode(WideString(V.VWideString));
    vtExtended, vtCurrency:
      begin
        F := DefaultFormatSettings;
        F.DecimalSeparator := '.';
        if V.VType = vtCurrency then Result := CurrToStr(V.VCurrency^, F)
        else Result := FloatToStrF(V.VExtended^, ffGeneral, 15, 0, F);
      end;
  else
    raise EConvertError.Create('Value type not accepted in this list');
  end;
end;

function ConstToStrings(const A: array of const): TStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(A));
  for I := 0 to High(A) do Result[I] := ConstToString(A[I]);
end;

function ReplaceVars(const Line: string; const Pairs: array of string): string;
var
  P, Start: PChar;
  I, Best, BestLen, Form, BestForm: Integer;
  N: string;

  procedure Copy_;
  var
    L: SizeInt;
  begin
    if P = Start then Exit;
    L := Length(Result);
    SetLength(Result, L + (P - Start));
    Move(Start^, Result[L + 1], P - Start);
  end;

begin
  if (Length(Pairs) = 0) or (Pos(':', Line) = 0) then Exit(Line);
  Result := '';
  P := PChar(Line);
  Start := P;
  while P^ <> #0 do
  begin
    if P^ <> ':' then
    begin
      Inc(P);
      Continue;
    end;
    { the longest name wins: :values before :value }
    Best := -1;
    BestLen := 0;
    BestForm := 0;
    for I := 0 to Length(Pairs) div 2 - 1 do
    begin
      N := Pairs[I * 2];
      if (Length(N) <= BestLen) or (StrLIComp(P + 1, PChar(N), Length(N)) <> 0) then Continue;
      if StrLComp(P + 1, PChar(N), Length(N)) = 0 then Form := 0
      else if StrLComp(P + 1, PChar(UpperCase(N)), Length(N)) = 0 then Form := 2
      else if (P[1] = UpCase(N[1])) and (StrLComp(P + 2, PChar(N) + 1, Length(N) - 1) = 0) then Form := 1
      else Continue;
      Best := I;
      BestLen := Length(N);
      BestForm := Form;
    end;
    if Best < 0 then
    begin
      Inc(P);
      Continue;
    end;
    Copy_;
    case BestForm of
      0: Result := Result + Pairs[Best * 2 + 1];
      1: Result := Result + UcFirst(Pairs[Best * 2 + 1]);
    else
      Result := Result + Upper(Pairs[Best * 2 + 1]);
    end;
    Inc(P, BestLen + 1);
    Start := P;
  end;
  Copy_;
end;

function PluralIndex(const Locale: string; N: Int64): Integer;
var
  Base: string;
  P: Integer;
  M10, M100: Int64;
begin
  N := Abs(N);
  P := 1;
  while (P <= Length(Locale)) and not (Locale[P] in ['-', '_']) do Inc(P);
  Base := LowerCase(Copy(Locale, 1, P - 1));
  M10 := N mod 10;
  M100 := N mod 100;
  case Base of
    'az', 'bo', 'dz', 'id', 'ja', 'jv', 'ka', 'km', 'kn', 'ko', 'ms', 'th', 'tr', 'vi', 'zh': Result := 0;
    'am', 'bh', 'fil', 'fr', 'gun', 'hi', 'hy', 'ln', 'mg', 'nso', 'ti', 'wa', 'xbr': Result := Ord(N > 1);
    'be', 'bs', 'hr', 'ru', 'sr', 'uk':
      if (M10 = 1) and (M100 <> 11) then Result := 0
      else if (M10 in [2..4]) and ((M100 < 10) or (M100 >= 20)) then Result := 1
      else Result := 2;
    'cs', 'sk': if N = 1 then Result := 0 else if N in [2..4] then Result := 1 else Result := 2;
    'ga': if N = 1 then Result := 0 else if N = 2 then Result := 1 else Result := 2;
    'lt':
      if (M10 = 1) and (M100 <> 11) then Result := 0
      else if (M10 >= 2) and ((M100 < 10) or (M100 >= 20)) then Result := 1
      else Result := 2;
    'sl': if M100 = 1 then Result := 0 else if M100 = 2 then Result := 1 else if M100 in [3, 4] then Result := 2 else Result := 3;
    'mk': Result := Ord(M10 <> 1);
    'mt':
      if N = 1 then Result := 0
      else if (N = 0) or (M100 in [2..10]) then Result := 1
      else if M100 in [11..19] then Result := 2
      else Result := 3;
    'lv': if N = 0 then Result := 0 else if (M10 = 1) and (M100 <> 11) then Result := 1 else Result := 2;
    'pl':
      if N = 1 then Result := 0
      else if (M10 in [2..4]) and ((M100 < 12) or (M100 > 14)) then Result := 1
      else Result := 2;
    'cy': if N = 1 then Result := 0 else if N = 2 then Result := 1 else if (N = 8) or (N = 11) then Result := 2 else Result := 3;
    'ro': if N = 1 then Result := 0 else if (N = 0) or (M100 in [1..19]) then Result := 1 else Result := 2;
    'ar':
      if N <= 2 then Result := N
      else if M100 in [3..10] then Result := 3
      else if M100 >= 11 then Result := 4
      else Result := 5;
  else
    Result := Ord(N <> 1);
  end;
end;

function ChoosePlural(const Line: string; Number: Int64; const Locale: string): string;
var
  Parts: TStringArray;
  I, N: Integer;
  Text: string;

  { condition at the start: removes it from Text and tells whether it matches Number }
  function Condition(var Text: string): Boolean;
  var
    P, Stop, C: Integer;
    Cond, A, B: string;
    Lo, Hi: Int64;
    Close: Char;
  begin
    Result := False;
    P := 1;
    while (P <= Length(Text)) and (Text[P] in [#9, ' ']) do Inc(P);
    if (P > Length(Text)) or not (Text[P] in ['[', #123]) then Exit;
    if Text[P] = '[' then Close := ']' else Close := #125;
    Stop := P + 1;
    while (Stop <= Length(Text)) and (Text[Stop] in ['0'..'9', '-', ',', '*', ' ']) do Inc(Stop);
    if (Stop > Length(Text)) or (Text[Stop] <> Close) then Exit;
    Cond := Copy(Text, P + 1, Stop - P - 1);
    Delete(Text, 1, Stop);
    C := Pos(',', Cond);
    if C = 0 then
    begin
      A := Cond;
      B := Cond;
    end
    else
    begin
      A := Copy(Cond, 1, C - 1);
      B := Copy(Cond, C + 1, MaxInt);
    end;
    if Trim(A) = '*' then Lo := Low(Int64)
    else if not TryStrToInt64(Trim(A), Lo) then Exit;
    if Trim(B) = '*' then Hi := High(Int64)
    else if not TryStrToInt64(Trim(B), Hi) then Exit;
    Result := (Number >= Lo) and (Number <= Hi);
  end;

begin
  if Pos('|', Line) = 0 then
  begin
    Text := Line;
    if Condition(Text) then Exit(Trim(Text));
    Exit(Text);
  end;
  Parts := TStringArray(Line.Split(['|']));
  for I := 0 to High(Parts) do
    if Condition(Parts[I]) then Exit(Trim(Parts[I]));
  N := PluralIndex(Locale, Number);
  if N > High(Parts) then N := 0;
  Result := Parts[N];
end;

function Line(const Key, ALocale: string; out Used: string): string;
var
  S: TState;
  C: TCatalog;
begin
  S := State;
  if ALocale = '' then C := Active else C := CatalogOf(S, ALocale);
  if C <> nil then
  begin
    Used := C.FLocale;
    if C.Find(Key, Result) then Exit;
  end;
  if S.Fallback <> nil then
  begin
    Used := S.Fallback.FLocale;
    if S.Fallback.Find(Key, Result) then Exit;
  end;
  { the key itself: in xx.json files it is the English text }
  Result := Key;
end;

function Trans(const Key: string): string;
var
  Used: string;
begin
  Result := Line(Key, '', Used);
end;

function Trans(const Key: string; const Pairs: array of const): string;
begin
  Result := Trans(Key, Pairs, '');
end;

function Trans(const Key: string; const Pairs: array of const; const Locale: string): string;
var
  Used: string;
begin
  if Odd(Length(Pairs)) then raise ELang.Create('Trans: expected name, value pairs');
  Result := ReplaceVars(Line(Key, Locale, Used), ConstToStrings(Pairs));
end;

function TransChoice(const Key: string; Number: Int64): string;
begin
  Result := TransChoice(Key, Number, [], '');
end;

function TransChoice(const Key: string; Number: Int64; const Pairs: array of const): string;
begin
  Result := TransChoice(Key, Number, Pairs, '');
end;

function TransChoice(const Key: string; Number: Int64; const Pairs: array of const; const Locale: string): string;
var
  Used: string;
  Values: TStringArray;
  Text: string;
begin
  if Odd(Length(Pairs)) then raise ELang.Create('TransChoice: expected name, value pairs');
  Text := Line(Key, Locale, Used);
  Values := ConstToStrings(Pairs);
  { a :count you pass takes precedence }
  SetLength(Values, Length(Values) + 2);
  Values[High(Values) - 1] := 'count';
  Values[High(Values)] := IntToStr(Number);
  Result := ReplaceVars(ChoosePlural(Text, Number, Used), Values);
end;

function __(const Key: string): string;
begin
  Result := Trans(Key);
end;

function __(const Key: string; const Pairs: array of const): string;
begin
  Result := Trans(Key, Pairs, '');
end;

procedure Setup;
var
  S: TState;
  PtBr: TCatalog;
  I: Integer;
begin
  S := TState.Create;
  S.Default := NeedCatalog(S, 'en');
  S.Fallback := S.Default;
  PtBr := NeedCatalog(S, 'pt_BR');
  PutPairs(PtBr, LangPtBr);
  PutPairs(PtBr, LangPtBrJson);
  PutPairs(S.Default, LangEn);
  for I := 0 to Length(LangPtBrJson) div 2 - 1 do S.Default.Put(LangPtBrJson[I * 2], LangPtBrJson[I * 2]);
  State := S;
end;

procedure Cleanup;
var
  I: Integer;
begin
  FreeState(State);
  for I := 0 to Retired.Count - 1 do FreeState(TState(Retired[I]));
  Retired.Free;
end;

initialization
  InitCriticalSection(Lock);
  Retired := TFPList.Create;
  Setup;

finalization
  Cleanup;
  DoneCriticalSection(Lock);

end.
