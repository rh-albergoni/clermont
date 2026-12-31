"""Verifies and signs JWTs with openssl, without using the framework.
Usage: jwt.py verify TOKEN ALGO KEY   -> ok | bad
       jwt.py sign TOKEN ALGO KEY     -> another token, with the same content
KEY is the secret (HS256) or the PEM file."""
import base64, hashlib, hmac, json, os, subprocess, sys, tempfile
mode, token, algo, key = sys.argv[1:5]
hdr, body, sig = token.split(".")
def decode64(t): return base64.urlsafe_b64decode(t + "=" * (-len(t) % 4))
def enc(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
def int(b):   # DER INTEGER
    b = b.lstrip(b"\0") or b"\0"
    if b[0] > 127: b = b"\0" + b
    return b"\2" + bytes([len(b)]) + b
def hs(m): return hmac.new(key.encode(), m, hashlib.sha256).digest()
if mode == "verify":
    m, s = f"{hdr}.{body}".encode(), decode64(sig)
    if algo == "HS256": print("ok" if hmac.compare_digest(hs(m), s) else "bad"); sys.exit()
    if algo == "ES256": d = int(s[:32]) + int(s[32:]); s = b"\x30" + bytes([len(d)]) + d
    with tempfile.NamedTemporaryFile() as f:
        f.write(s); f.flush()
        r = subprocess.run(["openssl", "dgst", "-sha256", "-verify", key, "-signature", f.name], input=m, capture_output=True)
    print("ok" if r.returncode == 0 else "bad")
else:
    m = f'{enc(json.dumps({"alg": algo, "typ": "JWT", "kid": "1"}).encode())}.{body}'
    if algo == "HS256": s = hs(m.encode())
    else:
        s = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key], input=m.encode(), capture_output=True, check=True).stdout
        if algo == "ES256":
            n = s[3]; r, q = s[4:4 + n], s[6 + n:]
            s = b"".join(x.lstrip(b"\0").rjust(32, b"\0") for x in (r, q))
    print(f"{m}.{enc(s)}")
