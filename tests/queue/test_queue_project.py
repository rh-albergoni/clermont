"""Queues, events, scheduler and notifications in a project created from scratch with the clermont tool.
Usage: MORMOT=... DB_HOST/DB_PORT/DB_USERNAME/DB_PASSWORD=... DB_DATABASE=fw_queue_x python3 test_queue_project.py FOLDER [port]
DELETES everything in the database (migrate:fresh), whose name must start with fw_queue."""
import json, os, re, signal, subprocess, sys, time, urllib.request, urllib.error
base, port, failures = os.path.abspath(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 18320, 0
assert os.environ["DB_DATABASE"].startswith("fw_queue")
fw = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.makedirs(base, exist_ok=True)
name = f"queue{int(time.time())}"; dir_ = os.path.join(base, name)
env = {k: v for k, v in os.environ.items() if not k.startswith("DB_")}; env["NO_COLOR"] = "1"
def ok(n, c, x=""):
    global failures
    print("ok   " if c else "FAILURE", n, "" if c else str(x)[:2500], flush=True); failures += not c
def run(*a, cwd=None):
    r = subprocess.run(a, cwd=cwd or dir_, env=env, capture_output=True, text=True, timeout=400, stdin=subprocess.DEVNULL)
    return r.returncode, r.stdout, r.stderr
def art(*a): return run("./clermont", *a)
def save(p, t): os.makedirs(os.path.dirname(f"{dir_}/{p}"), exist_ok=True); open(f"{dir_}/{p}", "w").write(t)
def read(p): return open(f"{dir_}/{p}").read() if os.path.exists(f"{dir_}/{p}") else ""
def swap(p, a, b):
    t = read(p); assert a in t, (p, a, t); save(p, t.replace(a, b, 1))
def ask(u, m="GET"):
    try:
        with urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}{u}", method=m), timeout=20) as r: return r.status, r.read().decode()
    except urllib.error.HTTPError as e: return e.code, e.read().decode()
    except OSError as e: return 0, str(e)
def wait(f, seg=30):
    finish = time.time() + seg
    while time.time() < finish:
        if f(): return True
        time.sleep(.1)
    return False

r = run(f"{fw}/bin/new-project", name, cwd=base); ok("new-project", r[0] == 0, r)
t = read(".env")
t = t.replace("DB_CONNECTION=sqlite", "DB_CONNECTION=mysql")
for k in ("DB_HOST", "DB_PORT", "DB_DATABASE", "DB_USERNAME", "DB_PASSWORD"): t = re.sub(f"^{k}=.*$", f'{k}="{os.environ.get(k, "")}"', t, flags=re.M)
save(".env", t.replace("CACHE_STORE=array", "CACHE_STORE=file"))

r = art("make:job", "SendInvoice"); ok("make:job", r[0] == 0 and "RegisterJob([TSendInvoice])" in read("app/Jobs/SendInvoice.pas"), r)
r = art("make:job-middleware", "Register"); ok("make:job-middleware", r[0] == 0 and os.path.exists(f"{dir_}/app/Jobs/Middleware/Register.pas"), r)
r = art("make:listener", "NotifyCustomer", "--event=OrderCreated"); ok("make:listener without the event", r[0] == 1 and "make:event" in r[1], r)
r = art("make:event", "OrderCreated"); ok("make:event", r[0] == 0, r)
r = art("make:listener", "NotifyCustomer", "--event=TOrderCreated", "--queued"); ok("make:listener --queued", r[0] == 0 and "TListener<TOrderCreated>, ShouldQueue" in read("app/Listeners/NotifyCustomer.pas"), r)
r = art("make:listener", "Tally", "--event=OrderCreated"); ok("make:listener", r[0] == 0 and "ShouldQueue" not in read("app/Listeners/Tally.pas"), r)
r = art("make:notification", "OrderPaid"); ok("make:notification", r[0] == 0, r)
r = art("make:notifications-table"); ok("make:notifications-table", r[0] == 0, r)
r = art("event:list"); ok("everything generated compiles and registers itself", r[0] == 0 and "TTally" in r[1] and "TNotifyCustomer (queue)" in r[1], r)

# what a developer would write
def datum(p, charClass):
    save(p, re.sub(r'    \{ data goes to the queue.*\n', '', read(p)))
    swap(p, "  published\n    { property OrderId: Int64 read FOrderId write FOrderId; }",
        "  private\n    FOrderId: Int64;\n  public\n    constructor Create(AOrderId: Int64); reintroduce; overload;\n  published\n    property OrderId: Int64 read FOrderId write FOrderId;")
    swap(p, "implementation\n", f"implementation\n\nconstructor {charClass}.Create(AOrderId: Int64);\nbegin\n  FOrderId := AOrderId;\nend;\n")
