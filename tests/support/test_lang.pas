{ Clermont.Lang: Trans, TransChoice, files, locale per request and per thread }
program test_lang;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads,{$endif}
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Lang, Clermont.Lang.Data, Clermont.Unicode;

var
  Total, Failures: Integer;

procedure Same(const Got, Want, Name: string);
begin
  Inc(Total);
  if Got = Want then Exit;
  Inc(Failures);
  WriteLn('FAILURE ', Name, #10'  got:      ', Got, #10'  expected: ', Want);
end;

procedure Check(Ok: Boolean; const Name: string);
begin
  Same(BoolToStr(Ok, 'yes', 'no'), 'yes', Name);
end;

procedure WriteText(const FileName, Text: string);
var
  Stream: TFileStream;
begin
  ForceDirectories(ExtractFilePath(FileName));
  Stream := TFileStream.Create(FileName, fmCreate);
  try
    if Text <> '' then Stream.WriteBuffer(Text[1], Length(Text));
  finally
    Stream.Free;
  end;
end;

procedure Basics;
var
  I: Integer;
  Other: string;

  { the placeholders of one translation must exist in the other }
  procedure SameMarks(const Key, Left, Right: string);
  var
    Cursor, Scan: PChar;
    Text: string;
  begin
    Cursor := PChar(Left);
    while Cursor^ <> #0 do
    begin
      if (Cursor^ = ':') and (Cursor[1] in ['a'..'z']) then
      begin
        Scan := Cursor + 1;
        while Scan^ in ['a'..'z', '_'] do Inc(Scan);
        SetString(Text, Cursor, Scan - Cursor);
        Check(Pos(Text, Right) > 0, Key + ' without ' + Text);
      end;
      Inc(Cursor);
    end;
  end;

begin
  Same(Lang.Locale, 'en', 'default locale');
  Lang.SetDefault('pt_BR', 'en');   { the other built-in locale, to tell the default and the fallback apart }
  Same(Trans('validation.required', ['attribute', 'name']), 'O campo name é obrigatório.', 'Trans');
  Same(__('auth.throttle', ['seconds', 30]), 'Muitas tentativas de login. Tente novamente em 30 segundos.', '__ with a number');
  Same(Trans('validation.required', ['attribute', 'name'], 'en'), 'name is required.', 'Trans with a locale');
  Same(Trans('no.exists'), 'no.exists', 'a missing key returns the key itself');
  Same(Trans('does.not.exist :x', ['x', 1]), 'does.not.exist 1', 'missing with values');
  Same(Trans('Not Found'), 'Não encontrado', 'text as the key');
  Same(Trans('Not Found', [], 'en'), 'Not Found', 'text as the key, in English');

  Same(ReplaceVars(':name :Name :NAME :other', ['name', 'érica lime']), 'érica lime Érica lime ÉRICA LIME :other', 'placeholder case');
  Same(ReplaceVars(':value :values', ['value', '1', 'values', '2']), '1 2', 'the longest name wins');
  Same(ReplaceVars(':a and :b', ['a', ':b', 'b', ':a']), ':b and :a', 'a value with a placeholder is not replaced again');
  Same(ReplaceVars('10:30 :', ['a', 'x']), '10:30 :', 'loose colons');
  Same(ReplaceVars('', ['a', 'x']), '', 'empty');

  { both locales have the same keys, none extra or missing, and the same placeholders }
  Check(Length(LangPtBr) = Length(LangEn), 'same number of texts');
  for I := 0 to Length(LangEn) div 2 - 1 do
  begin
    Other := Trans(LangEn[I * 2]);
    Check((Other <> LangEn[I * 2]) and (LangPtBr[I * 2] = LangEn[I * 2]), 'pt_BR is missing ' + LangEn[I * 2]);
    SameMarks(LangEn[I * 2], LangEn[I * 2 + 1], Other);
  end;
  WriteLn('ok framework texts');
end;

procedure Plurals;
var
  Line: string;
begin
  Line := '{0} None|{1} One|[2,19] Some (:count)|[20,*] Many';
  Same(TransChoice(Line, 0), 'None', 'plural 0');
  Same(TransChoice(Line, 1), 'One', 'plural 1');
  Same(TransChoice(Line, 5), 'Some (5)', 'plural 5');
  Same(TransChoice(Line, 20), 'Many', 'plural 20');
  Same(TransChoice('One apple|:count apples', 1), 'One apple', 'singular');
  Same(TransChoice('One apple|:count apples', 0), '0 apples', 'zero');
  Same(TransChoice('One apple|:count apples', 7), '7 apples', 'plural');
  Same(TransChoice('{1} :n minute ago|[2,*] :n minutes ago', 5, ['n', 5]), '5 minutes ago', 'plural with a value');
  Same(TransChoice('[*,-1] Negative|[0,*] Positive', -3), 'Negative', 'range open at the bottom');
  Same(TransChoice('only one form', 9), 'only one form', 'no pipe');
  Same(TransChoice('(and :count more errors)', 4), '(e mais 4 erros)', 'translated plural');
  Same(ChoosePlural('a|b', 0, 'fr') + ChoosePlural('a|b', 2, 'fr'), 'ab', 'French: zero is singular');
  Same(ChoosePlural('1|2|3', 1, 'ru') + ChoosePlural('1|2|3', 3, 'ru') + ChoosePlural('1|2|3', 11, 'ru') + ChoosePlural('1|2|3', 21, 'ru'),
    '1231', 'russian');
  Same(ChoosePlural('a|b', 5, 'ja'), 'a', 'Japanese: a single form');
  WriteLn('ok plurals');
end;

procedure Locales;
var
  Available: TStringArray;
begin
  BeginScope;
  Check(Lang.SetLocale('en-US'), 'en-US becomes en');
  Same(Lang.Locale, 'en', 'SetLocale');
  Check(Lang.IsLocale('en'), 'IsLocale');
  BeginScope;
  Lang.SetLocale('pt');
  Same(Lang.Locale, 'pt_BR', 'language only');
  EndScope;
  Same(Lang.Locale, 'en', 'goes back when the inner scope closes');
  Check(not Lang.SetLocale('xx') and not Lang.SetLocale('') and not Lang.SetLocale('../../etc'), 'locale without a translation');
  Same(Lang.Locale, 'en', 'invalid locale changes nothing');
  EndScope;
  Same(Lang.Locale, 'pt_BR', 'the next request starts with the default');

  Same(Lang.Preferred('en-US,en;q=0.9,pt;q=0.8'), 'en', 'Accept-Language in English');
  Same(Lang.Preferred('fr-FR,fr;q=0.9,pt-BR;q=0.8,en;q=0.3'), 'pt_BR', 'first available');
  Same(Lang.Preferred('en;q=0.1, pt-BR;q=0.7'), 'pt_BR', 'weight');
  Same(Lang.Preferred('en;q=0'), '', 'refused');
  Same(Lang.Preferred('fr, *;q=0.5'), 'pt_BR', 'wildcard');
  Same(Lang.Preferred(''), '', 'empty');
  Same(Lang.Preferred(StringOfChar(',', 100000)), '', 'hostile');
  Same(Lang.Preferred(StringOfChar('a', 100000) + ';q=99999999999999999999'), '', 'hostile 2');
  Available := Lang.Available;
  Same(string.Join(',', Available), 'en,pt_BR', 'Available');
  WriteLn('ok locales');
end;

procedure Files;
var
  Dir, Bad: string;
  Data: TJson;
  Lines: TStringList;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'fw_lang_' + IntToStr(GetProcessID);
  Same(IntToStr(Lang.Publish(Dir)), '11', 'Publish writes the files');
  Same(IntToStr(Lang.Publish(Dir)), '0', 'Publish does not replace existing files');
  Lines := TStringList.Create;
  Lines.LoadFromFile(Dir + '/pt_BR/validation.json');
  BeginScope;
  Data := ParseJson(Lines.Text);
  Same(Data.Find('required').AsString, 'O campo :attribute é obrigatório.', 'published file');
  Check((Data.Find('attributes') <> nil) and (Data.Find('custom') <> nil), 'sections to fill in');
  EndScope;
  Lines.Free;
  Lang.Load(Dir);
  Same(Trans('validation.min.string', ['attribute', 'x', 'min', 3]), 'O campo x deve ter no mínimo 3 caracteres.', 'round trip');

  WriteText(Dir + '/pt_BR/messages.json', #$EF#$BB#$BF'{"hello":"Oi, :name","errors":{"shipping":"No shipping","list":["a","b"]},"apples":"one apple|:count apples"}');
  WriteText(Dir + '/en/messages.json', '{"hello":"Hi, :name","only_en":"Only here"}');
  WriteText(Dir + '/es/messages.json', '{"hello":"Hola, :name"}');
  WriteText(Dir + '/es.json', '{"I love programming.":"Me encanta programar."}');
  WriteText(Dir + '/vendor/packet/en/x.json', '{"a":"b"}');
  Lang.Load(Dir);
  Same(Trans('messages.hello', ['name', 'Anna']), 'Oi, Anna', 'project file');
  Same(Trans('messages.errors.shipping') + Trans('messages.errors.list.1'), 'No shippingb', 'nested keys');
  Same(Trans('messages.only_en'), 'Only here', 'fallback');
  Same(TransChoice('messages.apples', 3), '3 apples', 'plural from a file');
  Check(Lang.Has('messages.hello') and not Lang.Has('messages.nothing'), 'Has');
  BeginScope;
  Check(Lang.SetLocale('es'), 'new locale');
  Same(Trans('messages.hello', ['name', 'Anna']) + Trans('I love programming.'), 'Hola, AnnaMe encanta programar.', 'spanish');
  Same(Trans('validation.required', ['attribute', 'x']), 'x is required.', 'partial locale uses the fallback');
  EndScope;

  Bad := Dir + '_bad';
  WriteText(Bad + '/pt_BR/x.json', '{"a":');
  try
    Lang.Load(Bad);
    Check(False, 'invalid JSON should fail');
  except
    on E: ELang do Check(Pos('x.json', E.Message) > 0, 'error names the file');
  end;
  Same(Trans('messages.hello', ['name', 'Anna']), 'Oi, Anna', 'a bad file does not lose what was there');
  Lang.Load(Dir + '/does_not_exist');

  Lang.SetDefault('en', 'pt_BR');
  Same(Lang.Locale + Trans('Not Found'), 'enNot Found', 'SetDefault');
  Lang.SetDefault('pt_BR');
  try
    Lang.SetDefault('xx');
    Check(False, 'missing default');
  except
    on E: ELang do Check(True, '');
  end;

  { cleans up what it created }
  for Bad in TStringArray.Create('/pt_BR/messages.json', '/en/messages.json', '/es/messages.json', '/es.json', '/vendor/packet/en/x.json',
    '/pt_BR.json', '/pt_BR/auth.json', '/pt_BR/http.json', '/en/http.json', '/pt_BR/pagination.json', '/pt_BR/passwords.json', '/pt_BR/validation.json', '/en/auth.json',
    '/en/pagination.json', '/en/passwords.json', '/en/validation.json', '_bad/pt_BR/x.json') do DeleteFile(Dir + Bad);
  for Bad in TStringArray.Create('/vendor/packet/en', '/vendor/packet', '/vendor', '/pt_BR', '/en', '/es', '', '_bad/pt_BR', '_bad') do RemoveDir(Dir + Bad);
  Check(not DirectoryExists(Dir), 'temporary folder removed');
  WriteLn('ok files');
end;

type
  TWorker = class(TThread)
  public
    Id, Bad: Integer;
    procedure Execute; override;
  end;

procedure TWorker.Execute;
const
  Locales: array[0..2] of string = ('pt_BR', 'en', 'es');
  Texts: array[0..2] of string = ('Oi, x', 'Hi, x', 'Hola, x');
var
  I, Index: Integer;
begin
  for I := 1 to 20000 do
  begin
    Index := (Id + I) mod 3;
    BeginScope;
    Lang.SetLocale(Locales[Index]);
    if Trans('messages.hello', ['name', 'x']) <> Texts[Index] then Inc(Bad);
    if Lang.Locale <> Locales[Index] then Inc(Bad);
    EndScope;
    if Lang.Locale <> 'pt_BR' then Inc(Bad);
  end;
  ReleaseThreadScope;
end;

procedure Threads;
var
  Workers: array[0..5] of TWorker;
  I, Bad: Integer;
begin
  Bad := 0;
  for I := 0 to High(Workers) do
  begin
    Workers[I] := TWorker.Create(True);
    Workers[I].Id := I;
    Workers[I].Start;
  end;
  { reloading while threads read must not crash any of them }
  for I := 1 to 20 do Lang.AddLines('pt_BR', ['messages.extra' + IntToStr(I), 'x']);
  for I := 0 to High(Workers) do
  begin
    Workers[I].WaitFor;
    Inc(Bad, Workers[I].Bad);
    Workers[I].Free;
  end;
  Same(IntToStr(Bad), '0', '6 threads, each in its own locale');
  WriteLn('ok threads');
end;

begin
  Basics;
  Plurals;
  Locales;
  Files;
  Threads;
  WriteLn(Total, ' checks, ', Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
