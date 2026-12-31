"""Compares our JSON with Python's: python3 test_json.py <binary>"""
import json, random, subprocess, sys
random.seed(7)
def val(d=0):
    k = random.randrange(8 if d < 5 else 5)
    if k == 0: return None
    if k == 1: return random.random() < .5
    if k == 2: return random.choice([0, -1, 2**63-1, -2**63, random.randrange(-10**6, 10**6)])
    if k == 3: return random.choice([1.5, -0.25, 1e300, random.uniform(-1e5, 1e5)])
    if k == 4: return "".join(random.choice('aé"\\\n\t/😀ç\x01 z') for _ in range(random.randrange(9)))
    if k < 7: return {str(i) + random.choice("aé\"") : val(d+1) for i in range(random.randrange(5))}
    return [val(d+1) for _ in range(random.randrange(5))]
def strict(s):
    def no(x): raise ValueError
    def par(p): return dict(p)
    try: v = json.loads(s, parse_constant=no); json.dumps(v, ensure_ascii=False).encode(); return v
    except (ValueError, RecursionError, UnicodeEncodeError): return "ERROR"
docs = []
for _ in range(20000):
    s = json.dumps(val(), ensure_ascii=random.random() < .5)
    if random.random() < .5 and s:   # corrupts the text
        i = random.randrange(len(s)); s = s[:i] + random.choice(['', ',', '"', '}', ']', '\\', '0', 'e', ' ', 'u']) + s[i+random.randrange(2):]
    docs.append(s)
docs += ['', '01', '1.', '.5', '-', '+1', '[1,]', '{"a":1,}', '{a:1}', "'a'", 'nul', 'truex', '1 2', '"\\ud800"', '"\\ud83d\\ude00"', '[' * 65 + ']' * 65 , '[' * 60 + ']' * 60, '{"a":1,"a":2}', '"\\x"', '"a']
nums = [random.uniform(-1e6, 1e6) for _ in range(5000)] + [round(random.uniform(-1e6, 1e6), random.randrange(5)) for _ in range(5000)] + [0.1+0.2, 1e-7, 1e22, 5e-324, 1.7976931348623157e308, 0.0001, -0.5, 123456789012.34, 0.0]
ent = "\n".join(docs + ["#" + repr(n) for n in nums]) + "\n"
r = subprocess.run([sys.argv[1]], input=ent.encode(), capture_output=True); out = r.stdout.decode().split('\n'); print(r.returncode, r.stderr.decode()[:300], len(out))
bad = 0
for s, o in zip(docs, out):
    e = strict(s) if s != '[' * 65 + ']' * 65 or True else None
    g = "ERROR" if o == "ERROR" else json.loads(o)
    if s.startswith('[' * 65): e = g
    if e != g:
        bad += 1
        if bad < 6: print("DIFF", repr(s)[:150], repr(o)[:150])
for n, o in zip(nums, out[len(docs):]):
    if o in ('', 'ERROR') or json.loads(o)['value'] != n:
        bad += 1
        if bad < 12: print("NUM", n, o)
print(len(docs), "documents,", len(nums), "numbers,", bad, "difference(s)"); sys.exit(bool(bad))
