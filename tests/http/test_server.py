"""End to end with a real server. Usage: python3 test_server.py BINARY [port] [load requests]"""
import hashlib, http.client, json, os, random, re, signal, socket, subprocess, sys, tempfile, threading, time
from concurrent.futures import ThreadPoolExecutor
bin_, port, load, failures = os.path.abspath(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 18120, int(sys.argv[3]) if len(sys.argv) > 3 else 20000, 0
tmp = tempfile.mkdtemp(prefix="fwserver"); doc = os.path.join(tmp, "data.bin"); data = random.Random(1).randbytes(700_000); open(doc, "wb").write(data)
debug = "/debug/" in bin_
def startUp():
    p = subprocess.Popen([bin_, "serve", f"--port={port}"], cwd=tmp, env={**os.environ, "DOC": doc, "HEAPTRC": f"log={tmp}/heap.txt"}, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    for _ in range(100):
        try: socket.create_connection(("127.0.0.1", port), 1).close(); return p
        except OSError: time.sleep(.05)
    sys.exit("did not start")
def ok(n, c, x=""):
    global failures
    print("ok   " if c else "FAILURE", n, "" if c else str(x)[:600], flush=True); failures += not c
def req(m, u, body=None, h=None, c=None):
    c = c or http.client.HTTPConnection("127.0.0.1", port, timeout=20)
    c.request(m, u, body, h or {}); r = c.getresponse(); return r.status, r.read(), r.headers
def raw(b, wait=2.0, close=False):
    """sends bytes and returns everything that comes back"""
    s = socket.create_connection(("127.0.0.1", port), 5); s.settimeout(wait); s.sendall(b)
    if close: s.shutdown(socket.SHUT_WR)
    out = b""
    try:
        while True:
            d = s.recv(65536)
            if not d: break
            out += d
    except OSError: pass
    s.close(); return out
def rss(p): return int([l for l in open(f"/proc/{p.pid}/status") if l.startswith("VmRSS")][0].split()[1])
J = {"Content-Type": "application/json"}
p = startUp()
r = req("GET", "/ping"); ok("ping", r[0] == 200 and r[1] == b'{"ok":true}' and r[2]["Content-Type"] == "application/json", r)
r = req("HEAD", "/ping"); ok("HEAD: no body, with length", r[0] == 200 and r[1] == b"" and r[2]["Content-Length"] == "11", (r, r[2].items()))
r = req("OPTIONS", "/ping"); ok("OPTIONS reports Allow", r[0] == 200 and r[2]["Allow"] == "GET, HEAD, OPTIONS", r[2].items())
r = req("DELETE", "/ping"); ok("405 with Allow", r[0] == 405 and r[2]["Allow"] == "GET, HEAD", r)
r = req("GET", "/nothing"); ok("404 in JSON with CORS", r[0] == 404 and b"message" in r[1] and r[2]["Access-Control-Allow-Origin"] == "*", r)
r = json.loads(req("GET", "/data?a=1", h={"Host": "x.com:99", "User-Agent": "eu"})[1]); ok("connection data", r == {"ip": "127.0.0.1", "host": "x.com:99", "url": "http://x.com:99/data?a=1", "method": "GET", "ua": "eu"}, r)
r = req("GET", "/data", h={"Host": "a<b"}); ok("invalid Host = 400", r[0] == 400, r)
r = req("QUERY", "/echo", b'{"a":1}', J); ok("QUERY method with a body", r[0] == 200 and r[1] == b'{"a":1}', r)
r = req("POST", "/customers/7", json.dumps({"name": "John 😀", "x": 1}).encode(), J); ok("request + model", r[0] == 201 and json.loads(r[1]) == {"id": 7, "name": "John 😀"}, r)
r = req("GET", "/blowUp"); ok("error = 500 without details", r[0] == 500 and b"blewUp" not in r[1], r)
rs = [req("POST", "/broken", b"{}", J) for _ in range(300)]; ok("error that even the log rejects = 500 in JSON", all(r[0] == 500 and b"message" in r[1] for r in rs) and req("GET", "/ping")[0] == 200, rs[0])
r = req("POST", "/echo", iter([b'{"a":', b'[1,2]}']), J); ok("chunked body", r[0] == 200 and r[1] == b'{"a":[1,2]}', r)

b = "----x" + "y" * 20; bins = [random.randbytes(n) for n in (0, 1, 1000, 900_000)] + [f"\r\n--{b[:-1]}\r\n--".encode() * 50]
body = b"".join(f'--{b}\r\nContent-Disposition: form-data; name="f[]"; filename="a{i}.bin"\r\nContent-Type: application/octet-stream\r\n\r\n'.encode() + d + b"\r\n" for i, d in enumerate(bins)) + f"--{b}--\r\n".encode()
r = req("POST", "/files", body, {"Content-Type": f"multipart/form-data; boundary={b}"}); ok("binary upload intact", r[0] == 200 and json.loads(r[1]) == {f"f.{i}": f"{hashlib.md5(d).hexdigest()} a{i}.bin" for i, d in enumerate(bins)}, r[:2])

r = req("GET", "/doc"); ok("download intact", r[0] == 200 and r[1] == data and "data.bin" in r[2]["Content-Disposition"] and r[2]["Content-Type"] == "application/octet-stream", (r[0], len(r[1]), r[2].items()))
r = req("HEAD", "/doc"); ok("HEAD on the download", r[0] == 200 and r[2]["Content-Length"] == str(len(data)) and r[1] == b"", r[2].items())
for n in (0, 5, 3_000_000):
    r = req("GET", f"/flow?n={n}"); ok(f"stream of {n} bytes", r[0] == 200 and r[1] == b"x" * n, (r[0], len(r[1])))
for n in (10, 9_000, 200_000, 3_000_000):
    r = req("GET", f"/big?n={n}"); ok(f"response of {n} bytes", r[0] == 200 and len(r[1]) == n + 8, (r[0], len(r[1])))

ini = json.loads(req("GET", "/count")[1])["finish"]; t = time.time(); r = req("GET", "/after?t=600"); d = time.time() - t
ok(f"Terminate runs after the response ({d*1000:.0f} ms)", r[0] == 200 and d < .4 and json.loads(req("GET", "/count")[1])["finish"] == ini, d)
time.sleep(.9); ok("  and it ran", json.loads(req("GET", "/count")[1])["finish"] == ini + 1)
req("GET", "/afterbig?n=500000"); time.sleep(.2); ok("  large response too", json.loads(req("GET", "/count")[1])["finish"] == ini + 2)

# hostile bodies and requests: none may crash or hang the server
r = req("POST", "/echo", b"[" * 100_000, J); ok("JSON nested too deeply = 400", r[0] == 400, r)
r = req("POST", "/echo", b'{"a":"\x00"}', J); ok("zero byte in json = 400", r[0] == 400, r)
r = req("POST", "/echo", b'{"a":1}\x00Junk', J); ok("garbage after the json = 400", r[0] == 400, r)
r = req("POST", "/echo", ("&".join(f"a[{i}][b][c]={i}" for i in range(900))).encode(), {"Content-Type": "application/x-www-form-urlencoded"}); ok("form with 900 fields", r[0] == 200 and len(json.loads(r[1])["a"]) == 900, r[0])
r = req("POST", "/files", (f"--{b}\r\n" * 5000).encode(), {"Content-Type": f"multipart/form-data; boundary={b}"}); ok("multipart without headers = 400", r[0] == 400, r)
try: r = req("POST", "/echo", b"x" * 4_000_000, J)
except (OSError, http.client.HTTPException) as e: r = (413, repr(e))
ok("body over the limit = 413", r[0] == 413, r)
r = raw(b"GET /ping HTTP/1.1\r\nHost: a\r\nX: " + b"a" * 100_000 + b"\r\n\r\n"); ok("huge header refused", b"200 OK" not in r, r[:100])
r = raw(b"JUNK\r\n\r\n"); ok("junk refused", b"200 OK" not in r, r[:100])
r = raw(b"GET http://other.com/ping HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n"); ok("absolute URL does not crash it", r.startswith(b"HTTP/1.1 "), r[:100])
r = raw(b"GET /%00%ff/../../etc/passwd HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n"); ok("hostile path = 404", b" 404 " in r[:20], r[:100])
r = raw(b"POST /echo HTTP/1.1\r\nHost: a\r\nContent-Type: application/json\r\nContent-Length: 50\r\n\r\n{\"a\"", .5, True); ok("body cut off midway", b"200 OK" not in r, r[:100])
r = raw(b"POST /echo HTTP/1.1\r\nHost: a\r\nContent-Length: -5\r\n\r\n", .5); ok("negative Content-Length", b"200 OK" not in r[:20] or b"{}" in r, r[:200])
r = raw(b"GET /ping HTTP/1.1\r\nHost: a\r\n\r\n" * 3 + b"GET /ping HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n"); ok("pipelined requests on the same connection", r.count(b'{"ok":true}') >= 1, r.count(b"200 OK"))
loose = [socket.create_connection(("127.0.0.1", port), 5) for _ in range(200)]
for s in loose: s.sendall(b"GET /pi")
r = req("GET", "/ping"); ok("200 hanging connections do not block the server", r[0] == 200, r)
for s in loose: s.close()
ok("still up", req("GET", "/ping")[0] == 200)

# load: each response must belong to its own request
loc = threading.local()
def one(i):
    if not hasattr(loc, "c"): loc.c = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
    try:
        k = i % 8
        if k == 0: return req("GET", "/ping", c=loc.c)[1] == b'{"ok":true}'
        if k == 1: r = req("POST", f"/customers/{i+1}", json.dumps({"name": f"name {i}"}), J, loc.c); return json.loads(r[1]) == {"id": i + 1, "name": f"name {i}"}
        if k == 2: return req("POST", f"/customers/{i}", b"{}", J, loc.c)[0] == 422
        if k == 3: return req("GET", f"/customers/{i}", c=loc.c)[0] == 405
        if k == 4: return json.loads(req("GET", f"/echo?a[]={i}&b=x", c=loc.c)[1]) == {"a": [str(i)], "b": "x"}
        if k == 5: return req("GET", "/blowUp", c=loc.c)[0] == 500
        if k == 6: d = os.urandom(300); r = req("POST", "/files", f'--{b}\r\nContent-Disposition: form-data; name="f"; filename="{i}"\r\n\r\n'.encode() + d + f"\r\n--{b}--".encode(), {"Content-Type": f"multipart/form-data; boundary={b}"}, loc.c); return json.loads(r[1]) == {"f": f"{hashlib.md5(d).hexdigest()} {i}"}
        return req("GET", "/after", c=loc.c)[0] == 200
    except Exception as e:
        del loc.c; return repr(e)
mem = []
errors = []; read = threading.Thread(target=lambda: errors.append(p.stderr.read()), daemon=True); read.start()
with ThreadPoolExecutor(16) as ex: list(ex.map(lambda i: req("GET", "/blowUp?n=900"), range(1500)))
with ThreadPoolExecutor(16) as ex:
    for v in range(4):
        t = time.time(); rs = list(ex.map(one, range(load // 4))); t = time.time() - t; badList = [x for x in rs if x is not True]; mem.append(rss(p))
        ok(f"load {v+1}/4: {len(rs)} requests, {len(rs)/t:.0f}/s, memory {mem[-1]} KB", not badList, (len(badList), badList[:3]))
ok("stable memory", mem[3] < mem[1] * 1.15 + 2000, mem)

# shutdown: requests already being handled get their response
res = []; th = [threading.Thread(target=lambda: res.append(req("GET", "/slow?ms=1200")[0])) for _ in range(4)]
for x in th: x.start()
time.sleep(.4); t = time.time(); p.send_signal(signal.SIGTERM)
for x in th: x.join()
rc = p.wait(20); ok(f"SIGTERM waits for the requests in progress ({time.time()-t:.1f}s)", res == [200] * 4 and rc == 0, (res, rc))
read.join(10); ls = [x for x in errors[0].split("\n") if "www" in x or "blewUp" in x]; badList = [x for x in ls if not re.fullmatch(r"\[[\d :-]+\] error: Exception: blewUp(w{900})?( at \S+)? \[GET blowUp\]", x)]
ok(f"log on stderr: {len(ls)} whole lines", len(ls) > 1500 and not badList, (len(badList), badList[:2]))
if debug: h = open(f"{tmp}/heap.txt").read(); ok("0 unfreed memory blocks", "0 unfreed memory blocks" in h, h[-1500:])
p = startUp(); t = time.time(); p.send_signal(signal.SIGINT); rc = p.wait(10); ok(f"SIGINT while idle shuts down quickly ({time.time()-t:.1f}s)", rc == 0 and time.time() - t < 2, rc)
p = startUp(); q = subprocess.run([bin_, "serve", f"--port={port}"], cwd=tmp, capture_output=True, text=True, timeout=20); ok("port in use = clear error", q.returncode == 1 and "Could not open" in q.stderr, q); p.terminate(); p.wait(10)
print(failures, "failure(s)"); sys.exit(bool(failures))
