"""./clermont test and make:test in a project created from scratch, with a database, --parallel, --leaks and the guards.
Usage: MORMOT=... DB_*=... python3 test_testing.py WORK_FOLDER
The database is DB_DATABASE (with "test" in its name; its tables are DROPPED) and, in parallel, DB_DATABASE_test_N."""
import os, re, subprocess, sys, time
base, failures = os.path.abspath(sys.argv[1]), 0
fw = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.makedirs(base, exist_ok=True)
name = f"proj{int(time.time())}"; dir_ = os.path.join(base, name)
database = {k: os.environ[k] for k in ("DB_HOST", "DB_PORT", "DB_DATABASE", "DB_USERNAME", "DB_PASSWORD")}; database["DB_CONNECTION"] = "mysql"
env = {k: v for k, v in os.environ.items() if k not in database and k != "APP_ENV"}; env["NO_COLOR"] = "1"
def ok(n, c, x=""):
    global failures
    print("ok   " if c else "FAILURE", n, "" if c else str(x)[:3000], flush=True); failures += not c
def run(*a, cwd=None, extra=None):
    r = subprocess.run(a, cwd=cwd or dir_, env={**env, **(extra or {})}, capture_output=True, text=True, timeout=400, stdin=subprocess.DEVNULL)
    return r.returncode, r.stdout + r.stderr
def art(*a, **k): return run("./clermont", *a, **k)
def save(p, t):
    os.makedirs(os.path.dirname(os.path.join(dir_, p)), exist_ok=True); open(os.path.join(dir_, p), "w").write(t)
def read(p): return open(os.path.join(dir_, p)).read()
def swap(p, a, b):
    t = read(p); assert a in t, (p, a); save(p, t.replace(a, b, 1))

r = run(f"{fw}/bin/new-project", name, cwd=base); ok("new-project", r[0] == 0, r)
r = art("test"); ok("new project: the skeleton tests pass", r[0] == 0 and "PASS  Tests\\Feature\\StatusTest" in r[1] and "4 passed" in r[1], r)
r = art("test"); ok("the second time does not compile", r[0] == 0 and "Compiling" not in r[1], r)
r = art("make:test", "CustomerTest"); ok("make:test", r[0] == 0 and os.path.exists(f"{dir_}/tests/Feature/CustomerTest.pas"), r)
r = art("make:test", "Calculation/SumTest", "--unit"); ok("make:test --unit in a subfolder", r[0] == 0 and os.path.exists(f"{dir_}/tests/Unit/Calculation/SumTest.pas"), r)
r = art("make:test", "CustomerTest"); ok("make:test does not overwrite", r[0] == 1 and "--force" in r[1], r)
r = art("test"); ok("the generated ones compile and pass", r[0] == 0 and "6 passed" in r[1] and "Tests\\Unit\\Calculation\\SumTest" in r[1], r)
r = art("test", "--testsuite=Unit"); ok("--testsuite", r[0] == 0 and "2 passed" in r[1] and "Feature" not in r[1], r)
r = art("test", "--filter=CustomerTest::"); ok("--filter", r[0] == 0 and "1 passed" in r[1], r)
r = art("test", "tests/Feature/StatusTest.pas"); ok("doc", r[0] == 0 and "3 passed" in r[1], r)
r = art("test", "tests/Unit"); ok("folder", r[0] == 0 and "2 passed" in r[1], r)
r = art("test", "--filter=nothing"); ok("no tests = 1", r[0] == 1 and "No tests" in r[1], r)
r = art("test", "--crooked"); ok("unknown option = 1", r[0] == 1 and "--crooked" in r[1], r)
r = art("list"); ok("list and help", "make:test" in r[1] and "Run the tests" in r[1] and "--parallel" in art("help", "test")[1], r)
r = art("route:list"); ok("the normal app does not include the tests", r[0] == 0 and "Clermont.Testing" not in read("bootstrap/cache/Autoload.pas") and b"TStatusTest" not in open(f"{dir_}/build/dev/app", "rb").read(), r)
r = run(f"{dir_}/build/test/app", "test"); ok("refuses without APP_ENV=testing", r[0] == 1 and "APP_ENV=testing" in r[1], r)

