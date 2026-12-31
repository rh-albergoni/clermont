{ Str, Arr, Number, Carbon. The cases in fixtures/support.tsv were computed by another implementation. }
program test_support;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif} SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Support, InfraKit;

function UnTab(const S: string): string;
begin
  Result := StringReplace(StringReplace(S, '\t', #9, [rfReplaceAll]), '\n', #10, [rfReplaceAll]);
end;

procedure CasesVerified;
var
  L: TStringList;
  A: array of string;
  I, N, K, Bad: Integer;
  Got, Kind: string;
  D: Double;
  Cur: Currency;
  Code: Integer;

  function IntOr(const S: string): Integer;
  begin
    if S = 'x' then Result := MaxInt else Result := StrToInt(S);
  end;

begin
  L := TStringList.Create;
  Scope.Own(L);
  L.LoadFromFile(FixturesDir + 'support.tsv');
  Bad := 0; N := 0;
  for I := 0 to L.Count - 1 do
  begin
    A := L[I].Split([#9]);
    for K := 0 to High(A) do A[K] := UnTab(A[K]);
    Kind := A[0];
    Got := A[High(A)];
    case Kind of
      'fmt': Got := Carbon.FromTimestamp(StrToInt64(A[2]), A[1]).Format('Y-m-d H:i:s P T I');
      'local': Got := IntToStr(Carbon.Parse(A[2], A[1]).Timestamp);
      'letters': Got := Carbon.FromTimestamp(StrToInt64(A[2]), 'UTC').Format('D l d j N w z W o F M m n t L y a A g G h H i s S U c r');
      'num': begin Val(A[2], D, Code); Got := Number.Format(D, StrToInt(A[3]), A[1]); end;
      'currency': begin Val(A[2], Cur, Code); Got := Number.Currency(Cur, A[3], A[1]); end;
      'mask': Got := Str.Mask(A[1], '*', StrToInt(A[2]), IntOr(A[3]));
      'substr': Got := Str.Substr(A[1], StrToInt(A[2]), IntOr(A[3]));
      'limit': Got := Str.Limit(A[1], StrToInt(A[2]));
      'words': Got := Str.Words(A[1], StrToInt(A[2]));
      'padLeft': Got := Str.PadLeft(A[1], StrToInt(A[2]), '-=');
      'padRight': Got := Str.PadRight(A[1], StrToInt(A[2]), '-=');
      'padBoth': Got := Str.PadBoth(A[1], StrToInt(A[2]), '-=');
      'is': Got := IntToStr(Ord(Str.Matches(A[1], A[2])));
      'str1':
        case A[1] of
          'snake': Got := Str.Snake(A[2]);
          'kebab': Got := Str.Kebab(A[2]);
          'studly': Got := Str.Studly(A[2]);
          'camel': Got := Str.Camel(A[2]);
          'title': Got := Str.Title(A[2]);
          'headline': Got := Str.Headline(A[2]);
          'upper': Got := Str.Upper(A[2]);
          'lower': Got := Str.Lower(A[2]);
          'ucfirst': Got := Str.Ucfirst(A[2]);
          'lcfirst': Got := Str.Lcfirst(A[2]);
          'squish': Got := Str.Squish(A[2]);
          'reverse': Got := Str.Reverse(A[2]);
        end;
      'str2':
        case A[1] of
          'after': Got := Str.After(A[2], A[3]);
          'afterLast': Got := Str.AfterLast(A[2], A[3]);
          'before': Got := Str.Before(A[2], A[3]);
          'beforeLast': Got := Str.BeforeLast(A[2], A[3]);
          'finish': Got := Str.Finish(A[2], A[3]);
          'start': Got := Str.Start(A[2], A[3]);
          'chopStart': Got := Str.ChopStart(A[2], A[3]);
          'chopEnd': Got := Str.ChopEnd(A[2], A[3]);
        end;
    end;
    Inc(N);
    if Got <> A[High(A)] then
    begin
      Inc(Bad);
      if (Bad <= 40) or (GetEnvironmentVariable('ALL') <> '') then WriteLn('  differs: ', L[I], ' | got: ', Got);
    end;
  end;
  Ok((Bad = 0) and (N > 20000), Format('%d cases match the other implementation (%d differ)', [N, Bad]));
end;

procedure Texts;
var
  A, B: string;
  I: Integer;
  Good: Boolean;
begin
  Same(Str.Slug('Ação & Reação: São Paulo!'), 'acao-reacao-sao-paulo', 'Slug');
  Same(Str.EscapeHtml('<b title="x">Tom & Jo''s</b> é'), '&lt;b title=&quot;x&quot;&gt;Tom &amp; Jo&#39;s&lt;/b&gt; é', 'EscapeHtml');
  Same(Str.Slug('foo_bar@baz.com', '_'), 'foo_bar_at_bazcom', 'Slug with _ and @');
  Same(Str.Slug('../../etc/passwd'), 'etcpasswd', 'Slug without a path');
  Same(Str.Ascii('ÀÉÎõüÇ ßŁźŽ €'), 'AEIouC ssLzZ EUR', 'Ascii');
  Same(Str.Ascii('e' + #$CC#$81), 'e', 'Ascii with a combining accent');
  Same(Str.Between('[a] bc [d]', '[', ']'), 'a] bc [d', 'Between');
  Same(Str.BetweenFirst('[a] bc [d]', '[', ']'), 'a', 'BetweenFirst');
  Ok(Str.Contains('Olá Mundo', ['x', 'Mundo']) and not Str.Contains('a', '') and Str.Contains('ÁGUA', 'água', True), 'Contains');
  Ok(Str.StartsWith('abc', ['x', 'ab']) and Str.EndsWith('abc', 'bc') and not Str.EndsWith('a', 'abc'), 'StartsWith/EndsWith');
  Same(Str.Deduplicate('a///b//c', '/'), 'a/b/c', 'Deduplicate');
  Same(Str.ReplaceFirst('a', 'x', 'banana') + Str.ReplaceLast('a', 'x', 'banana'), 'bxnanabananx', 'ReplaceFirst/Last');
  Ok(not Str.Matches(StringOfChar('*', 40) + 'z', StringOfChar('a', 20000)), 'wildcard does not blow up');

  Good := True;
  for I := 1 to 2000 do
    if (Length(Str.Random(I mod 90)) <> I mod 90) then Good := False;
  Ok(Good and (Str.Random(40) <> Str.Random(40)), 'Random');
  A := Str.Password(16);
  Ok(Length(A) = 16, 'Password');
  Ok(Str.IsUuid(Str.Uuid) and (Str.Uuid[15] = '4') and (Str.Uuid7[15] = '7'), 'Uuid and Uuid7');
  Good := True;
  A := Str.Uuid7;
  for I := 1 to 20000 do
  begin
    B := Str.Uuid7;
    if B <= A then Good := False;
    A := B;
  end;
  Ok(Good, 'Uuid7 always increases');
  Good := True;
  A := Str.Ulid;
  for I := 1 to 20000 do
  begin
    B := Str.Ulid;
    if (B <= A) or not Str.IsUlid(B) then Good := False;
    A := B;
  end;
  Ok(Good, 'Ulid always increases');
  Ok(Str.IsUrl('https://a.com/x?y=1') and not Str.IsUrl('javascript:alert(1)') and not Str.IsUrl('http://') and
    not Str.IsUrl('http://a b'), 'IsUrl');
  Ok(Str.IsJson('{"a":1}') and not Str.IsJson('{a}') and not Str.IsJson(''), 'IsJson');
  Same(Str.FromBase64(Str.ToBase64('olá'#0'x')), 'olá'#0'x', 'base64');
  Same(EscapeControls('a'#13#10'b'#27'[0m'), 'a\r\nb\x1b[0m', 'EscapeControls');
  Same(ValidUtf8('ol'#$E1' ção'), 'ol? ção', 'ValidUtf8');
end;

procedure Plurals;
const
  En: array[0..23] of string = ('car:cars', 'child:children', 'Person:People', 'category:categories', 'box:boxes', 'day:days',
    'status:statuses', 'news:news', 'address:addresses', 'user:users', 'bus:buses', 'match:matches', 'tomato:tomatoes', 'woman:women',
    'series:series', 'analysis:analyses', 'leaf:leaves', 'order:orders', 'company:companies', 'price:prices', 'house:houses',
    'product:products', 'cache:caches', 'movie:movies');
  Pt: array[0..43] of string = ('produto:produtos', 'cliente:clientes', 'pão:pães', 'mão:mãos', 'cartão:cartões', 'cartao:cartoes',
    'papel:papéis', 'móvel:móveis', 'animal:animais', 'azul:azuis', 'funil:funis', 'fácil:fáceis', 'nuvem:nuvens', 'item:itens',
    'flor:flores', 'luz:luzes', 'mês:meses', 'país:países', 'lápis:lápis', 'ônibus:ônibus', 'português:portugueses', 'lençol:lençóis',
    'venda:vendas', 'fornecedor:fornecedores', 'nota:notas', 'imposto:impostos', 'condição:condições', 'vez:vezes', 'irmão:irmãos',
    'classe:classes', 'árvore:árvores', 'Pedido:Pedidos', 'usuário:usuários', 'loja:lojas', 'conta:contas', 'caixa:caixas',
    'filial:filiais', 'perfil:perfis', 'setor:setores', 'interesse:interesses', 'base:bases', 'nome:nomes', 'torre:torres', 'fase:fases');
var
  I, P: Integer;
  S, A, B: string;
begin
  for I := 0 to High(En) do
  begin
    S := En[I]; P := Pos(':', S); A := Copy(S, 1, P - 1); B := Copy(S, P + 1, 99);
    if (Str.Plural(A, 'en') <> B) or (Str.Singular(B, 'en') <> A) then
      Ok(False, 'en ' + S + ' | ' + Str.Plural(A, 'en') + ' ' + Str.Singular(B, 'en'));
  end;
  for I := 0 to High(Pt) do
  begin
    S := Pt[I]; P := Pos(':', S); A := Copy(S, 1, P - 1); B := Copy(S, P + 1, 99);
    if (Str.Plural(A, 'pt') <> B) or (Str.Singular(B, 'pt') <> A) then
      Ok(False, 'pt ' + S + ' | ' + Str.Plural(A, 'pt') + ' ' + Str.Singular(B, 'pt'));
  end;
  Ok(True, 'plural and singular in both languages');
  Same(Str.Plural('car', 1), 'car', 'Plural with 1');
end;

procedure Vectors;
var
  J, K: TJson;
begin
  J := ParseJson('{"a":{"b":[{"name":"x","v":1},{"name":"y"}]},"c.d":5,"t":true,"n":null}');
  Same(Arr.GetString(J, 'a.b.0.name'), 'x', 'Get with dot and index');
  SameInt(Arr.GetInt(J, 'c.d'), 5, 'key with a dot');
  Ok(Arr.GetBool(J, 't') and Arr.Has(J, 'a.b.1') and not Arr.Has(J, 'a.b.2') and not Arr.Has(J, 'a.x.y'), 'Has');
  Same(Arr.GetString(J, 'n', 'pad'), 'pad', 'null uses the default');
  Same(Arr.DataGet(J, 'a.b.*.name').AsString, '["x","y"]', 'DataGet with a wildcard');
  Same(Arr.Pluck(Arr.Get(J, 'a.b'), 'v').AsString, '[1,null]', 'Pluck');
  Arr.Put(J, 'a.b.1.name', 'z');
  Arr.Put(J, 'fresh.level', 7);
  Arr.Put(J, 'a.b.0.v', 9);
  Same(J.AsString, '{"a":{"b":[{"name":"x","v":9},{"name":"z"}]},"c.d":5,"t":true,"n":null,"fresh":{"level":7}}', 'Put');
  Arr.Forget(J, 'a.b.0');
  Arr.Forget(J, 'c.d');
  Arr.Forget(J, 'n');
  Arr.Forget(J, 'nada.aqui');
  Same(J.AsString, '{"a":{"b":[{"name":"z"}]},"t":true,"fresh":{"level":7}}', 'Forget');
  K := Arr.Dot(J);
  Same(K.AsString, '{"a.b.0.name":"z","t":true,"fresh.level":7}', 'Dot');
  Same(Arr.Undot(K).AsString, '{"a":{"b":{"0":{"name":"z"}}},"t":true,"fresh":{"level":7}}', 'Undot');
  Same(Arr.Only(J, ['t']).AsString + Arr.Except_(J, ['a', 'fresh']).AsString, '{"t":true}{"t":true}', 'Only and Except');
  Arr.Forget(J, 'fresh');
  J.Add('end', TJson.New(jkNumber, '1'));
  Same(J.AsString, '{"a":{"b":[{"name":"z"}]},"t":true,"end":1}', 'Add after removing the last one');
  Same(PairsToJson(['a', 1, 'b', 'x"', 'c', 2.5, 'd', True, 'e', nil, 'f', J, 'g', Currency(1.25), 'h', 'z']),
    '{"a":1,"b":"x\"","c":2.5,"d":true,"e":null,"f":' + J.AsString + ',"g":1.25,"h":"z"}', 'PairsToJson');
end;

procedure BadDate;
begin
  Carbon.Parse('31/12/2026');
end;

procedure ImpossibleDate;
begin
  Carbon.Parse('2026-02-30');
end;

procedure BadTimeZone;
begin
  Carbon.Now('../../etc/passwd');
end;

procedure BadFormat;
begin
  Carbon.CreateFromFormat('d/m/Y', '32/01/2026');
end;

procedure Dates;
var
  C, D: Carbon;
  T: TDateTime;
begin
  Carbon.SetTimezone('America/Sao_Paulo');
  C := Carbon.Parse('2026-12-31 03:00:00');
  Same(C.ToIso8601, '2026-12-31T03:00:00-03:00', 'Parse in the default time zone');
  Same(C.ToJson, '2026-12-31T06:00:00.000000Z', 'ToJson in UTC');
  Same(C.ToRfc7231, 'Thu, 31 Dec 2026 06:00:00 GMT', 'ToRfc7231');
  Same(Carbon.Parse('2026-12-31T10:00:00.250Z').Timezone('Asia/Tokyo').Format('Y-m-d H:i:s.v T'), '2026-12-31 19:00:00.250 JST', 'converte fuso');
  Same(Carbon.Parse('2026-01-31').AddMonths.ToDateString, '2026-03-03', 'AddMonths goes past the end');
  Same(Carbon.Parse('2026-01-31').AddMonthsNoOverflow.ToDateString, '2026-02-28', 'AddMonthsNoOverflow');
  Same(Carbon.Parse('2024-02-29').AddYears.ToDateString, '2025-03-01', 'AddYears from a leap year');
  Same(Carbon.Parse('2026-03-15').SubMonths(15).ToDateString, '2024-12-15', 'SubMonths');
  Same(Carbon.Parse('2018-11-03 00:30').AddDays.ToIso8601, '2018-11-04T01:30:00-02:00', 'day that starts at 1 AM (daylight saving time)');
  C := Carbon.Parse('2026-07-15 13:45:10');
  Same(C.StartOfWeek.ToDateTimeString + ' ' + C.EndOfWeek.ToDateTimeString, '2026-07-13 00:00:00 2026-07-19 23:59:59', 'semana');
  Same(C.StartOfMonth.ToDateTimeString + ' ' + C.EndOfMonth.ToDateTimeString, '2026-07-01 00:00:00 2026-07-31 23:59:59', 'mes');
  Same(C.StartOfYear.ToDateString + C.EndOfYear.ToDateString + C.StartOfHour.ToTimeString, '2026-01-012026-12-3113:00:00', 'year and time');
  Same(C.TranslatedFormat('l, j \d\e F \d\e Y', 'pt_BR'), 'quarta-feira, 15 de julho de 2026', 'TranslatedFormat');
  Same(Carbon.CreateFromFormat('d/m/Y H:i', '31/12/2026 10:05').ToDateTimeString, '2026-12-31 10:05:00', 'CreateFromFormat');
  Raises(@BadDate, ECarbon, 'formato desconhecido');
  Raises(@ImpossibleDate, ECarbon, 'February 30');
  Raises(@BadFormat, ECarbon, 'dia 32');
  Raises(@BadTimeZone, ECarbon, 'time zone with a path');
  T := C;
  Ok(Abs(T - (EncodeDate(2026, 7, 15) + EncodeTime(13, 45, 10, 0))) < 1e-8, 'to TDateTime');
  D := T;
  Ok(D = C, 'from TDateTime');
  D := C.AddDays(40);
  SameInt(C.DiffInDays(D), 40, 'DiffInDays');
  SameInt(D.DiffInDays(C), -40, 'DiffInDays negativo');
  SameInt(C.DiffInMonths(D), 1, 'DiffInMonths');
  SameInt(Carbon.Parse('2026-01-31').DiffInMonths(Carbon.Parse('2026-02-28')), 1, 'DiffInMonths at the end of the month');
  Ok((C < D) and (D >= C) and C.Between(C, D) and C.IsSameDay(C.EndOfDay) and not C.IsWeekend, 'comparacoes');

  Carbon.SetTestNow(Carbon.Parse('2026-12-31 12:00:00'));
  Same(Carbon.Now.ToDateTimeString, '2026-12-31 12:00:00', 'relogio congelado');
  Same(Carbon.Now.SubDays(3).DiffForHumans('pt_BR'), 'há 3 dias', 'ha 3 dias');
  Same(Carbon.Now.AddHours(2).DiffForHumans('pt_BR'), 'em 2 horas', 'pt_BR future');
  Same(Carbon.Now.SubDays(40).DiffForHumans, '1 month ago', '1 month ago');
  Same(Carbon.Now.AddYears(2).DiffForHumans, '2 years from now', '2 years from now');
  Same(Carbon.Now.SubDays(10).DiffForHumans('pt_BR'), 'há 1 semana', 'ha 1 semana');
  Same(C.DiffForHumans(D, 'pt_BR'), '1 mês antes', 'pt_BR before');
  Same(D.DiffForHumans(C), '1 month after', '1 month after');
  Carbon.Travel(86400);
  Ok(Carbon.Parse('2027-01-01 11:59').IsPast and Carbon.Tomorrow.IsFuture and Carbon.Today.IsToday, 'Travel');
  SameInt(Carbon.Parse('1988-12-31').Age, 38, 'Age');
  Carbon.SetTestNow;
  Ok(Abs(Carbon.Now.Timestamp - Round((Now - 25569) * 86400)) < 86400, 'clock restored');
  Carbon.SetTimezone('UTC');
end;

procedure Numbers;
begin
  Same(Number.FileSize(1024) + '|' + Number.FileSize(1536, 1) + '|' + Number.FileSize(1024 * 1024 * 5) + '|' + Number.FileSize(0),
    '1 KB|1.5 KB|5 MB|0 B', 'FileSize');
  Same(Number.Percentage(10) + Number.Percentage(12.345, 2, 'pt_BR'), '10%12,34%', 'Percentage');
  Same(Number.Abbreviate(1500) + Number.Abbreviate(1230000, 2), '2K1.23M', 'Abbreviate');
  Same(Number.Ordinal(1) + Number.Ordinal(12) + Number.Ordinal(23) + Number.Ordinal(3, 'pt_BR'), '1st12th23rd3º', 'Ordinal');
  Same(Number.Currency(922337203685477.5807, 'BRL', 'pt_BR'), 'R$'#$C2#$A0'922.337.203.685.477,58', 'maior Currency');
end;

procedure Parallel(Index: Integer);
const
  Z: array[0..5] of string = ('America/New_York', 'Europe/Paris', 'Asia/Tokyo', 'America/Sao_Paulo', 'Asia/Dubai', '+05:30');
var
  I: Integer;
  S: string;
begin
  for I := 1 to 3000 do
  begin
    S := Carbon.Now(Z[(I + Index) mod 6]).ToIso8601 + Str.Slug('Ação ' + IntToStr(I)) + Str.Uuid7;
    if Length(S) < 60 then raise Exception.Create('ruim ' + S);
  end;
end;

begin
  BeginScope;
  Texts;
  Plurals;
  Vectors;
  Dates;
  Numbers;
  CasesVerified;
  Ok(InThreads(6, @Parallel), 'use in 6 threads');
  EndScope;
  Finish;
end.
