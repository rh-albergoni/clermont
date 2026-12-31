{ Clermont.Validation, Clermont.Validation.BR, Clermont.Validation.Db and Clermont.Regex. The database is optional: without DB_DATABASE, that part is skipped }
program test_validation;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Lang, Clermont.Regex, Clermont.Validation, Clermont.Validation.Compile,
  Clermont.Validation.Checks, Clermont.Validation.Files, Clermont.Validation.BR, Clermont.Db, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Validation.Db;

var
  Total, Failures: Integer;

procedure Check(Ok: Boolean; const Name: string);
begin
  Inc(Total);
  if Ok then Exit;
  Inc(Failures);
  WriteLn('FAILURE ', Name);
end;

procedure Same(const Got, Want, Name: string);
begin
  Check(Got = Want, Name + #10'  got:      ' + Got + #10'  expected: ' + Want);
end;

procedure Section(const Name: string);
begin
  WriteLn('ok ', Name, ' (', Total, ' checks so far)');
end;

function Data(const Json: string): TJson;
begin
  Result := ParseJson(Json);
end;

{ values for field f, in JSON, that must pass (Good) or fail (Wrong) }
procedure Each(const Rules, Good, Wrong: string);

  procedure Run(const List: string; Want: Boolean);
  var
    Value, Json: TJson;
    Line: string;
  begin
    if List = '' then Exit;
    BeginScope;
    Value := ParseJson('[' + List + ']').First;
    while Value <> nil do
    begin
      BeginScope;
      try
        Line := ObjectToJson(Value);
        Json := Data('{"f":' + Line + ',"other":"abc","n":5,"list":["a","b"],"d":"2026-06-15"}');
        try
          Check(TValidator.Make(Json, ['f', Rules]).Passes = Want, Rules + ' com ' + Line + ' should ' + BoolToStr(Want, 'pass', 'fail'));
        except
          on E: Exception do Check(False, Rules + ' com ' + Line + ': ' + E.ClassName + ' ' + E.Message);
        end;
      finally
        EndScope;
      end;
      Value := Value.Next;
    end;
    EndScope;
  end;

begin
  Run(Good, True);
  Run(Wrong, False);
end;

procedure OneRule(const Json: string; const Rules: array of string; Want: Boolean; const Name: string);
begin
  BeginScope;
  try
    try
      Check(TValidator.Make(Data(Json), Rules).Passes = Want, Name + ': ' + Json);
    except
      on E: Exception do Check(False, Name + ': ' + E.ClassName + ' ' + E.Message);
    end;
  finally
    EndScope;
  end;
end;

procedure Raises(const Rules: string; const Name: string);
begin
  BeginScope;
  try
    try
      TValidator.Make(Data('{"f":"x"}'), ['f', Rules]).Passes;
      Check(False, Name + ': should raise a programming error in ' + Rules);
    except
      on E: EValidationRule do Check(True, '');
      on E: ERegex do Check(True, '');
      on E: Exception do Check(False, Name + ': ' + E.ClassName);
    end;
  finally
    EndScope;
  end;
end;

function FixedNow: TDateTime;
begin
  Result := EncodeDate(2026, 6, 15) + 0.5;
end;

procedure SimpleRules;
begin
  Each('accepted', '"yes","on","1",1,true,"true"', '"no",0,false,null,"","x",2');
  Each('declined', '"no","off","0",0,false,"false"', '"yes",1,true,null,"","x"');
  Each('accepted_if:other,abc', '"1",true', '"no",null');
  Each('accepted_if:other,zzz', '"no",null', '');
  Each('declined_if:other,abc', '"0",false', '"yes",null');
  Each('alpha', '"abc","Action","漢字"', '"a b","a1","a-b",1');
  Each('alpha:ascii', '"abc"', '"ção","a1"');
  Each('alpha_dash', '"a-b_1ç",12', '"a b","a.b",1.5');
  Each('alpha_dash:ascii', '"a-b_1"', '"ç"');
  Each('alpha_num', '"abc1ç",12', '"a-b","a b"');
  Each('alpha_num:ascii', '"abc1"', '"ç1"');
  Each('array', '[],[1],{"a":1}', '"x",1,true,null');
  Each('array:a,b', '{"a":1},{"a":1,"b":2},{}', '{"c":1},{"a":1,"c":2},[1]');
  Each('array_keys:a', '{"a":1}', '{"b":1},"x"');
  Each('ascii', '"abc 123!"', '"ç",1');
  Each('base64', '"YWJj","YWI=","YQ=="', '"YWJ","YR==","****","a"');
  Each('between:2,4', '"ab","abcd","çãé",[1,2]', '"a","abcde",[1]');
  Each('numeric|between:2,4', '2,4,3.5,"3"', '1,5,"1.9","4.0001"');
  Each('boolean', 'true,false,0,1,"0","1"', '"true","yes",2,null,1.0');
  Each('bool', 'true', '"x"');
  Each('boolean:strict', 'true,false', '0,1,"1"');
  Each('contains:a,b', '["a","b","c"]', '["a"],"ab",[true]');
  Each('doesnt_contain:a,b', '["c"],[]', '["a"],"a"');
  Each('date', '"2026-01-31","2026/01/31","01/31/2026","31-01-2026","31.01.2026","2026-01-31 10:20","2026-01-31T10:20:30Z",' +
    '"2026-01-31T10:20:30.123-03:00","2028-02-29"', '"2026-02-29","2026-13-01","31/12/2026","tomorrow","now","x","10:20",20260131,true');
  Each('date_equals:2026-06-15', '"2026-06-15","15-06-2026"', '"2026-06-16"');
  Each('date_format:Y-m-d', '"2026-01-31"', '"2026-1-31","2026-02-30","31/01/2026","2026-01-31 ",1');
  Each('date_format:d/m/Y H:i', '"31/12/2026 23:59"', '"31/12/2026 24:00","31/12/2026"');
  Each('date_format:H:i,H:i:s', '"10:20","10:20:30"', '"10:2","25:00"');
  Each('date_format:"D, d M Y"', '"Thu, 31 Dec 2026"', '"Wed, 31 Dec 2026"');
  Each('date_format:h:i A', '"12:30 AM"', '"13:00 PM","00:10 AM"');
  Each('date_format:Y-m-d\TH:i:sP', '"2026-01-01T10:00:00-03:00"', '"2026-01-01T10:00:00Z"');
  Each('after:2026-01-01', '"2026-01-02"', '"2026-01-01","2025-12-31","x"');
  Each('after_or_equal:2026-01-01', '"2026-01-01"', '"2025-12-31"');
  Each('before:2026-01-01', '"2025-12-31"', '"2026-01-01","x"');
  Each('before_or_equal:2026-01-01', '"2026-01-01"', '"2026-01-02"');
  Each('after:today', '"2026-06-16","2026-06-15 00:00:01"', '"2026-06-15","2026-06-14"');
  Each('after:now', '"2026-06-15 12:00:01"', '"2026-06-15 11:59:59"');
  Each('before:tomorrow', '"2026-06-15"', '"2026-06-16"');
  Each('before_or_equal:-18 years', '"2008-06-15 11:00","1990-01-01"', '"2008-06-16"');
  Each('after:d', '"2026-06-16"', '"2026-06-15"');
  Each('date_format:d/m/Y|after:d', '"16/06/2026"', '"14/06/2026"');
  Each('decimal:2', '"1.50","0.05","-3.14",1.25', '"1.5","1","1.555","x",1');
  Each('decimal:0,2', '"1","1.5","1.55",3', '"1.555","1e2"');
  Each('different:other', '"x",1', '"abc"');
  Each('digits:3', '"007",123', '"12","1234","1.2","-12"');
  Each('digits_between:2,3', '"12",123', '1,"1234","a1"');
  Each('min_digits:2', '10,"123"', '1,"a","1.5"');
  Each('max_digits:2', '10,"1"', '100,"a"');
  Each('doesnt_start_with:a,b', '"xa",1', '"abc","b"');
  Each('doesnt_end_with:a,b', '"ax"', '"xa"');
  Each('starts_with:a,1', '"abc",12', '"xa",21,["a"]');
  Each('ends_with:c,1', '"abc",21', '"ca"');
  Each('email', '"a@b.com","a.b+c@d-e.org","é@café.com","\"a b\"@c.com","a@localhost","a@[1.2.3.4]"',
    '"a","a@","@b.com","a..b@c.com",".a@c.com","a.@c.com","a b@c.com","a@@c.com","a@-c.com","a@c-.com","a@c..com","a@c.com\n",1,true,["a@b.com"]');
  Each('email:strict', '"a@b.com"', '"\"a b\"@c.com","a@[1.2.3.4]"');
  Each('email:filter', '"a@b.com"', '"á@c.com","a@localhost","a@1.2"');
  Each('encoding:utf-8', '"ção"', '');
  Each('encoding:ascii', '"abc"', '"ção"');
  Each('enum:One,Two', '"One"', '"one","Three",1');
  Each('gt:3', '4,"5",3.1', '3,"2","abcd"');
  Each('gte:5', '5', '4.99');
  Each('lt:3', '2', '3');
  Each('lte:3', '3', '3.01');
  Each('gt:n', '6', '5,4,"abc"');
  Each('gt:other', '"abcd"', '"abc","ab",["a","b","c","d"]');
  Each('array|gt:list', '[1,2,3]', '[1,2]');
  Each('hex_color', '"#fff","#FFFFFF","#ffff","#12345678"', '"fff","#ff","#ggg","#fffff"');
  Each('in:a,1,"x,y"', '"a","1",1,"x,y"', '"b","A",["a"],2');
  Each('array|in:a,b', '["a"],["a","b"],[]', '["a","c"],[["a"]]');
  Each('not_in:a,1', '"b"', '"a",1,"1","1.0"');
  Each('in_array:list.*', '"a"', '"z",["a"]');
  Each('in_array_keys:a,b', '{"b":1},{"a":null}', '{"c":1},"x",[]');
  Each('integer', '1,-5,0,"42","-7","9223372036854775807"', '1.5,"1.0","007","x",true,"9223372036854775808"," 5","+5"');
  Each('integer:strict', '1', '"1",1.5');
  Each('ip', '"1.2.3.4","::1","2001:db8::1"', '"1.2.3.256","01.2.3.4","1.2.3","x",1,":::"');
  Each('ipv4', '"1.2.3.4"', '"::1"');
  Each('ipv6', '"::ffff:1.2.3.4","1:2:3:4:5:6:7:8"', '"1.2.3.4","1:2:3:4:5:6:7:8:9","1::2::3","fe80::1%eth0"');
  Each('json', '"{\"a\":1}","[]","1","null",5', '"{a:1}","[1",[1],null');
  Each('list', '[],[1,2]', '{"a":1},"x"');
  Each('lowercase', '"abc ção 1"', '"Abc","ÇÃO",1');
  Each('uppercase', '"ABC ÇÃO 1"', '"ABc","ção","STRAßE"');
  Each('mac_address', '"00:1B:44:11:3a:b7","00-1B-44-11-3A-B7","001B.4411.3AB7"', '"00:1B:44:11:3A","00:1B-44:11:3A:B7"');
  Each('max:3', '"abc","ção",[1,2,3],123', '"abcd",[1,2,3,4],1234');
  Each('min:3', '"abc",[1,2,3]', '"ab","çã",[1],null');
  Each('integer|max:3', '3,"3"', '4,"4"');
  Each('integer|min:3', '3', '2,-10');
  Each('size:3', '"abc",[1,2,3]', '"ab"');
  Each('numeric|size:3', '3,"3.0"', '"3.01"');
  Each('multiple_of:5', '10,"15",0,-5', '7,"x",5.5');
  Each('multiple_of:0.1', '0.3,1.1,"2.7"', '0.35');
  Each('multiple_of:0.01', '19.99,4.35,1.005e3', '0.001');
  Each('numeric', '1,1.5,"1.5","-1e3",".5"', '"x","1,5","0x1A","1 000",true,[1],"1e999"');
  Each('numeric:strict', '1,1.5', '"1"');
  Each('regex:/^[a-z]{2,3}$/', '"ab","abc"', '"a","abcd","AB","ab\n",["ab"]');
  Each('regex:/^(foo|bar)$/i|max:3', '"foo","BAR"', '"baz"');
  Each('not_regex:/\d/', '"abc"', '"a1",["x"]');
  Each('regex:/^(?=.*[A-Z])(?=.*\d).{4,}$/', '"abC1"', '"abc1","ABCD"');
  Each('required', '"x",0,false,[1],{"a":1},"0"', 'null,"","  ","\n",[],{}');
  Each('filled', '"x",0', '"",null,[]');
  Each('required_array_keys:a,b', '{"a":1,"b":null}', '{"a":1},"x"');
  Each('same:other', '"abc"', '"abd",null,1');
  Each('string', '"x",""', '1,true,null,[],{}');
  Each('timezone', '"America/Sao_Paulo","UTC"', '"america/sao_paulo","Foo",1');
  Each('timezone:America', '"America/Sao_Paulo"', '"Europe/Lisbon"');
  Each('ulid', '"01ARZ3NDEKTSV4RRFFQ69G5FAV"', '"81ARZ3NDEKTSV4RRFFQ69G5FAV","01ARZ3NDEKTSV4RRFFQ69G5FAU","x"');
  Each('url', '"http://a.com","https://a.com:8080/x?y=1&z[]=2#f","http://localhost","ftp://u:p@a.b/","http://[::1]/","http://action.com"',
    '"a.com","http://","http://a b.com","javascript://a.com","javascript:alert(1)","foo://a.com","http://a..com","http://a.com/%zz","http://a.com:x",1');
  Each('url:https', '"https://a.com"', '"http://a.com"');
  Each('uuid', '"550e8400-e29b-41d4-a716-446655440000"', '"550e8400e29b41d4a716446655440000","x","550e8400-e29b-41d4-a716-44665544000g"');
  Each('uuid:4', '"550e8400-e29b-41d4-a716-446655440000"', '"550e8400-e29b-11d4-a716-446655440000"');
  Each('uuid:nil', '"00000000-0000-0000-0000-000000000000"', '"550e8400-e29b-41d4-a716-446655440000"');
  Each('prohibited', 'null,"",[]', '"x",0');
  Each('nullable|integer', 'null,1,""', '"x"');
  Each('nullable|required', '"x"', 'null');
  Each(Rule.AnyOf(['string|email', 'string|alpha_dash|min:6']), '"a@b.com","abc_def"', '"abc","a b c d e f",1');
  Each(Rule.AnyOf(['integer|min:10', Rule.InList(['a|b', 'x,"y'])]), '10,"a|b","x,\"y"', '9,"a"');
  Each('||required||string|', '"x"', '1');
  Section('simple rules');
end;

procedure DependentRules;
begin
  OneRule('{}', ['f', 'required'], False, 'required absent');
  OneRule('{}', ['f', 'string|min:3|email'], True, 'a missing field only fails on an implicit rule');
  OneRule('{}', ['f', 'sometimes|required'], True, 'sometimes absent');
  OneRule('{"f":""}', ['f', 'sometimes|required'], False, 'sometimes present');
  OneRule('{}', ['f', 'filled'], True, 'filled absent');
  OneRule('{"f":null}', ['f', 'present'], True, 'present null');
  OneRule('{}', ['f', 'present'], False, 'present absent');
  OneRule('{"f":null}', ['f', 'missing'], False, 'missing present');
  OneRule('{}', ['f', 'missing'], True, 'missing absent');
  OneRule('{"a":1}', ['f', 'missing_if:a,1'], True, 'missing_if ok');
  OneRule('{"a":1,"f":2}', ['f', 'missing_if:a,1'], False, 'missing_if');
  OneRule('{"a":2,"f":2}', ['f', 'missing_unless:a,1'], False, 'missing_unless');
  OneRule('{"a":1,"f":2}', ['f', 'missing_unless:a,1'], True, 'missing_unless ok');
  OneRule('{"a":1,"f":2}', ['f', 'missing_with:a,b'], False, 'missing_with');
  OneRule('{"a":1,"f":2}', ['f', 'missing_with_all:a,b'], True, 'missing_with_all');
  OneRule('{"a":1,"b":null,"f":2}', ['f', 'missing_with_all:a,b'], False, 'missing_with_all with all');
  OneRule('{"a":1}', ['f', 'present_if:a,1'], False, 'present_if');
  OneRule('{"a":2}', ['f', 'present_unless:a,1'], False, 'present_unless');
  OneRule('{"a":2}', ['f', 'present_with:a'], False, 'present_with');
  OneRule('{"a":2}', ['f', 'present_with_all:a,b'], True, 'present_with_all');
  OneRule('{"a":"x"}', ['f', 'required_if:a,x,y'], False, 'required_if');
  OneRule('{"a":"z"}', ['f', 'required_if:a,x,y'], True, 'required_if with another value');
  OneRule('{"a":true}', ['f', 'required_if:a,true'], False, 'required_if with a boolean');
  OneRule('{"a":1}', ['f', 'required_if:a,true', 'a', 'boolean'], False, 'required_if with 1 and a boolean rule');
  OneRule('{"a":1}', ['f', 'required_if:a,true'], True, 'required_if with 1 without boolean');
  OneRule('{"a":null}', ['f', 'required_if:a,null'], False, 'required_if null');
  OneRule('{}', ['f', 'required_unless:a,null'], True, 'required_unless with null, absent');
  OneRule('{"a":"x"}', ['f', 'required_unless:a,y'], False, 'required_unless');
  OneRule('{"a":"on"}', ['f', 'required_if_accepted:a'], False, 'required_if_accepted');
  OneRule('{"a":"no"}', ['f', 'required_if_declined:a'], False, 'required_if_declined');
  OneRule('{"a":1}', ['f', 'required_with:a,b'], False, 'required_with');
  OneRule('{"a":""}', ['f', 'required_with:a,b'], True, 'required_with empty');
  OneRule('{"a":1}', ['f', 'required_with_all:a,b'], True, 'required_with_all');
  OneRule('{"a":1}', ['f', 'required_without:a,b'], False, 'required_without');
  OneRule('{"a":1}', ['f', 'required_without_all:a,b'], True, 'required_without_all');
  OneRule('{}', ['f', 'required_without_all:a,b'], False, 'required_without_all with none');
  OneRule('{"a":1,"f":"x"}', ['f', 'prohibited_if:a,1'], False, 'prohibited_if');
  OneRule('{"a":2,"f":"x"}', ['f', 'prohibited_unless:a,1'], False, 'prohibited_unless');
  OneRule('{"a":"yes","f":"x"}', ['f', 'prohibited_if_accepted:a'], False, 'prohibited_if_accepted');
  OneRule('{"a":0,"f":"x"}', ['f', 'prohibited_if_declined:a'], False, 'prohibited_if_declined');
  OneRule('{"a":"y","f":"x"}', ['f', 'prohibits:a,b'], False, 'prohibits');
  OneRule('{"a":"","f":"x"}', ['f', 'prohibits:a,b'], True, 'prohibits empty');
  OneRule('{"password":"x","password_confirmation":"x"}', ['password', 'confirmed'], True, 'confirmed');
  OneRule('{"password":"x"}', ['password', 'confirmed'], False, 'confirmed absent');
  OneRule('{"u":{"password":"x","password_confirmation":"x"}}', ['u.password', 'confirmed'], True, 'nested confirmed');
  OneRule('{"password":"x","again":"x"}', ['password', 'confirmed:again'], True, 'confirmed with a name');
  OneRule('{"i":"2026-01-02","f":"2026-01-01"}', ['f', 'after:i'], False, 'after another field');
  OneRule('{"i":"02/01/2026","f":"03/01/2026"}', ['i', 'date_format:d/m/Y', 'f', 'date_format:d/m/Y|after:i'], True, 'after with formats');
  OneRule('{"n":10,"m":9}', ['n', 'integer', 'm', 'integer|gt:n'], False, 'gt is numeric, not alphabetical');
  Section('dependents');
end;

procedure Wildcards;
var
  Validation: TValidator;
  Json: TJson;
begin
  BeginScope;
  Json := Data('{"items":[{"qty":1,"sub":[{"x":1},{"x":"b"}]},{"qty":0},"loose",{"name":"d"}],"tags":["a","b","a"],"m":{"p.q":{"v":1},"r":{}}}');
  Validation := TValidator.Make(Json, ['items', 'required|array', 'items.*.qty', 'required|integer|min:1', 'items.*.sub.*.x', 'integer',
    'tags.*', 'distinct', 'm.*.v', 'required']);
  Check(Validation.Fails, 'wildcards');
  Same(Validation.Errors.ToJson, '{"items.1.qty":["items.1.qty has to be 1 or more."],"items.2.qty":["items.2.qty is required."],' +
    '"items.3.qty":["items.3.qty is required."],"items.0.sub.1.x":["items.0.sub.1.x accepts whole numbers only."],' +
    '"tags.0":["tags.0 is repeated."],"tags.2":["tags.2 is repeated."],"m.r.v":["m.r.v is required."]}',
    'errors with a wildcard');
  Check(Validation.Errors.Has('items.*.qty'), 'Has with a wildcard');
  Check(Length(Validation.Errors.Get('items.*.qty')) = 3, 'Get with a wildcard');
  Same(Validation.Errors.First('tags.*'), 'tags.0 is repeated.', 'First with a wildcard');
  Check(Validation.Errors.Count = 7, 'Count');
  EndScope;

  OneRule('{"items":[{"a":1,"b":1},{"a":1,"b":2}]}', ['items.*.b', 'same:items.*.a'], False, 'same with a wildcard');
  OneRule('{"items":[{"a":1,"b":1},{"a":2,"b":2}]}', ['items.*.b', 'same:items.*.a'], True, 'same with a wildcard ok');
  OneRule('{"items":[{"t":"pf"},{"t":"pj"}]}', ['items.*.cpf', 'required_if:items.*.t,pf'], False, 'required_if with a wildcard');
  OneRule('{"items":[{"t":"pj"},{"t":"pj"}]}', ['items.*.cpf', 'required_if:items.*.t,pf'], True, 'required_if with a wildcard ok');
  OneRule('{"a":[{"i":1},{"i":2}],"b":[{"i":1},{"i":3}]}', ['a.*.i', 'same:b.*.i'], False, 'wildcard in another list');
  OneRule('{"a":[{"i":1},{"i":2}],"b":[{"i":1},{"i":2}]}', ['a.*.i', 'same:b.*.i'], True, 'wildcard in another list ok');
  OneRule('{"a":[["x","y"],["z"]]}', ['a.*.*', 'in:x,y,z'], True, 'two wildcards');
  OneRule('{"a":[["x","y"],["w"]]}', ['a.*.*', 'in:x,y,z'], False, 'two wildcards fail');
  OneRule('[{"n":1},{"n":"x"}]', ['*.n', 'integer'], False, 'wildcard at the root');
  OneRule('{"v1.0":"","v1":{"0":"x"}}', ['v1\.0', 'required'], False, 'escaped dot');
  OneRule('{"v1.0":"x"}', ['v1\.0', 'required'], True, 'escaped dot ok');
  OneRule('{"v1.0":"x"}', ['v1.0', 'required'], False, 'without the escape it goes into the object');
  OneRule('{"items":[{"q":"a"},{"q":"b"}]}', ['items.*.q', 'string', 'items.0.q', 'max:0'], False, 'extra rule on one item');
  OneRule('{"items":[{"q":50},{"q":2}]}', ['items.*.q', 'integer', 'items.0.q', 'max:100'], True, 'type comes from the other line');
  OneRule('{"items":{"a":{"q":1},"b":{"q":"x"}}}', ['items.*.q', 'integer'], False, 'wildcard on an object');
  OneRule('{"items":[]}', ['items.*.q', 'required'], True, 'empty list');
  OneRule('{"l":[1,"1"]}', ['l.*', 'distinct'], False, 'loose distinct');
  OneRule('{"l":[1,"1"]}', ['l.*', 'distinct:strict'], True, 'distinct strict');
  OneRule('{"l":["Action","ACTION"]}', ['l.*', 'distinct:ignore_case'], False, 'case-insensitive distinct');
  OneRule('{"l":["a","A"]}', ['l.*', 'distinct'], True, 'case-sensitive distinct');
  OneRule('{"a":["x"],"b":["y"]}', ['a.*', 'distinct', 'b.*', 'distinct'], True, 'same rule text on different fields');
  Section('wildcards');
end;

procedure Messages;
var
  Validation: TValidator;
  Pairs: TStringArray;
  E: EValidation;
  Id: TRuleId;
  Item, Text: string;
begin
  { every rule has a message in both languages }
  for Item in TStringArray(Lang.Available) do
  begin
    BeginScope;
    Lang.SetLocale(Item);
    for Id := rkAccepted to rkUuid do
      if not (Id in [rkExclude..rkExcludeWithout, rkPassword]) then
      begin
        Text := 'validation.' + RuleName(Id);
        if Id in SizeRules then Text := Text + '.string';
        Check(Trans(Text) <> Text, Item + ' without ' + Text);
      end;
    EndScope;
  end;

  BeginScope;
  Validation := Validator.Make(Data('{"name":"","age":3,"email":"x","kind":"cc","photos":[{"d":"x"},{"d":""}],"credit_card":""}'),
    ['name', 'required', 'age', 'integer|min:18', 'email', 'email', 'credit_card', 'required_if:kind,cc',
     'photos.*.d', 'required'],
    ['name.required', 'Tell us your name.', 'photos.*.d.required', 'Describe photo :position (index :index, :ordinal-position).'],
    ['age', 'age of the holder', 'kind', 'payment method']);
  Same(Validation.Errors.ToJson, '{"name":["Tell us your name."],"age":["age of the holder has to be 18 or more."],' +
    '"email":["email is not a valid e-mail."],"credit_card":["credit card is required because payment method is cc."],' +
    '"photos.1.d":["Describe photo 2 (index 1, 2nd)."]}', 'custom messages');
  try
    Validation.Validate;
    Check(False, 'Validate should raise EValidation');
  except
    on Failure: EValidation do
    begin
      Check(Failure.Status = 422, 'status 422');
      Same(Failure.Message, 'Tell us your name. (and 4 more errors)', 'summary');
      Check(Failure.ErrorsJson = Validation.Errors.ToJson, 'ErrorsJson');
      Check(Failure is EHttp, 'EValidation is an EHttp');
    end;
  end;
  EndScope;

  BeginScope;
  Lang.SetLocale('en');
  Validation := Validator.Make(Data('{"a":"","b":""}'), ['a', 'required', 'b', 'required']);
  Same(Validation.Errors.Summary, 'a is required. (and 1 more error)', 'English summary, 2 errors');
  Validation := Validator.Make(Data('{"a":"","b":"","c":""}'), ['a', 'required', 'b', 'required', 'c', 'required']);
  Same(Validation.Errors.Summary, 'a is required. (and 2 more errors)', 'English summary, 3 errors');
  Validation := Validator.Make(Data('{"firstName":""}'), ['firstName', 'required']);
  Same(Validation.Errors.First, 'first name is required.', 'camelCase becomes words');
  EndScope;

  { rule only, field only, :input, wildcard in the names and hostile text in the value }
  BeginScope;
  Validation := Validator.Make(Data('{"a":":attribute \"<b>\"","l":[{"q":0}]}'), ['a', 'integer|email', 'l.*.q', 'integer|min:1'],
    ['integer', 'Got :input.', 'a', 'Field a bad'], ['l.*.q', 'quantity of item :position']);
  Same(Validation.Errors.ToJson, '{"a":["Got :attribute \"<b>\".","Field a bad"],"l.0.q":["quantity of item 1 has to be 1 or more."]}',
    'message order and :input without a second replacement');
  EndScope;

  { language files: custom, attributes and values }
  Lang.AddLines('en', ['validation.custom.password.required', 'Provide a password!', 'validation.custom.items.*.sku.required', 'The SKU is missing',
    'validation.attributes.zip', 'ZIP code', 'validation.values.payment.cc', 'credit card']);
  BeginScope;
  Validation := Validator.Make(Data('{"payment":"cc","items":[{}]}'), ['password', 'required', 'zip', 'required', 'card', 'required_if:payment,cc',
    'items.*.sku', 'required', 'active', 'accepted_if:payment,cc,dd']);
  Same(Validation.Errors.ToJson, '{"password":["Provide a password!"],"zip":["ZIP code is required."],' +
    '"card":["card is required because payment is credit card."],"active":["active has to be accepted because payment is credit card."],' +
    '"items.0.sku":["The SKU is missing"]}', 'texts from the language file');
  EndScope;

  BeginScope;
  Validation := Validator.Make(Data('{"a":"x","b":true,"i":"2020-01-01","s":"abcdef","l":[1],"o":{"z":1}}'),
    ['a', 'same:b|in:m,n|starts_with:q,w', 'c', 'required_with:a,b|bail', 'd', 'required_if:b,true', 'i', 'after:2026-01-01',
     's', 'max:3|between:1,2', 'l', 'array|min:2', 'o', 'array_keys:a,b', 'e', 'required_unless:a,1,2']);
  Same(Validation.Errors.ToJson, '{"a":["a and b have to be the same.","a is not one of the accepted values.",' +
    '"a has to start with: q, w."],"c":["c is required together with a / b."],' +
    '"d":["d is required because b is true."],"i":["i has to be later than 2026-01-01."],' +
    '"s":["s takes 3 characters at most.","s takes from 1 to 2 characters."],"l":["l needs 2 items or more."],' +
    '"o":["o accepts these keys only: a, b."],"e":["e is required, except if a is one of: 1, 2."]}',
    'replacements');
  EndScope;

  Pairs := ['email', 'Already exists', 'email', 'Other', 'name', 'Bad'];
  E := EValidation.WithMessages(Pairs);
  Same(E.Message + E.ErrorsJson, 'Already exists (and 2 more errors){"email":["Already exists","Other"],"name":["Bad"]}', 'WithMessages');
  E.Free;
  Section('messages');
end;

type
  THooks = class
    Calls: Integer;
    function ManySets(Input, Item: TJson): Boolean;
    function IsEmail(Input, Item: TJson): Boolean;
    function Never(Input, Item: TJson): Boolean;
    procedure After(Validation: TValidator);
    function Texts: TStringArray;
  end;

function THooks.ManySets(Input, Item: TJson): Boolean;
var
  Count: Int64;
begin
  Result := (Input.Find('sets') <> nil) and Input.Find('sets').TryInt(Count) and (Count >= 100);
end;

function THooks.IsEmail(Input, Item: TJson): Boolean;
begin
  Result := (Item.Find('kind') <> nil) and (Item.Find('kind').AsString = 'email');
end;

function THooks.Never(Input, Item: TJson): Boolean;
begin
  Result := False;
end;

procedure THooks.After(Validation: TValidator);
begin
  Inc(Calls);
  if Validation.GetValue('a.b') <> nil then Validation.Errors.Add('a', 'After');
end;

function THooks.Texts: TStringArray;
begin
  Inc(Calls);
  Result := ['name.required', 'Late'];
end;

procedure Flow;
var
  Validation: TValidator;
  Hooks: THooks;

  function Clean(const Json: string; const Rules: array of string): string;
  begin
    BeginScope;
    try
      try
        Result := ObjectToJson(TValidator.Make(Data(Json), Rules).Validated);
      except
        on E: Exception do Result := E.ClassName + ': ' + E.Message;
      end;
    finally
      EndScope;
    end;
  end;

begin
  Same(Clean('{"a":1,"b":"x","c":null}', ['a', 'integer', 'c', 'nullable', 'z', 'string']), '{"a":1,"c":null}', 'validated only with a rule');
  Same(Clean('{"u":{"n":"x","admin":true},"o":1}', ['u.n', 'string']), '{"u":{"n":"x"}}', 'nested validated');
  Same(Clean('{"u":{"n":"x","admin":true}}', ['u', 'array', 'u.n', 'string']), '{"u":{"n":"x"}}', 'array with children: only the children');
  Same(Clean('{"u":{"n":"x","admin":true}}', ['u', 'array']), '{"u":{"n":"x","admin":true}}', 'array without children: whole');
  Same(Clean('{"i":[{"q":1,"x":2},{"q":3}],"t":["a","b"]}', ['i', 'array', 'i.*.q', 'integer', 't', 'array', 't.*', 'string']),
    '{"i":[{"q":1},{"q":3}],"t":["a","b"]}', 'validated on lists');
  Same(Clean('{"i":[]}', ['i', 'array', 'i.*.q', 'integer']), '{"i":[]}', 'empty list stays');
  Same(Clean('{"t":"pj","cpf":"x","n":"y"}', ['t', 'required', 'cpf', 'exclude_if:t,pj|required|digits:11', 'n', 'string']),
    '{"t":"pj","n":"y"}', 'exclude_if');
  Same(Clean('{"t":"pf","cpf":"x"}', ['t', 'required', 'cpf', 'exclude_unless:t,pj|required']), '{"t":"pf"}', 'exclude_unless');
  Same(Clean('{"a":1,"b":2}', ['a', 'integer', 'b', 'exclude_with:a']), '{"a":1}', 'exclude_with');
  Same(Clean('{"b":2}', ['b', 'exclude_without:a']), '{}', 'exclude_without');
  Same(Clean('{"i":[{"t":1,"v":9},{"t":2,"v":8}]}', ['i.*.t', 'integer', 'i.*.v', 'exclude_if:i.*.t,1|integer']),
    '{"i":[{"t":1},{"t":2,"v":8}]}', 'exclude with a wildcard');
  Same(Clean('{"u":{"a":1,"b":2}}', ['u', 'array:a,b', 'u.b', 'exclude']), '{"u":{"a":1}}', 'exclude removes it from inside the parent');
  Same(Clean('{"p":{"x":{"y":1}}}', ['p', 'exclude', 'p.x.y', 'string']), '{}', 'the child of an excluded field is not even validated');
  Same(Clean('{"a":1,"a":2}', ['a', 'integer']), '{"a":2}', 'duplicate key: the last one wins');
  Same(Clean('{"m":{"k":1,"k":2,"j":3}}', ['m.*', 'integer']), '{"m":{"k":2,"j":3}}', 'duplicate key with a wildcard');
  Same(Clean('{"v1.0":"x","v1":{"0":"y"}}', ['v1\.0', 'string']), '{"v1.0":"x"}', 'escaped dot in the result');
  Same(Clean('{"a":""}', ['a', 'required']), 'EValidation: a is required.', 'Validated with an error raises an exception');

  { the filtered list keeps the original position in Key }
  BeginScope;
  Validation := TValidator.Make(Data('{"i":[{"x":1},{"q":5}]}'), ['i.*.q', 'integer']);
  Same(ObjectToJson(Validation.Validated), '{"i":[{"q":5}]}', 'an item with nothing validated is dropped');
  Same(Validation.Validated.Find('i').First.Key, '1', 'original position');
  EndScope;

  BeginScope;
  Validation := TValidator.Make(Data('{"name":"Anna","email":"a@b.com","end":{"street":"R","num":5}}'),
    ['name', 'string', 'email', 'email', 'end.street', 'string', 'end.num', 'integer']);
  Same(ObjectToJson(Validation.Safe.Only(['name', 'end.num'])), '{"name":"Anna","end":{"num":5}}', 'Safe.Only');
  Same(ObjectToJson(Validation.Safe.AllExcept(['email', 'end.num'])), '{"name":"Anna","end":{"street":"R"}}', 'Safe.AllExcept');
  Same(ObjectToJson(Validation.Safe.Merge(['name', 'Beth', 'owner_id', 7, 'active', True, 'obs', nil]).All),
    '{"email":"a@b.com","end":{"street":"R","num":5},"name":"Beth","owner_id":7,"active":true,"obs":null}', 'Safe.Merge');
  Check(Validation.Safe.Has('end.street') and not Validation.Safe.Has('end.cep'), 'Safe.Has');
  EndScope;

  { bail, StopOnFirstFailure }
  BeginScope;
  Validation := TValidator.Make(Data('{"a":"x","b":"y"}'), ['a', 'bail|integer|min:5|email', 'b', 'integer|min:5']);
  Check((Length(Validation.Errors.Get('a')) = 1) and (Length(Validation.Errors.Get('b')) = 2), 'bail');
  Validation := TValidator.Make(Data('{"a":"x","b":"y"}'), ['a', 'integer|min:5', 'b', 'integer']).StopOnFirstFailure;
  Check(Validation.Errors.Has('a') and not Validation.Errors.Has('b'), 'StopOnFirstFailure');
  Validation := TValidator.Make(Data('{"a":""}'), ['a', 'required|filled|min:3']);
  Check(Validation.Errors.Count = 1, 'a failing implicit rule ends the field');
  EndScope;

  Hooks := THooks.Create;
  BeginScope;
  Validation := TValidator.Make(Data('{"sets":150}'), ['sets', 'required|integer']).Sometimes('reason', 'required|max:500', Hooks.ManySets);
  Check(Validation.Errors.Has('reason'), 'Sometimes');
  Validation := TValidator.Make(Data('{"sets":5}'), ['sets', 'required|integer']).Sometimes(['reason', 'cost'], 'required', Hooks.ManySets);
  Check(Validation.Passes, 'Sometimes false');
  Validation := TValidator.Make(Data('{"sets":5}'), ['sets', 'integer']).Sometimes('sets', 'min:10', True);
  Same(Validation.Errors.First, 'sets has to be 10 or more.', 'Sometimes adds to the field rules');
  Validation := TValidator.Make(Data('{"c":[{"kind":"email","v":"x"},{"kind":"tel","v":"x"}]}'), []).Sometimes('c.*.v', 'email', Hooks.IsEmail);
  Check(Validation.Errors.Has('c.0.v') and not Validation.Errors.Has('c.1.v'), 'Sometimes per item');
  Validation := TValidator.Make(Data('{"c":[{"kind":"tel","v":"x"},{"kind":"email","v":"a@b.com"}]}'), []).Sometimes('c.*.v', 'email', Hooks.IsEmail);
  Same(ObjectToJson(Validation.Validated), '{"c":[{"v":"a@b.com"}]}', 'Sometimes in the result');
  Validation := TValidator.Make(Data('{"c":[1,2]}'), ['c', 'array']).Sometimes('c.*', 'integer', Hooks.Never);
  Same(ObjectToJson(Validation.Validated), '{"c":[1,2]}', 'a false Sometimes does not empty the parent');

  Hooks.Calls := 0;
  Validation := TValidator.Make(Data('{"a":{"b":1}}'), ['a', 'array']).After(Hooks.After);
  Check(Validation.Fails and Validation.Fails and (Hooks.Calls = 1), 'After runs once');
  Same(Validation.Errors.First('a'), 'After', 'After adds an error');

  Hooks.Calls := 0;
  Validation := TValidator.Make(Data('{"name":"x"}'), ['name', 'required']);
  Validation.MessagesFrom := Hooks.Texts;
  Check(Validation.Passes and (Hooks.Calls = 0), 'MessagesFrom does not run without errors');
  Validation := TValidator.Make(Data('{}'), ['name', 'required']);
  Validation.MessagesFrom := Hooks.Texts;
  Same(Validation.Errors.First, 'Late', 'MessagesFrom');
  EndScope;
  Hooks.Free;

  BeginScope;
  Validation := TValidator.Make(Data('{"a":1,"x":2,"u":{"n":1,"m":2},"l":[{"q":1,"w":1}]}'), ['a', 'integer', 'u.n', 'integer', 'l', 'array', 'l.*.q', 'integer']).FailOnUnknownFields;
  Same(Validation.Errors.ToJson, '{"x":["x is not accepted here."],"u.m":["u.m is not accepted here."],"l.0.w":["l.0.w is not accepted here."]}',
    'FailOnUnknownFields');
  EndScope;
  Section('flow');
end;

type
  TUppercase = class(TRule)
  public
    procedure Validate(const Attribute: string; Value: TJson; Fail: TRuleFail); override;
  end;

  TGreaterThan = class(TRule)
  private
    FMin: Integer;
  public
    constructor Create(AMin: Integer); reintroduce;
    procedure Validate(const Attribute: string; Value: TJson; Fail: TRuleFail); override;
    class function Implicit: Boolean; override;
  end;

  TFull = class(TRule)
  public
    procedure Validate(const Attribute: string; Value: TJson; Fail: TRuleFail); override;
    class function Implicit: Boolean; override;
  end;

procedure TUppercase.Validate(const Attribute: string; Value: TJson; Fail: TRuleFail);
begin
  if UpperCase(Value.AsString) <> Value.AsString then Fail('The :attribute field must be uppercase (:param0).');
end;

constructor TGreaterThan.Create(AMin: Integer);
begin
  FMin := AMin;
end;

procedure TGreaterThan.Validate(const Attribute: string; Value: TJson; Fail: TRuleFail);
var
  Count: Int64;
begin
  if Value = nil then Fail('validation.required')
  else if not Value.TryInt(Count) or (Count <= FMin) then Fail('Too small in ' + Attribute);
end;

class function TGreaterThan.Implicit: Boolean;
begin
  Result := True;
end;

procedure TFull.Validate(const Attribute: string; Value: TJson; Fail: TRuleFail);
begin
  if (Value = nil) or (Validator.GetValue('owner') = nil) then Fail('Something is missing');
end;

class function TFull.Implicit: Boolean;
begin
  Result := True;
end;

function IsEven(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
var
  Count: Int64;
begin
  Result := Value.TryInt(Count) and not Odd(Count);
end;

procedure CustomRules;
var
  Validation: TValidator;
  Old: string;
begin
  Validator.Extend('shouting', TUppercase);
  Validator.Extend('full', TFull);
  Validator.Extend('even', IsEven, 'The :attribute field must be even.');
  BeginScope;
  Validation := Validator.Make(Data('{"a":"abc","l":["X","y"],"n":3}'), ['a', 'required|shouting:always', 'l.*', 'shouting', 'n', 'even', 'v', 'full']);
  Same(Validation.Errors.ToJson, '{"a":["The a field must be uppercase (always)."],"n":["The n field must be even."],"v":["Something is missing"],' +
    '"l.1":["The l.1 field must be uppercase (:param0)."]}', 'registered rules');
  Validation := Validator.Make(Data('{"n":3}'), ['n', 'integer|' + Rule.Use(TGreaterThan.Create(5)), 'm', Rule.Use(TGreaterThan.Create(1))]);
  Same(Validation.Errors.ToJson, '{"n":["Too small in n"],"m":["m is required."]}', 'rule objects');
  Validation := Validator.Make(Data('{"n":3}'), ['n', 'even'], ['n.even', 'Odd!']);
  Same(Validation.Errors.First, 'Odd!', 'custom message on an app rule');
  EndScope;
  { the object died with its scope: using the text later is a clear error, not an access violation }
  BeginScope;
  Old := Rule.Use(TGreaterThan.Create(5));
  EndScope;
  Raises(Old, 'freed object');
  Raises('@rule:999999', 'missing object');
  try
    Validator.Extend('email', IsEven);
    Check(False, 'framework rule name');
  except
    on E: EValidationRule do Check(True, '');
  end;
  Section('app rules');
end;

type
  TStatus = (stActive, stInactive, stPending);

procedure FluentRules;
var
  Id: Integer;

  function Text(const Content: string): string;
  begin
    Result := StringReplace(Content, #1, '~', [rfReplaceAll]);
  end;

  procedure Pass(const Json: string; const Rules: array of string; Want: Boolean);
  begin
    OneRule(Json, Rules, Want, 'fluent ' + Rules[1]);
  end;

begin
  Id := 15;
  Same(Text(Rule.Unique('customers', 'email').Ignore(Id).Where('company_id', 3).WhereNull('deleted_at')),
    'unique:"customers","email","~15","id","company_id","~=3","deleted_at","NULL"', 'Unique');
  Same(Text(Rule.Unique('customers')), 'unique:"customers",NULL,NULL,"id"', 'simple Unique');
  Same(Text(Rule.Exists('states', 'uf').WhereIn('country', ['BR', 5])), 'exists:"states","uf","country","~IBR'#31'5"', 'Exists');
  Same('required|' + Rule.Str.Min(3).Max(50).AlphaDash(True), 'required|string|min:3|max:50|alpha_dash:ascii', 'Str');
  Same(Rule.Numeric.Between(0.5, 9).Decimal(0, 2) + '|nullable', 'numeric|between:0.5,9|decimal:0,2|nullable', 'Numeric');
  Same(Rule.Int.Max(10) + '|' + Rule.InList(['a', 1, 'x"y|z']), 'integer|max:10|in:"a","1","x""y|z"', 'joining builders');
  Same(Rule.Date('d/m/Y').AfterToday.Before(EncodeDate(2030, 1, 2)), 'date_format:"d/m/Y"|after:today|before:"2030-01-02 00:00:00"', 'Date');
  Same(Rule.Enum(TypeInfo(TStatus)), 'enum:stActive,stInactive,stPending', 'Enum');
  Same(Rule.Enum(TypeInfo(TStatus)).Only([Ord(stActive), Ord(stPending)]), 'enum:stActive,stPending', 'Enum.Only');
  Same(Rule.Enum(TypeInfo(TStatus)).AllExcept([Ord(stActive)]), 'enum:stInactive,stPending', 'Enum.AllExcept');
  Same(Password.Min(8).Letters.MixedCase.Numbers.Symbols, 'string|min:8|password:letters,mixed,numbers,symbols', 'Password');
  Same(Password.Defaults, 'string|min:8', 'Password.Defaults');
  Same(Rule.FileTypes(['pdf', 'image/*']).Max('10mb'), 'file|mimetypes:"image/*"|mimes:"pdf"|max:10000', 'FileTypes');
  Same(Rule.Image.Min(1).Max(100).Dimensions(Rule.Dimensions.MaxWidth(1000).Ratio(3 / 2)),
    'file|image|dimensions:max_width=1000,ratio=1.5|between:1,100', 'Image');
  Same(Rule.Email.Strict.ValidateMxRecord, 'email:strict,dns', 'Email');
  Same(Rule.Email, 'email', 'simple Email');
  Same(Rule.All(['required', Rule.RequiredIf(False), Rule.Str.Max(5)]), 'required|string|max:5', 'All');
  Same(Rule.When(True, 'a', 'b') + Rule.When(False, 'a', 'b') + Rule.RequiredUnless(False), 'abrequired', 'When');
  Pass('{"f":"stActive"}', ['f', Rule.Enum(TypeInfo(TStatus))], True);
  Pass('{"f":"Active"}', ['f', Rule.Enum(TypeInfo(TStatus))], False);
  Pass('{"f":"x\"y|z"}', ['f', 'required|' + Rule.InList(['a', 'x"y|z'])], True);
  Pass('{"f":"x"}', ['f', 'required|' + Rule.NotInList(['a', 'x'])], False);
  Pass('{"f":["a"]}', ['f', Rule.Contains(['a', 'b'])], False);
  Pass('{"f":"a|b"}', ['f', Rule.Regex('/^a\|b$/') + '|max:3'], True);
  Pass('{"f":"2026-06-16"}', ['f', Rule.Date.AfterToday], True);
  Pass('{}', ['f', Rule.RequiredIf(Id = 15)], False);
  { a badly written rule is a programming error, never a 422 }
  Raises('does_not_exist', 'unknown rule');
  Raises('min', 'no argument');
  Raises('min:abc', 'invalid number');
  Raises('between:1', 'too few arguments');
  Raises('regex:^a$', 'regex without a delimiter');
  Raises('regex:/(/', 'invalid regex');
  Raises('regex:/(a)\1/', 'reference');
  Raises('regex:/(?<=a)b/', 'lookbehind');
  Raises('date_format:Y-m-d e', 'unsupported format');
  Raises('email:spoof', 'e-mail mode');
  Raises('in:"a', 'quotes');
  Raises('uuid:9', 'version');
  Raises('encoding:utf-99', 'encoding');
  Raises(':x', 'no name');
  Section('fluent constructors');
end;

function Leaked(const APassword: string; Threshold: Integer): Boolean;
begin
  Result := (APassword <> 'Password#123') or (Threshold >= 3);
end;

function CurrentOk(const APassword, Guard: string): Boolean;
begin
  Result := (APassword = 'current') and (Guard = 'api');
end;

function FakeLookup(const Host: string; Kind: TDnsKind): Boolean;
begin
  Result := (Host = 'exists.com') and ((Kind = dnsMail) or (Kind = dnsAddress));
end;

procedure Hooks;
var
  Validation: TValidator;
begin
  Each(Password.Min(8).Letters.MixedCase.Numbers.Symbols, '"Password#123","Café ñ 1é"', '"password#123","Password1234","Sen#1","PASSWORD#123","Password####",12345678');
  BeginScope;
  Validation := Validator.Make(Data('{"s":"abc"}'), ['s', Password.Min(4).MixedCase.Numbers.Symbols]);
  Same(Validation.Errors.ToJson, '{"s":["s needs 4 characters or more.","s needs both uppercase and lowercase letters.",' +
    '"s needs a number.","s needs a symbol."]}', 'password messages');
  EndScope;
  Raises(Password.Min(1).Uncompromised, 'missing leak hook');
  Raises('current_password', 'missing current password hook');
  UncompromisedVerifier := Leaked;
  CurrentPasswordVerifier := CurrentOk;
  DnsLookup := FakeLookup;
  Each(Password.Min(1).Uncompromised, '"x"', '"Password#123"');
  Each(Password.Min(1).Uncompromised(3), '"Password#123"', '');
  Each('current_password:api', '"current"', '"x",1');
  Each('email:dns', '"a@exists.com"', '"a@no.com"');
  Each('active_url', '"http://exists.com/x"', '"http://no.com","x","http://1.2.3.4"');
  Validator.FakeDnsLookups;
  Each('active_url', '"http://any.com"', '"nothing"');
  Validator.FakeDnsLookups(False);
  UncompromisedVerifier := nil;
  CurrentPasswordVerifier := nil;
  DnsLookup := nil;
  Section('password, DNS and hooks');
end;

procedure Brazil;
begin
  Each('cpf', '"52998224725","529.982.247-25"', '"52998224724","11111111111","529982247-25","529.982.24725",52998224725,"5299822472"," 52998224725","5299822472a"');
  Each('cnpj', '"11222333000181","11.222.333/0001-81","12ABC34501DE35","12.ABC.345/01DE-35"',
    '"11222333000180","00000000000000","12ABC34501DE34","12abc34501de35","11222333/0001-81","12ABC34501DE3A"');
  Each('cpf_or_cnpj', '"52998224725","12ABC34501DE35"', '"123"');
  Each('cep', '"01310-100","01310100"', '"1310100","01310_100","00000-000",1310100');
  Each('phone_br', '"11912345678","(11) 91234-5678","+55 11 91234-5678","5511912345678","1131234567","(19) 3841-0000"',
    '"912345678","10912345678","11812345678","1171234567","11 9123","abc","+1 11 91234-5678"');
  Each('mobile_br', '"(19) 99123-4567"', '"1938410000"');
  Each('uf', '"SP","DF"', '"sp","XX","S"');
  Each('plate_br', '"ABC1234","ABC-1234","ABC1D23"', '"abc1234","AB12345","ABC-1D23","ABC1Z23","ABC12345"');
  Each('pix_key', '"52998224725","11222333000181","12ABC34501DE35","+5511912345678","a@b.com","550e8400-e29b-41d4-a716-446655440000"',
    '"529.982.247-25","11912345678","+55 11912345678","x","a@"');
  Section('Brazilian rules');
end;

function Be32(Value: Cardinal): string;
begin
  Result := Chr(Value shr 24) + Chr((Value shr 16) and 255) + Chr((Value shr 8) and 255) + Chr(Value and 255);
end;

function Le(Value: Cardinal; Count: Integer): string;
begin
  Result := '';
  while Count > 0 do
  begin
    Result := Result + Chr(Value and 255);
    Value := Value shr 8;
    Dec(Count);
  end;
end;

function Png(Width, Hash: Integer): string;
begin
  Result := #$89'PNG'#13#10#26#10 + Be32(13) + 'IHDR' + Be32(Width) + Be32(Hash) + #8#6#0#0#0;
end;

function Jpeg(Width, Hash: Integer): string;
begin
  Result := #$FF#$D8#$FF#$E0#0#16'JFIF'#0#1#1#0#0#1#0#1#0#0 + #$FF#$C0#0#17#8 + Chr(Hash shr 8) + Chr(Hash and 255) + Chr(Width shr 8) + Chr(Width and 255) +
    #3#1#1#0#2#1#1#3#1#1;
end;

function Upload(const Field, Name, Content: string): TUploadedFile;
begin
  Result := TUploadedFile.Create;
  Result.Field := Field;
  Result.ClientName := Name;
  Result.ClientMime := 'lie/total';
  Result.Content := Content;
end;

procedure FileRules;
var
  Width, Hash: Int64;
  Validation: TValidator;

  procedure Fails(const Name, Content, Rules: string; Want: Boolean);
  var
    CurrentValidation: TValidator;
    UploadedFiles: TUploadedFiles;
  begin
    BeginScope;
    try
      CurrentValidation := TValidator.Make(Data('{}'), ['a', Rules]);
      UploadedFiles := [Upload('a', Name, Content)];
      CurrentValidation.Files := UploadedFiles;
      Check(CurrentValidation.Passes = Want, 'file ' + Name + ' com ' + Rules);
    finally
      EndScope;
    end;
  end;

begin
  Check(ImageSize(Png(640, 480), Width, Hash) and (Width = 640) and (Hash = 480), 'PNG');
  Check(ImageSize(Jpeg(300, 200), Width, Hash) and (Width = 300) and (Hash = 200), 'JPEG');
  Check(ImageSize('GIF89a' + Le(320, 2) + Le(240, 2), Width, Hash) and (Width = 320) and (Hash = 240), 'GIF');
  Check(ImageSize('BM' + Le(0, 12) + Le(40, 4) + Le(50, 4) + Le(Cardinal(-60), 4), Width, Hash) and (Width = 50) and (Hash = 60), 'BMP');
  Check(ImageSize('RIFF' + Le(0, 4) + 'WEBPVP8X' + Le(10, 4) + Le(0, 4) + Le(799, 3) + Le(599, 3), Width, Hash) and (Width = 800) and (Hash = 600), 'WebP VP8X');
  Check(ImageSize('RIFF' + Le(0, 4) + 'WEBPVP8L' + Le(10, 4) + #$2F + Le(99 or (49 shl 14), 4) + 'xxxxx', Width, Hash) and (Width = 100) and (Hash = 50), 'WebP VP8L');
  Check(ImageSize('RIFF' + Le(0, 4) + 'WEBPVP8 ' + Le(10, 4) + 'xxx'#$9D#$01#$2A + Le(70, 2) + Le(30, 2), Width, Hash) and (Width = 70) and (Hash = 30), 'WebP VP8');
  { truncated and malformed }
  Check(not ImageSize(Copy(Png(1, 1), 1, 20), Width, Hash), 'truncated PNG');
  Check(not ImageSize(#$FF#$D8#$FF, Width, Hash), 'truncated JPEG');
  Check(not ImageSize(#$FF#$D8#$FF#$E0#0#0#0#0#0#0#0#0#0#0#0#0, Width, Hash), 'JPEG with a zero-size block');
  Check(not ImageSize('', Width, Hash), 'empty');

  Fails('a.png', Png(100, 100), 'required|file|image|mimes:png,jpg|mimetypes:image/png|extensions:png', True);
  Fails('a.jpg', Jpeg(100, 100), 'mimes:jpeg', True);
  Fails('photo.png', 'plain text', 'image', False);
  Fails('photo.txt', Png(1, 1), 'mimes:png', True);
  Fails('photo.txt', Png(1, 1), 'extensions:png', False);
  Fails('photo.php', Png(1, 1), 'image', False);
  Fails('a.png', Png(1, 1), 'mimetypes:image/*', True);
  Fails('a.pdf', '%PDF-1.7', 'mimes:pdf', True);
  Fails('a.svg', '<svg xmlns="x"/>', 'image', False);
  Fails('a.svg', '<svg xmlns="x"/>', 'image:allow_svg|dimensions:min_width=5', True);
  Fails('a.csv', 'a;b'#13#10'1;2', 'mimes:csv', True);
  Fails('a.json', '{}', 'mimes:csv', False);
  Fails('a.txt', '<?php system("x");', 'mimes:txt', False);
  Fails('a.docx', 'PK'#3#4 + StringOfChar(#0, 26) + '[Content_Types].xml word/document.xml', 'mimes:docx', True);
  Fails('a.xlsx', 'PK'#3#4 + StringOfChar(#0, 26) + '[Content_Types].xml xl/workbook.xml', 'mimes:docx', False);
  Fails('a.bin', StringOfChar('x', 2048), 'max:2|min:2|size:2|between:1,2', True);
  Fails('a.bin', StringOfChar('x', 2049), 'max:2', False);
  Fails('a.bin', StringOfChar('x', 512), 'size:0.5', True);
  Fails('a.png', Png(100, 200), 'dimensions:min_width=100,max_height=200,ratio=1/2', True);
  Fails('a.png', Png(100, 200), 'dimensions:ratio=1', False);
  Fails('a.png', Png(100, 200), 'dimensions:width=101', False);
  Fails('a.png', Png(300, 200), 'dimensions:min_ratio=1/2,max_ratio=3/2', True);
  Fails('a.png', Png(400, 200), 'dimensions:max_ratio=3/2', False);
  Fails('a.png', Png(1, 1), 'string', False);
  Fails('a.png', Png(1, 1), 'email', False);
  OneRule('{"a":"x"}', ['a', 'file'], False, 'text is not a file');
  OneRule('{"a":{"tmp_name":"/etc/passwd","size":1}}', ['a', 'image'], False, 'object is not a file');

  BeginScope;
  Validation := TValidator.Make(Data('{"name":"x","doc":{"kind":"rg"}}'), ['name', 'required', 'photos', 'required|array|max:1', 'photos.*', 'image',
    'doc.kind', 'required', 'doc.front', 'required|max:1']);
  Validation.Files := [Upload('photos[]', '1.png', Png(1, 1)), Upload('photos[]', '2.png', 'nothing'), Upload('doc[front]', 'f.txt', StringOfChar('x', 3000))];
  Same(Validation.Errors.ToJson, '{"photos":["photos takes 1 items at most."],"doc.front":["doc.front can weigh 1 KB at most."],' +
    '"photos.1":["Send an image in photos.1."]}', 'nested files');
  Validation := TValidator.Make(Data('{}'), ['a', 'file']);
  Validation.Files := [Upload('a', 'x.txt', 'hi')];
  Check((Validation.Validated.Find('a') is TUploadedValue) and (TUploadedValue(Validation.Validated.Find('a')).UploadedFile.Content = 'hi'), 'file in Validated');
  Same(ObjectToJson(Validation.Validated), '{"a":"x.txt"}', 'file in JSON');
  EndScope;
  Section('files');
end;

procedure RegexEngine;

  procedure Matches(const Pattern, Text: string; Want: Boolean);
  var
    Regex: TRegex;
  begin
    Regex := TRegex.Create(Pattern);
    try
      Check((Regex.Match(Text) = rmYes) = Want, 'regex ' + Pattern + ' on ' + Text);
    finally
      Regex.Free;
    end;
  end;

var
  Started: QWord;
  NewPattern: TRegex;
begin
  Matches('/abc/', 'xxabcxx', True);
  Matches('/^abc/', 'xabc', False);
  Matches('/a.c/', 'a'#10'c', False);
  Matches('/a.c/s', 'a'#10'c', True);
  Matches('/^b$/m', 'a'#10'b'#10'c', True);
  Matches('/^a{2,3}$/', 'aaaa', False);
  Matches('/^a{2,}$/', 'aaaa', True);
  Matches('/^(ab){2}$/', 'abab', True);
  Matches('/^(a|b)*c?$/', 'abab', True);
  Matches('/^(a*)*$/', 'aaa', True);
  Matches('/^(a*)*$/', 'aab', False);
  Matches('/^a??b+?$/', 'abbb', True);
  Matches('/^[^a-c]+$/', 'xyz', True);
  Matches('/^[^a-c]+$/', 'xaz', False);
  Matches('/^[]a]+$/', ']a', True);
  Matches('/^[a\-z]+$/', 'a-z', True);
  Matches('/^[\w.-]+$/', 'a.b-c_1', True);
  Matches('/^[[:alpha:]]+$/', 'abC', True);
  Matches('/^\d+$/', '12٣', False);
  Matches('/^\d+$/u', '12٣', True);
  Matches('/^\w+$/', 'café', False);
  Matches('/^\w+$/u', 'café', True);
  Matches('/^\p{Lu}\p{Ll}+$/u', 'Action', True);
  Matches('/^\PL+$/u', '123', True);
  Matches('/^ÇÃO$/iu', 'ção', True);
  Matches('/^.$/', 'é', True);
  Matches('/^\x41\x{E9}$/', 'Aé', True);
  Matches('/\bcat\b/', 'a cat b', True);
  Matches('/\bcat\b/', 'concat', False);
  Matches('/^(?!admin)\w+$/', 'admin1', False);
  Matches('/^(?!admin)\w+$/', 'user', True);
  Matches('/^(?=.{8,}$)(?=.*\d)[a-z\d]+$/', 'abcdefg1', True);
  Matches('/^(?i:ab)c$/', 'ABc', True);
  Matches('/^(?i:ab)c$/', 'ABC', False);
  Matches('/^(?<year>\d{4})$/', '2026', True);
  Matches('#^a/b$#', 'a/b', True);
  Matches('/^ a b # comment'#10'c $/x', 'abc', True);
  Matches('/^a$/', 'a'#10, False);
  Matches('/^{a}$/', '{a}', True);
  Matches('/^(|a)$/', '', True);
  Matches('/^a|b$/', 'ax', True);
  NewPattern := TRegex.Create('/^a$/');
  Check(NewPattern.Match('a'#$FF) <> rmYes, 'invalid UTF-8');
  NewPattern.Free;
  { the classic hanging cases }
  Started := GetTickCount64;
  Matches('/^(a+)+$/', StringOfChar('a', 200000) + '!', False);
  Matches('/^(a|aa)+$/', StringOfChar('a', 200000) + '!', False);
  Matches('/^(.*)*x$/', StringOfChar('a', 100000), False);
  Matches('/(x+x+)+y/', StringOfChar('x', 100000), False);
  Matches('/^([a-zA-Z0-9]+\s?)*$/', StringOfChar('a', 100000) + '!', False);
  Matches('/(?=(a+))a*b\w*(?=(a+))c/', StringOfChar('a', 20000), False);
  Matches('/^(((a{0,30}){0,20}){0,10})$/', StringOfChar('a', 50000) + '!', False);
  Check(GetTickCount64 - Started < 10000, 'hostile regexes in bounded time: ' + IntToStr(GetTickCount64 - Started) + ' ms');
  WriteLn('   hostile regexes: ', GetTickCount64 - Started, ' ms');
  Section('regular expressions');
end;

procedure Hostile;
var
  StringBuilder: TStringBuilder;
  I: Integer;
  Validation: TValidator;
  Before: Integer;

  procedure Timed(const Name: string; const Json: string; const Rules: array of string; Limit: Integer);
  var
    Data: TJson;
    Start: QWord;
    Text: string;
  begin
    BeginScope;
    Data := ParseJson(Json);
    Start := GetTickCount64;
    Validation := TValidator.Make(Data, Rules);
    if Validation.Passes then Text := ObjectToJson(Validation.Validated) else Text := Validation.Errors.ToJson;
    Start := GetTickCount64 - Start;
    Check(Start < QWord(Limit), Name + ' took too long: ' + IntToStr(Start) + ' ms');
    WriteLn('   ', Name, ': ', Start, ' ms, ', Length(Text), ' bytes');
    EndScope;
  end;

  function Repeat_(const Item: string; Count: Integer): string;
  var
    K: Integer;
  begin
    StringBuilder.Clear;
    for K := 1 to Count do
    begin
      if K > 1 then StringBuilder.Append(',');
      StringBuilder.Append(StringReplace(Item, '%', IntToStr(K), [rfReplaceAll]));
    end;
    Result := StringBuilder.ToString;
  end;

begin
  StringBuilder := TStringBuilder.Create;
  Timed('300 thousand distinct items', '{"l":[' + Repeat_('%', 300000) + ']}', ['l', 'array', 'l.*', 'integer|distinct'], 6000);
  Timed('300 thousand repeated items', '{"l":[' + Repeat_('1', 300000) + ']}', ['l.*', 'distinct'], 6000);
  Timed('50 thousand pairs in crossed lists', '{"a":[' + Repeat_('{"i":%}', 50000) + '],"b":[' + Repeat_('{"i":%}', 50000) + ']}',
    ['a.*.i', 'same:b.*.i|required_with:b.*.i'], 6000);
  Timed('object with 100 thousand keys', '{"o":{' + Repeat_('"k%":%', 100000) + '}}', ['o.*', 'integer'], 6000);
  Timed('100 thousand equal keys', '{"o":{' + Repeat_('"k":%', 100000) + '}}', ['o.*', 'integer'], 6000);
  Timed('crossed objects with 50 thousand keys', '{"a":{' + Repeat_('"k%":%', 50000) + '},"b":{' + Repeat_('"k%":%', 50000) + '}}',
    ['a.*', 'same:b.*'], 6000);
  Timed('100 thousand items with exclude', '{"l":[' + Repeat_('{"t":1,"v":2}', 100000) + ']}', ['l.*.t', 'integer', 'l.*.v', 'exclude_if:l.*.t,1'], 6000);
  Timed('5 MB text', '{"f":"' + StringOfChar('a', 5000000) + '"}',
    ['f', 'string|alpha|lowercase|email|url|ip|date|uuid|json|regex:/^(a+)+b$/|max:10'], 6000);
  Timed('1 MB number', '{"f":' + StringOfChar('9', 1000000) + '}', ['f', 'numeric|integer|min:1|multiple_of:7|decimal:2|digits:5'], 6000);

  { a huge key must not be copied for each item }
  for I := 1 to 3 do
    Timed('1 MB key with 50 thousand children (' + IntToStr(I) + ')', '{"m":{"' + StringOfChar('k', 1000000) + '":{' + Repeat_('"%":1', 50000) + '}}}',
      ['m.*.*', TStringArray.Create('string', 'cpf|required_with:m.*.x', 'exclude_if:m.*.x,null|exclude')[I - 1]], 6000);
  Timed('regex with lookahead on 300 texts', '{"l":[' + Repeat_('"' + StringOfChar('a', 3000) + '"', 300) + ']}', ['l.*', 'regex:/(?=(a+))a*b/'], 6000);

  { whole list wrong: the response stops at the limit }
  BeginScope;
  Validation := TValidator.Make(Data('{"l":[' + Repeat_('"x"', 100000) + ']}'), ['l.*', 'integer']);
  Check(Validation.Errors.Count = MaxValidationErrors, 'message limit');
  EndScope;

  { numbers at the limits }
  Each('numeric|max:100', '1e2,"1e-400"', '1e400,1e308,"1e999999999"');
  Each('numeric|min:0.1', '0.1,0.10000000000000000000000001', '0.09999999999999999999999999');
  Each('integer|max:9007199254740992', '9007199254740992', '9007199254740993');

  { invalid bytes: the JSON body is rejected earlier, but a form or query string can carry them }
  BeginScope;
  Validation := TValidator.Make(Obj(['f', 'a'#$C3, 'g', #$ED#$A0#$80]), ['f', 'regex:/^a/|not_regex:/zzz/|alpha|email', 'g', 'alpha_num|encoding:utf-8']);
  Check(Validation.Errors.Has('f') and Validation.Errors.Has('g'), 'invalid UTF-8');
  EndScope;

  { the cache only grows with literals from the program }
  BeginScope;
  TValidator.Make(Data('{"f":1}'), ['f', 'integer|max:999', 'x', 'nullable']).Passes;
  EndScope;
  Before := RuleCacheCount;
  for I := 1 to 20000 do
  begin
    BeginScope;
    if not TValidator.Make(Data('{"f":1}'), ['f', 'integer|max:' + IntToStr(I), 'field' + IntToStr(I), 'nullable']).Passes then Check(False, 'dynamic');
    EndScope;
  end;
  Check(RuleCacheCount = Before, 'cache grew with dynamic text: ' + IntToStr(RuleCacheCount - Before));
  for I := 1 to 1000 do
  begin
    BeginScope;
    if TValidator.Make(Data('{"f":1}'), ['f', 'integer|min:2']).Passes then Check(False, 'literal');
    EndScope;
  end;
  Check(RuleCacheCount <= Before + 1, 'literal stored once');
  StringBuilder.Free;
  Section('hostile input');
end;

type
  TWorker = class(TThread)
  public
    Bad: Integer;
    Id: Integer;
    procedure Execute; override;
  end;

procedure TWorker.Execute;
var
  I: Integer;
  Validation: TValidator;
begin
  try
    for I := 1 to 4000 do
    begin
      BeginScope;
      if Odd(Id) then Lang.SetLocale('pt_BR');
      Validation := TValidator.Make(ParseJson('{"name":"","email":"x","cpf":"52998224725","l":[1,2,2],"n":' + IntToStr(I) + '}'),
        ['name', 'required|max:10', 'email', 'required|email|regex:/^[a-z]+@/', 'cpf', 'cpf', 'l.*', 'distinct', 'n', 'integer|min:' + IntToStr(I)]);
      if Validation.Errors.Count <> 5 then Inc(Bad);
      if Odd(Id) <> (Pos('O campo ', Validation.Errors.First) = 1) then Inc(Bad);
      EndScope;
    end;
  except
    on E: Exception do Inc(Bad, 1000);
  end;
  ReleaseThreadScope;
end;

procedure Threads;
var
  Workers: array[0..7] of TWorker;
  I, Bad: Integer;
begin
  Bad := 0;
  for I := 0 to High(Workers) do
  begin
    Workers[I] := TWorker.Create(True);
    Workers[I].Id := I;
  end;
  for I := 0 to High(Workers) do Workers[I].Start;
  for I := 0 to High(Workers) do
  begin
    Workers[I].WaitFor;
    Inc(Bad, Workers[I].Bad);
    Workers[I].Free;
  end;
  Check(Bad = 0, '8 threads: ' + IntToStr(Bad) + ' wrong results');
  Section('8 threads in parallel');
end;

var
  Queries: Integer;

procedure CountQuery(const QueryExecuted: TQueryExecuted);
begin
  Inc(Queries);
end;

procedure Database;
var
  Validation: TValidator;
  Item: string;
  I: Integer;

  procedure Costs(const Json: string; const Rules: array of string; Want: Boolean; Limit: Integer);
  begin
    Queries := 0;
    OneRule(Json, Rules, Want, 'database ' + Rules[1]);
    Check(Queries <= Limit, 'database ' + Rules[1] + ': ' + IntToStr(Queries) + ' queries');
  end;

begin
  if GetEnvironmentVariable('DB_DATABASE') = '' then
  begin
    WriteLn('-- database skipped: set DB_DATABASE');
    Exit;
  end;
  Db.ConfigureFromEnv;
  Db.Execute('DROP TABLE IF EXISTS v_customers');
  Db.Execute('CREATE TABLE v_customers (id INT PRIMARY KEY, email VARCHAR(100), company_id INT, deleted_at DATETIME NULL, UNIQUE (email))');
  Db.Execute('INSERT INTO v_customers VALUES (1, ''anna@x.com'', 1, NULL), (2, ''beth@x.com'', 1, ''2026-01-01''), (3, ''O''''Hara'', 2, NULL)');
  Db.Listen(CountQuery);

  Costs('{"email":"anna@x.com"}', ['email', 'unique:v_customers'], False, 1);
  Costs('{"email":"fresh@x.com"}', ['email', 'unique:v_customers'], True, 1);
  Costs('{"e":"anna@x.com"}', ['e', 'unique:v_customers,email,1'], True, 1);
  Costs('{"e":"anna@x.com"}', ['e', 'unique:v_customers,email,2,id'], False, 1);
  Costs('{"e":"anna@x.com","id":1}', ['e', 'unique:v_customers,email,[id]'], True, 1);
  Costs('{"e":"beth@x.com"}', ['e', Rule.Unique('v_customers', 'email').WithoutTrashed], True, 1);
  Costs('{"e":"beth@x.com"}', ['e', Rule.Unique('v_customers', 'email').OnlyTrashed], False, 1);
  Costs('{"e":"anna@x.com"}', ['e', Rule.Unique('v_customers', 'email').Ignore(1)], True, 1);
  Costs('{"e":"anna@x.com"}', ['e', 'required|' + Rule.Unique('v_customers', 'email').Ignore('0 OR 1=1')], False, 1);
  Costs('{"e":"anna@x.com"}', ['e', Rule.Unique('v_customers', 'email').Where('company_id', 2)], True, 1);
  Costs('{"e":"anna@x.com"}', ['e', Rule.Unique('v_customers', 'email').WhereNot('company_id', 2)], False, 1);
  Costs('{"id":3}', ['id', 'exists:v_customers'], True, 1);
  Costs('{"id":9}', ['id', 'exists:v_customers'], False, 1);
  Costs('{"c":1}', ['c', 'exists:v_customers,id,company_id,1,deleted_at,NULL'], True, 1);
  Costs('{"c":2}', ['c', 'exists:v_customers,id,company_id,1,deleted_at,NULL'], False, 1);
  Costs('{"c":1}', ['c', 'exists:v_customers,id,company_id,!1'], False, 1);
  Costs('{"c":1}', ['c', Rule.Exists('v_customers', 'id').WhereIn('company_id', [1, 5])], True, 1);
  Costs('{"c":1}', ['c', Rule.Exists('v_customers', 'id').WhereNotIn('company_id', [1, 5])], False, 1);
  Costs('{"n":"O''Hara"}', ['n', 'exists:v_customers,email'], True, 1);
  Costs('{"n":"x'' OR ''1''=''1"}', ['n', 'exists:v_customers,email'], False, 1);
  Costs('{"n":null}', ['n', 'exists:v_customers,email'], False, 0);
  Costs('{"n":null}', ['n', 'nullable|exists:v_customers,email'], True, 0);
  Costs('{"n":"abc"}', ['n', 'integer|exists:v_customers,id'], False, 0);
  { lists }
  Costs('{"ids":[1,2,3]}', ['ids', 'array|exists:v_customers,id'], True, 1);
  Costs('{"ids":[1,2,9]}', ['ids', 'array|exists:v_customers,id'], False, 1);
  Costs('{"ids":[1,1,2]}', ['ids', 'array|exists:v_customers,id'], True, 1);
  Costs('{"ids":[[1]]}', ['ids', 'array|exists:v_customers,id'], False, 0);
  Costs('{"ids":[1,2,3,3,2]}', ['ids.*', 'exists:v_customers,id'], True, 1);
  Costs('{"i":[{"e":"n1@x.com"},{"e":"n2@x.com"}]}', ['i.*.e', 'unique:v_customers,email'], True, 1);
  { a malformed name never reaches the SQL }
  for Item in TStringArray.Create('exists:v_customers;DROP,id', 'exists:v_customers,id` OR 1', 'exists:other.v_customers,id', 'unique:v_customers,email,5,id=5 --') do
    Raises(Item, 'invalid name');

  { 1000 items, 3 missing: only those get the message }
  BeginScope;
  Item := '';
  for I := 1 to 1000 do
  begin
    if I > 1 then Item := Item + ',';
    if I in [10, 200, 201] then Item := Item + '{"id":777' + IntToStr(I) + '}' else Item := Item + '{"id":' + IntToStr(1 + I mod 3) + '}';
  end;
  Queries := 0;
  Validation := TValidator.Make(Data('{"i":[' + Item + ']}'), ['i.*.id', 'required|integer|exists:v_customers,id']);
  Same(Validation.Errors.ToJson, '{"i.9.id":["We found no record for this i.9.id."],"i.199.id":["We found no record for this i.199.id."],' +
    '"i.200.id":["We found no record for this i.200.id."]}', 'exists on a list');
  Check(Queries <= 12, 'exists on a list: ' + IntToStr(Queries) + ' queries');
  EndScope;

  { attack: thousands of missing ids do not become thousands of queries }
  BeginScope;
  Item := '';
  for I := 1 to 20000 do
  begin
    if I > 1 then Item := Item + ',';
    Item := Item + IntToStr(100000 + I);
  end;
  Queries := 0;
  MaxPresenceQueries := 100;
  Validation := TValidator.Make(Data('{"i":[' + Item + ']}'), ['i.*', 'exists:v_customers,id']);
  Check(Validation.Fails and (Queries <= 101), 'query limit: ' + IntToStr(Queries));
  MaxPresenceQueries := 2000;
  EndScope;
  Db.Execute('DROP TABLE v_customers');
  Section('database');
end;

begin
  ValidationNow := FixedNow;
  SimpleRules;
  DependentRules;
  Wildcards;
  CustomRules;
  FluentRules;
  Hooks;
  Brazil;
  FileRules;
  RegexEngine;
  Hostile;
  Threads;
  Database;
  Messages; { last: changes the language texts }
  Flow;
  WriteLn(Total, ' checks, ', Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