# with a database
r = art("make:model", "Product", "-mf"); m = [x for x in os.listdir(f"{dir_}/database/migrations") if "create_products_table" in x][0]
swap(f"database/migrations/{m}", "Table.Id;", "Table.Id;\n  Table.Str('name', 80);")
swap("app/Models/Product.pas", "    FId: Int64;", "    FId: Int64;\n    FName: string;")
swap("app/Models/Product.pas", "write FId;", "write FId;\n    property Name: string read FName write FName;")
swap("app/Models/Product.pas", "Model.Fillable([]);", "Model.Fillable(['name']);")
swap("database/factories/ProductFactory.pas", "{ Model.Name := Faker.Name; }", "Model.Name := Faker.Name;")
def charClass(n, body):
    return f"""unit {n};
{{$mode delphi}}{{$H+}}
interface
uses SysUtils, Clermont.Testing, Clermont.Db, TestCase, Product, ProductFactory;
type
  T{n} = class(TTestCase)
  public function Traits: TTestTraits; override;
  published procedure TestOne; procedure TestTwo; procedure TestRightDatabase;
  end;
implementation
function T{n}.Traits: TTestTraits; begin Result := [RefreshDatabase]; end;
procedure T{n}.TestOne; begin {body} end;
procedure T{n}.TestTwo; begin AssertDatabaseEmpty('products'); TProductFactory.New.Count(3).Create; AssertDatabaseCount(TProduct, 3); end;
procedure T{n}.TestRightDatabase;
begin if ParallelToken = '' then AssertEquals('{database["DB_DATABASE"]}', Db.Config.Database) else AssertEquals('{database["DB_DATABASE"]}_test_' + ParallelToken, Db.Config.Database); end;
initialization RegisterTest(T{n});
end.
"""
right = "TProduct.New(['name', 'x']); AssertDatabaseCount(TProduct, 1); Sleep(300);"
for i in range(1, 5): save(f"tests/Feature/Database{i}Test.pas", charClass(f"Database{i}Test", right))
def configure(doc, data):
    t = read(doc)
    for k, v in data.items(): t = re.sub(rf"^{k}=.*$", lambda m: f'{k}="{v}"', t, flags=re.M)
    save(doc, t)
configure(".env.testing", {"DB_CONNECTION": "mysql", "DB_DATABASE": ""})
r = art("test", "--filter=Database1"); ok("no DB_DATABASE: fails with a clear error", r[0] == 1 and "atabase" in r[1] and "3 failed" in r[1], r)
dot = read(".env.testing")
configure(".env.testing", {**database, "DB_DATABASE": "production"})
r = art("test", "--filter=Database1"); ok("database without test in its name: refused", r[0] == 1 and 'Database "production" rejected' in r[1] and "3 failed" in r[1], r)
configure(".env.testing", database); configure(".env", database)
r = art("test", "--filter=Database1"); ok("same database as .env: refused", r[0] == 1 and "same database as in .env" in r[1], r)
os.rename(f"{dir_}/.env.testing", f"{dir_}/kept"); r = art("test", "--filter=Database1"); ok("no .env.testing, with the .env database: refused", r[0] == 1 and "same database as in .env" in r[1], r)
os.rename(f"{dir_}/kept", f"{dir_}/.env.testing"); configure(".env", {"DB_DATABASE": "other"})
r = art("test", "--filter=Database"); ok("RefreshDatabase in the project", r[0] == 0 and "12 passed" in r[1], r)
dur = lambda s: float(re.search(r"Duration: ([\d.]+)s", s).group(1))
a = art("test", "--parallel", "--processes=2", "--recreate-databases"); ok("--parallel with one database per process", a[0] == 0 and "18 passed" in a[1] and "Parallel: 2 processes" in a[1], a)
a = art("test", "--parallel", "--processes=2"); ok("  again, reusing the databases", a[0] == 0 and "18 passed" in a[1], a)
series = art("test"); ok(f"  same result in series ({dur(series[1])}s x {dur(a[1])}s)", series[0] == 0 and "18 passed" in series[1], series)
r = art("test", "--leaks"); ok("--leaks: nothing leaks, heaptrc zeroed", r[0] == 0 and "18 passed" in r[1] and "0 unfreed memory blocks" in r[1], r)
r = art("test", "--leaks", "--parallel", "-p2"); ok("--leaks --parallel", r[0] == 0 and "18 passed" in r[1], r)

# failures
swap("tests/Feature/Database2Test.pas", right, "PostJson('/api/status').AssertOk;")
r = art("test"); ok("failure: code 1, file, line and snippet", r[0] == 1 and "1 failed" in r[1] and "Expected status 200, received 405" in r[1] and re.search(r"at tests/Feature/Database2Test\.pas:\d+", r[1]) and "➜" in r[1], r)
r = art("test", "--parallel", "-p2"); ok("failure in parallel: the same message", r[0] == 1 and "1 failed" in r[1] and "17 passed" in r[1] and "received 405" in r[1] and "tests/Feature/Database2Test.pas:" in r[1], r)
r = art("test", "--parallel", "-p2", "--stop-on-failure"); ok("--stop-on-failure in parallel", r[0] == 1 and "1 failed" in r[1], r)
save("tests/Feature/Database2Test.pas", charClass("Database2Test", "Halt(0);"))
r = art("test"); ok("Halt(0) midway does not count as success", r[0] == 255 and "in the middle of the test" in r[1], r)
r = art("test", "--parallel", "-p2"); ok("in parallel, a process that dies is reported and the rest runs", r[0] == 1 and "ended halfway" in r[1] and "15 passed" in r[1] and "1 failed" in r[1], r)
save("tests/Feature/Database2Test.pas", charClass("Database2Test", "PInteger(nil)^ := 5;"))
r = art("test", "--filter=Database2"); ok("access violation becomes a test failure", r[0] == 1 and "EAccessViolation" in r[1] and "2 passed" in r[1], r)
save("tests/Feature/Database2Test.pas", charClass("Database2Test", "ErrorHere;"))
r = art("test"); ok("compile error in the test: file and line", r[0] == 1 and "database2test.pas(" in r[1].lower(), r)
ok("leftovers in /tmp", not [x for x in os.listdir("/tmp") if x.startswith("fw-test-")], os.listdir("/tmp"))
print(failures, "failure(s)"); sys.exit(failures > 0)