for p, c in (("app/Jobs/SendInvoice", "TSendInvoice"), ("app/Events/OrderCreated", "TOrderCreated"), ("app/Notifications/OrderPaid", "TOrderPaid")): datum(p + ".pas", c)
save("app/Services/Journal.pas", """unit Journal;

{$mode delphi}{$H+}

interface

uses
  Clermont.Container;

type
  TJournal = class(TService)
  public
    procedure Write(const S: string);
  end;

implementation

uses
  SysUtils, Clermont.Config;

procedure TJournal.Write(const S: string);
var
  F: TextFile;
begin
  AssignFile(F, StoragePath('app/journal.txt'));
  if FileExists(StoragePath('app/journal.txt')) then Append(F) else Rewrite(F);
  WriteLn(F, S);
  CloseFile(F);
end;

end.
""")
def body(p, charClass, signature, line):
    t = read(p); i = t.index(f"procedure {charClass}.{signature}"); j = t.index("begin\n", i) + 6
    save(p, t[:j] + line + t[j:])
def service(p):
    t = read(p)
    t = t.replace("  public\n    procedure Handle(Event", "  private\n    FJournal: TJournal;\n  public\n    procedure Handle(Event", 1)
    t = t.replace("override;\n  end;", "override;\n  published\n    property Journal: TJournal read FJournal write FJournal;\n  end;", 1).replace("Clermont.Events,", "SysUtils, Journal, Clermont.Events,", 1)
    save(p, t)
service("app/Listeners/NotifyCustomer.pas"); service("app/Listeners/Tally.pas")
body("app/Listeners/NotifyCustomer.pas", "TNotifyCustomer", "Handle", "  Journal.Write('notify ' + IntToStr(Event.OrderId));\n")
body("app/Listeners/Tally.pas", "TTally", "Handle", "  Journal.Write('tally ' + IntToStr(Event.OrderId));\n")
p = "app/Jobs/SendInvoice.pas"
swap(p, "    FOrderId: Int64;", "    FOrderId: Int64;\n    FJournal: TJournal;"); swap(p, "write FOrderId;", "write FOrderId;\n    property Journal: TJournal read FJournal write FJournal;")
swap(p, "Clermont.Queue;", "SysUtils, Journal, Register, Clermont.Queue;"); swap(p, "procedure Handle; override;", "procedure Handle; override;\n    function Middleware: TJobMiddlewares; override;")
body(p, "TSendInvoice", "Handle", "  Journal.Write('invoice ' + IntToStr(OrderId));\n")
swap(p, "initialization", "function TSendInvoice.Middleware: TJobMiddlewares;\nbegin\n  Result := [TRegister.Create];\nend;\n\ninitialization")
swap("app/Notifications/OrderPaid.pas", "['mail']", "['mail', 'database']"); swap("app/Notifications/OrderPaid.pas", "Obj([])", "Obj(['order', OrderId])")
save("app/Http/Controllers/OrderController.pas", """unit OrderController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Json, Clermont.Http, Clermont.Routing;

type
  TOrderController = class(TController)
  public
    function Store(Request: TRequest): TObject;
    function Notices(Request: TRequest): TObject;
  end;

implementation

uses
  Clermont.Db, Clermont.Queue, Clermont.Notifications, SendInvoice, OrderCreated, OrderPaid, User;

function TOrderController.Store(Request: TRequest): TObject;
var
  U: TUser;
begin
  U := TUser.FirstOrCreate(['email', 'anna@example.com'], ['name', 'Anna', 'password', 'secret123']);
  Db.BeginTransaction;
  TSendInvoice.Create(7).OnQueue('invoices').AfterCommit.Dispatch;
  TOrderCreated.Create(7).Dispatch;
  Db.Commit;
  Notify(U, TOrderPaid.Create(7));
  Result := Obj(['in_queue', Queue.Size('invoices') + Queue.Size]);
end;

function TOrderController.Notices(Request: TRequest): TObject;
begin
  Result := UnreadNotifications(TUser.FirstOrFail).Get;
end;

end.
""")
swap("routes/api.pas", "StatusController;", "StatusController, OrderController;")
swap("routes/api.pas", "  Status: TStatusController;", "  Status: TStatusController;\n  Orders: TOrderController;")
swap("routes/api.pas", "end;\n\nend.", "  Orders := Route.Controller<TOrderController>;\n  Route.Post('/orders', Orders.Store);\n  Route.Get('/notices', Orders.Notices);\nend;\n\nend.")
swap("routes/console.pas", "  Clermont.Console, Clermont.Schedule;", "  Clermont.Console, Clermont.Schedule, SendInvoice;")
swap("routes/console.pas", "  { Schedule.Command('queue:prune-failed').Daily; }", "  Schedule.Command('inspire').EveryMinute.AppendOutputTo(StoragePath('app/planner.txt'));\n  Schedule.Job(TSendInvoice.Create(99), 'invoices').Name('invoice 99').EveryMinute.WithoutOverlapping;\n  Schedule.Command('queue:prune-failed').DailyAt('3:00');")
swap("routes/console.pas", "Clermont.Console, Clermont.Schedule,", "Clermont.Config, Clermont.Console, Clermont.Schedule,")

