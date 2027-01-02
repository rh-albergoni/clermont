"""Creates a project from the skeleton and uses the real clermont tool.
Usage: MORMOT=... python3 test_cli.py WORK_FOLDER [port]   (the folder gets a new project every time)"""
import json, os, re, signal, subprocess, sys, time, urllib.request, urllib.error
base, port, failures = os.path.abspath(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 18110, 0
fw = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.makedirs(base, exist_ok=True)
name = f"Café Store {int(time.time())}"; dir_ = os.path.join(base, name)   # space and accent on purpose
env = {**os.environ, "NO_COLOR": "1"}
def ok(n, c, x=""):
    global failures
    print("ok   " if c else "FAILURE", n, "" if c else str(x)[:1500], flush=True); failures += not c
def run(*a, cwd=None, **k):
    r = subprocess.run(a, cwd=cwd or dir_, env={**env, **k.pop("env", {})}, capture_output=True, text=True, timeout=300, stdin=k.pop("stdin", subprocess.DEVNULL), **k)
    return r.returncode, r.stdout, r.stderr
def art(*a, **k): return run("./clermont", *a, **k)
def save(p, t):
    os.makedirs(os.path.dirname(os.path.join(dir_, p)), exist_ok=True); open(os.path.join(dir_, p), "w").write(t)
def read(p): return open(os.path.join(dir_, p)).read()
def swap(p, a, b):
    t = read(p); assert a in t, (p, a); save(p, t.replace(a, b, 1))
def ask(u, m="GET", body=None, h=None):
    q = urllib.request.Request(f"http://127.0.0.1:{port}{u}", data=body, method=m, headers=h or {})
    try:
        with urllib.request.urlopen(q, timeout=10) as r: return r.status, r.read().decode()
    except urllib.error.HTTPError as e: return e.code, e.read().decode()
    except OSError as e: return 0, str(e)
def wait(f, seg=60):
    finish = time.time() + seg
    while time.time() < finish:
        if f(): return True
        time.sleep(.2)
    return False

r = run(f"{fw}/bin/new-project", name, cwd=base); ok("new-project", r[0] == 0 and "Project created" in r[1], r)
ok("APP_KEY generated", re.search(r"^APP_KEY=base64:.{44}$", read(".env"), re.M), read(".env"))
r = run(f"{fw}/bin/new-project", name, cwd=base); ok("does not overwrite a project", r[0] == 1 and "Already exists" in r[2], r)
r = art("env"); ok("env without compiling", r[0] == 0 and "local" in r[1] and not os.path.exists(dir_ + "/build"), r)
t = time.time(); r = art("route:list", "--json"); ok(f"route:list compiles and answers JSON ({time.time()-t:.1f}s)", r[0] == 0 and [x["uri"] for x in json.loads(r[1])] == ["up", "api/status"] and "Compiling" in r[2], r)
ok("  middlewares and name", json.loads(r[1])[1]["name"] == "status" and "TSubstituteBindings" in json.loads(r[1])[1]["middleware"], r[1])
t = time.time(); r = art("route:list", "--path=api"); d = time.time() - t; ok(f"second time does not compile ({d:.2f}s)", r[0] == 0 and "Compiling" not in r[2] and "/api/status" in r[1] and "/up" not in r[1] and d < 2, r)
r = art("inspire"); ok("command from routes/console.pas", r[0] == 0 and "sophistication" in r[1], r)
r = art("about"); ok("about", r[0] == 0 and name in r[1], r)
r = art("config:show", "app"); ok("config:show masks the key", r[0] == 0 and "app.key" in r[1] and "base64" not in r[1], r)
r = art("list"); ok("list merges both catalogs", r[0] == 0 and "make:controller" in r[1] and "route:list" in r[1] and "inspire" in r[1], r)
r = art("nothing:ofThat"); ok("unknown command = 1", r[0] == 1 and "does not exist" in r[1], r)
r = art("route:list", "--crooked"); ok("unknown option = 1", r[0] == 1 and "--crooked" in r[1], r)
r = art("help", "make:controller"); ok("help from the tool", r[0] == 0 and "--requests" in r[1], r)
r = art("help", "serve"); ok("help from the app", r[0] == 0 and "--port" in r[1], r)
r = art("key:generate"); ok("key:generate does not replace without confirming", r[0] == 1, r)

r = art("make:model", "Customer"); ok("make:model", r[0] == 0 and "TModel<TCustomer>" in read("app/Models/Customer.pas"), r); art("make:model", "Address")
r = art("make:controller", "CustomerController", "--api", "--model=Customer", "--requests"); ok("make:controller --api --model --requests", r[0] == 0 and all(os.path.exists(f"{dir_}/app/Http/{x}.pas") for x in ("Controllers/CustomerController", "Requests/StoreCustomerRequest", "Requests/UpdateCustomerRequest")), r)
r = art("make:model", "String"); ok("reserved word", r[0] == 1 and "reserved" in r[1] and not os.path.exists(dir_ + "/app/Models/String.pas"), r)
r = art("make:model", "Process"); ok("name of a Free Pascal unit", r[0] == 1 and "Free Pascal" in r[1], r)
r = art("make:modle", "X"); ok("suggests the tool's commands", r[0] == 1 and "make:model" in r[1], r)
r = art("--version"); ok("--version", r[0] == 0 and r[1].startswith("Clermont "), r)
r = art("make:controller", "CustomerController"); ok("does not overwrite", r[0] == 1 and "--force" in r[1], r)
r = art("make:controller", "Admin/CustomerController"); ok("duplicate unit in another folder", r[0] == 1 and "unique" in r[1], r)
r = art("make:controller", "../Outside"); ok("malicious name", r[0] == 1 and not os.path.exists(f"{base}/Outside.pas"), r)
r = art("make:controller", "Admin/PayController", "--invokable"); ok("make:controller --invokable in a subfolder", r[0] == 0 and os.path.exists(f"{dir_}/app/Http/Controllers/Admin/PayController.pas"), r)
r = art("make:controller", "AddressController", "--parent=Customer", "--model=Address"); ok("make:controller --parent", r[0] == 0, r)
r = art("make:controller", "LooseController"); ok("plain make:controller", r[0] == 0, r)
r = art("make:controller", "NothingController", "--api"); ok("--api without a model asks for the model", r[0] == 1 and "--model" in r[1], r)
for c, n, p in (("middleware", "EnsureBusinessHours", "app/Http/Middleware"), ("request", "LoginRequest", "app/Http/Requests"), ("provider", "PaymentServiceProvider", "app/Providers"), ("command", "SendEmails", "app/Console/Commands"), ("exception", "InvalidOrder", "app/Exceptions"),
                ("service", "InvoiceService", "app/Services"), ("repository", "CustomerRepository", "app/Repositories"), ("observer", "CustomerObserver", "app/Observers"), ("mail", "Welcome", "app/Mail"), ("rule", "Uppercase", "app/Rules")):
    r = art(f"make:{c}", n); ok(f"make:{c}", r[0] == 0 and os.path.exists(f"{dir_}/{p}/{n}.pas"), r)
swap("routes/api.pas", "StatusController;", "StatusController, CustomerController, AddressController, PayController, LooseController, EnsureBusinessHours, LoginRequest, InvoiceService, CustomerRepository, CustomerObserver, Welcome, Uppercase, InvalidOrder;")
swap("routes/api.pas", "end;\n\nend.", """  Route.ApiResource('customers', TCustomerController);
  Route.ApiResource('customers.addresses', TAddressController);
  Route.Post('/pay', TPayController).Middleware(TEnsureBusinessHours);
end;

end.""")
r = art("route:list"); ok("everything generated compiles", r[0] == 0 and "customers.addresses.update" in r[1] and "TPayController" in r[1], r)
r = art("app:send-emails"); ok("generated command registers itself", r[0] == 0 and "Done" in r[1], r)
r = art("stub:publish"); swap("stubs/request.stub", "'name'", "'my_field'"); r = art("make:request", "OtherRequest"); ok("custom stub", "my_field" in read("app/Http/Requests/OtherRequest.pas"), r)
swap("app/Console/Commands/SendEmails.pas", "Result := 0;", "Result := 7;"); r = art("app:send-emails"); ok("exit code reaches the shell", r[0] == 7, r)

r = art("lang:publish"); ok("lang:publish in the tool", r[0] == 0 and os.path.exists(f"{dir_}/lang/pt_BR/http.json"), r)
database = {k: os.environ[k] for k in ("DB_HOST", "DB_PORT", "DB_DATABASE", "DB_USERNAME", "DB_PASSWORD") if k in os.environ}
if "DB_DATABASE" in database:   # test database: its tables are deleted
    for k in database: del env[k]                          # from here on the project only knows what is in .env
    database["DB_CONNECTION"] = "mysql"
    save(".env", re.sub(r"^DB_DATABASE=.*$", "DB_DATABASE=", re.sub(r"^DB_CONNECTION=.*$", "DB_CONNECTION=mysql", read(".env"), flags=re.M), flags=re.M))
    r = art("migrate", "--force"); ok("no DB_DATABASE in .env: clear error", r[0] == 1 and "atabase" in r[1] + r[2], r)
    t = read(".env")
    for k, v in database.items(): t = re.sub(rf"^{k}=.*$", lambda m: f'{k}="{v}"', t, flags=re.M)
    save(".env", t)
    r = art("make:model", "Product", "-mfsR"); ok("make:model -mfsR", r[0] == 0 and all(os.path.exists(f"{dir_}/{x}.pas") for x in ("app/Models/Product", "database/factories/ProductFactory", "database/seeders/ProductSeeder", "app/Http/Controllers/ProductController", "app/Http/Requests/StoreProductRequest")), r)
    r = art("make:model", "Category", "--all"); ok("make:model --all", r[0] == 0 and os.path.exists(f"{dir_}/app/Http/Controllers/CategoryController.pas"), r)
    r = art("make:model", "Mark", "-c"); ok("make:model -c: plain controller", r[0] == 0 and "TApiController" not in read("app/Http/Controllers/MarkController.pas"), r)
    r = art("make:model", "Store", "--api"); ok("make:model --api", r[0] == 0 and "TApiController<TStore, TRequest, TRequest>" in read("app/Http/Controllers/StoreController.pas"), r)
    r = art("make:resource", "ProductResource"); ok("make:resource", r[0] == 0, r)
    m = [x for x in os.listdir(f"{dir_}/database/migrations") if "create_products_table" in x][0]
    swap(f"database/migrations/{m}", "Table.Id;", "Table.Id;\n  Table.Str('name', 80).Unique;\n  Table.Decimal('price', 10, 2);")
    swap("app/Models/Product.pas", "    FId: Int64;", "    FId: Int64;\n    FName: string;\n    FPrice: Currency;")
    swap("app/Models/Product.pas", "write FId;", "write FId;\n    property Name: string read FName write FName;\n    property Price: Currency read FPrice write FPrice;")
    swap("app/Models/Product.pas", "Model.Fillable([]);", "Model.Fillable(['name', 'price']);")
    swap("app/Http/Resources/ProductResource.pas", "'id', Model.Id,", "'id', Model.Id, 'name', Model.Name, 'price', Model.Price,")
    for x in ("Store", "Update"): swap(f"app/Http/Requests/{x}ProductRequest.pas", "'my_field', 'required|string|max:255'", ("'name', 'required|string|max:80|unique:products,name', 'price', 'required|numeric|min:0'" if x == "Store" else "'price', 'numeric|min:0'"))
    swap("app/Http/Controllers/ProductController.pas", "UpdateProductRequest;", "UpdateProductRequest, ProductResource;")
    swap("app/Http/Controllers/ProductController.pas", "Result := TProduct.Paginate;", "Result := TProductResource.Collection(TProduct.OrderBy('id').Paginate(2));")
    swap("database/factories/ProductFactory.pas", "{ Model.Name := Faker.Name; }", "Model.Name := Faker.Unique.Name;\n  Model.Price := 9.9;")
    swap("database/seeders/ProductSeeder.pas", "  Clermont.Seeder;", "  Clermont.Seeder, ProductFactory;"); swap("database/seeders/ProductSeeder.pas", "{ ... }", "TProductFactory.New.Count(3).Create;")
    swap("routes/api.pas", "InvalidOrder;", "InvalidOrder, ProductController, CategoryController, MarkController, StoreController, User;")
    swap("routes/api.pas", "  Route.ApiResource('customers',", "  Route.ApiResource('products', TProductController);\n  Route.ApiResource('categories', TCategoryController);\n  Route.ApiResource('stores', TStoreController);\n  Route.ApiResource('customers',")
    r = art("migrate:fresh", "--force"); ok("migrate:fresh with DB_* only in .env", r[0] == 0 and "create_products_table" in r[1] and "create_users_table" in r[1], r)
    r = art("migrate:status"); ok("migrate:status", r[0] == 0 and "create_users_table" in r[1] and "Pending" not in r[1], r)
    r = art("db:seed", "--class=ProductSeeder", "--force"); ok("db:seed with a factory", r[0] == 0, r)

save("app/Services/Bad.pas", "unit Customer;\ninterface\nimplementation\nend.\n"); os.rename(f"{dir_}/app/Services/Bad.pas", f"{dir_}/app/Services/Customer.pas")
r = art("route:list"); ok("units with the same name = clear error", r[0] == 1 and "Two units are named Customer" in r[2], r); os.remove(f"{dir_}/app/Services/Customer.pas")
right = read("app/Http/Controllers/StatusController.pas"); save("app/Services/Calculation.pas", "unit Calculation;\ninterface\nimplementation\nend.\n")
swap("app/Http/Controllers/StatusController.pas", "implementation\n\nuses\n", "implementation\n\nuses\n  Calculation,\n"); r = art("route:list"); ok("a new service is picked up on its own", r[0] == 0, r)
os.remove(f"{dir_}/app/Services/Calculation.pas"); r = art("route:list"); ok("unit deleted but still used = error", r[0] == 1 and "Calculation" in r[2], r)
save("app/Http/Controllers/StatusController.pas", right.replace("Result := Obj([", "Result := Obj(['n', TCustomer.ClassName, "))
r = art("route:list"); ok("error tells which unit is missing from uses", r[0] == 1 and "app/Http/Controllers/StatusController.pas(" in r[2] and "add Customer to uses" in r[2], r); save("app/Http/Controllers/StatusController.pas", right)
right = read("routes/api.pas"); swap("routes/api.pas", "begin\n", "begin\n  ErrorHere;\n")
r = art("route:list"); ok("compile error shows file and line", r[0] == 1 and re.search(r"api\.pas\(\d+,\d+\) Error", r[2]), r); save("routes/api.pas", right)

p = subprocess.Popen(["./clermont", "serve", "--watch", f"--port={port}"], cwd=dir_, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True)
try:
    ok("serve --watch starts", wait(lambda: ask("/api/status")[0] == 200), ask("/api/status"))
    ok("  json", json.loads(ask("/api/status")[1])["name"] == name)
    r = ask("/api/customers", "POST", b'{}', {"Content-Type": "application/json"}); ok("  generated request validates", r[0] == 422 and "name" in r[1], r)
    if "DB_DATABASE" in database:
        J = {"Content-Type": "application/json"}
        r = ask("/api/products", "POST", json.dumps({"name": "Café", "price": 12.5, "id": 99}).encode(), J); ok("  API from scratch: creates", r[0] == 201 and json.loads(r[1])["name"] == "Café" and json.loads(r[1])["id"] != 99, r); i = json.loads(r[1])["id"]
        r = ask("/api/products", "POST", json.dumps({"name": "Café"}).encode(), J); ok("  API from scratch: validates with unique", r[0] == 422 and set(json.loads(r[1])["errors"]) == {"name", "price"}, r)
        r = ask("/api/products?page=2"); d = json.loads(r[1]); ok("  API from scratch: paginates with a resource", r[0] == 200 and len(d["data"]) == 2 and d["meta"]["total"] == 4 and d["data"][1]["name"] == "Café" and "page=1" in d["links"]["prev"], r)
        r = ask(f"/api/products/{i}", "PATCH", b'{"price": 3}', J); ok("  API from scratch: updates", r[0] == 200 and json.loads(r[1])["price"] == 3, r)
        ok("  API from scratch: deletes and it is gone", ask(f"/api/products/{i}", "DELETE")[0] == 204 and ask(f"/api/products/{i}")[0] == 404)
    save(".env", re.sub(r"^APP_NAME=.*$", "APP_NAME=Swapped", read(".env"), flags=re.M)); ok("  changing .env restarts", wait(lambda: '"Swapped"' in ask("/api/status")[1], 10), ask("/api/status"))
    swap("app/Http/Controllers/StatusController.pas", "'name',", "'version', 2, 'name',")
    ok("  recompiles and restarts", wait(lambda: '"version":2' in ask("/api/status")[1]), ask("/api/status"))
    good = read("app/Http/Controllers/StatusController.pas"); save("app/Http/Controllers/StatusController.pas", good.replace("'version', 2", "'version', x"))
    time.sleep(6); ok("  on error, the previous version stays up", '"version":2' in ask("/api/status")[1], ask("/api/status"))
    save("app/Http/Controllers/StatusController.pas", good.replace("'version', 2", "'version', 3"))
    ok("  comes back once it compiles", wait(lambda: '"version":3' in ask("/api/status")[1]), ask("/api/status"))
    r = art("down", "--retry=30", "--with-secret"); s = re.search(r"Secret: (\S+)", r[1]).group(1); ok("down closes the running server", wait(lambda: ask("/api/status")[0] == 503, 5), r)
    ok("  the secret gets in", ask("/api/status", h={"X-Maintenance-Secret": s})[0] == 200)
    r = art("up"); ok("up reopens the app", wait(lambda: ask("/api/status")[0] == 200, 5), r)
finally:
    p.send_signal(signal.SIGINT)
    try: output = p.communicate(timeout=20)[0]
    except subprocess.TimeoutExpired: os.killpg(p.pid, signal.SIGKILL); output = p.communicate()[0] + "\nDID NOT EXIT"
ok("Ctrl+C stops the tool and the server", p.returncode == 0 and "DID NOT STOP" not in output and ask("/up")[0] == 0, (p.returncode, output[-500:]))
t = time.time(); r = art("build", "--release"); ok(f"build --release ({time.time()-t:.1f}s, {os.path.getsize(dir_ + '/build/release/app')//1024} KB)", r[0] == 0, r)
r = run("./build/release/app", "route:list", "--path=/up", env={"PATH": "/nothing"}); ok("binary runs without the compiler", r[0] == 0 and "/up" in r[1], r)
# outside the project folder: heaptrc cuts the path at the first space
r = art("build", "--debug"); r = run("./build/debug/app", "about", env={"HEAPTRC": "log=" + base + "/heap.txt"}); ok("debug mode without leaks", r[0] == 0 and "0 unfreed memory blocks" in read(base + "/heap.txt"), (r, read(base + "/heap.txt")[-800:]))
print(failures, "failure(s)"); sys.exit(bool(failures))