r = art("migrate:fresh", "--force"); ok("migrate:fresh (jobs, notifications, users)", r[0] == 0, r)
srv = subprocess.Popen(["./clermont", "serve", f"--port={port}"], cwd=dir_, env=env, stdout=open(f"{dir_}/serve.txt", "w"), stderr=subprocess.STDOUT)
try:
    ok("serve", wait(lambda: ask("/up")[0] == 200, 90), read("serve.txt"))
    r = ask("/api/orders", "POST"); ok("route dispatches a job, an event with a queued listener and a notification", r[0] in (200, 201) and json.loads(r[1]) == {"in_queue": 4}, (r, read("serve.txt")))
    ok("  regular listener ran right away; the queued ones did not", read("storage/app/journal.txt") == "tally 7\n", read("storage/app/journal.txt"))
    r = art("queue:work", "--queue=invoices,default", "--stop-when-empty", "--workers=2"); ok("clermont queue:work --stop-when-empty", r[0] == 0 and r[1].count("DONE") == 4, r)
    ok("  job and listener ran, with the service injected", sorted(read("storage/app/journal.txt").split("\n"))[1:] == ["invoice 7", "notify 7", "tally 7"], read("storage/app/journal.txt"))
    r = ask("/api/notices"); ok("  notification saved in the database", r[0] == 200 and json.loads(r[1])[0]["data"] == {"order": 7} and json.loads(r[1])[0]["type"] == "TOrderPaid", r)
    ok("  e-mail through the log mailer", "anna@example.com" in read("storage/logs/clermont.log") or "anna@example.com" in "".join(read("storage/logs/" + x) for x in os.listdir(dir_ + "/storage/logs")), os.listdir(dir_ + "/storage/logs"))
    r = art("schedule:list"); ok("clermont schedule:list", r[0] == 0 and "invoice 99" in r[1] and "queue:prune-failed" in r[1], r)
    r = art("schedule:run"); ok("clermont schedule:run", r[0] == 0 and r[1].count("OK") == 2 and "sophistication" in read("storage/app/planner.txt"), r)
    w = subprocess.Popen(["./clermont", "queue:work", "--queue=invoices", "--sleep=0.2"], cwd=dir_, env=env, stdout=open(f"{dir_}/work.txt", "w"), stderr=subprocess.STDOUT)
    ok("long-running queue:work processes the scheduler job", wait(lambda: "invoice 99" in read("storage/app/journal.txt")), read("work.txt"))
    r = art("queue:restart"); ok("queue:restart stops the worker", r[0] == 0 and wait(lambda: w.poll() is not None, 10) and w.returncode == 0, (r, w.poll(), read("work.txt")))
    if w.poll() is None: w.kill()
    r = art("queue:failed"); ok("no failed jobs", r[0] == 0 and "No failed" in r[1], r)
finally:
    srv.send_signal(signal.SIGTERM)
    try: srv.wait(15)
    except subprocess.TimeoutExpired: srv.kill()
r = art("build", "--debug"); ok("build --debug", r[0] == 0, r)
env["HEAPTRC"] = f"log={dir_}/heap.txt"
r = run(f"{dir_}/build/debug/app", "schedule:run"); r2 = read("heap.txt")
ok("schedule:run without leaks", r[0] == 0 and "0 unfreed memory blocks" in r2, (r, r2[:600]))
r = run(f"{dir_}/build/debug/app", "queue:work", "--queue=invoices,default", "--stop-when-empty", "--no-supervisor"); r2 = read("heap.txt")
ok("queue:work without leaks", r[0] == 0 and "DONE" in r[1] and "0 unfreed memory blocks" in r2, (r, r2[:600]))
print(f"{failures} failure(s)"); sys.exit(1 if failures else 0)
