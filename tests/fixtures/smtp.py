#!/usr/bin/env python3
"""Fake SMTP: smtp.py port mode folder [cert.pem]. mode = pure | starttls | smtps | login | refuse.
Each accepted message becomes folder/N.json, already parsed by Python's email library."""
import base64, email, json, os, socketserver, ssl, sys, threading
from email import policy
port, mode, folder = int(sys.argv[1]), sys.argv[2], sys.argv[3]; lock = threading.Lock(); n = 0
ctx = None
if len(sys.argv) > 4: ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); ctx.load_cert_chain(sys.argv[4])

class S(socketserver.BaseRequestHandler):
    def says(self, t): self.request.sendall((t + '\r\n').encode())
    def line(self):
        l = self.f.readline()
        if not l: raise EOFError
        assert l.endswith(b'\r\n'), l; return l[:-2].decode('utf-8', 'surrogateescape')
    def handle(self):
        global n
        tls = False
        if mode == 'smtps': self.request = ctx.wrap_socket(self.request, server_side=True); tls = True
        self.f = self.request.makefile('rb'); self.says('220 test ESMTP'); auth = None; sender = None; to = []
        try:
            while True:
                l = self.line(); c = l.split(' ')[0].upper()
                if c == 'EHLO':
                    caps = ['test', 'SIZE 10000000'] + (['STARTTLS'] if mode == 'starttls' and not tls else []) + \
                        (['AUTH LOGIN'] if mode == 'login' else ['AUTH PLAIN LOGIN'])
                    for i, k in enumerate(caps): self.says('250' + ('-' if i < len(caps) - 1 else ' ') + k)
                elif c == 'STARTTLS':
                    self.says('220 go ahead'); self.request = ctx.wrap_socket(self.request, server_side=True); self.f = self.request.makefile('rb'); tls = True
                elif c == 'AUTH':
                    if l.startswith('AUTH PLAIN'): _, u, s = base64.b64decode(l[11:]).decode().split('\0')
                    else: self.says('334 VXNlcm5hbWU6'); u = base64.b64decode(self.line()).decode(); self.says('334 UGFzc3dvcmQ6'); s = base64.b64decode(self.line()).decode()
                    if (u, s) == ('user', 'password'): auth = u; self.says('235 ok')
                    else: self.says('535 5.7.8 invalid credentials')
                elif c == 'MAIL': sender = l[11:-1]; to = []; self.says('250 ok')
                elif c == 'RCPT':
                    if 'full' in l: self.says('452 4.2.2 mailbox full')
                    elif 'nobody' in l: self.says('550 5.1.1 does not exist')
                    else: to.append(l[9:-1]); self.says('250 ok')
                elif c == 'DATA':
                    self.says('354 send'); lines = []
                    while (x := self.line()) != '.': lines.append(x[1:] if x.startswith('.') else x)
                    raw = '\r\n'.join(lines) + '\r\n'; m = email.message_from_string(raw, policy=policy.default)
                    parts = [{'kind': p.get_content_type(), 'name': p.get_filename(), 'cid': p.get('Content-ID'), 'disp': p.get_content_disposition(),
                        'body': p.get_content() if p.get_content_maintype() == 'text' else base64.b64encode(p.get_payload(decode=True)).decode()} for p in m.walk() if not p.is_multipart()]
                    with lock: n += 1; k = n
                    d = {'from': sender, 'to': to, 'auth': auth, 'tls': tls, 'hdr': {a.lower(): str(b) for a, b in m.items()}, 'parts': parts, 'raw': raw,
                        'longest_line': max(map(len, lines)), 'flaws': [str(x) for p in m.walk() for x in p.defects], 'tree': [p.get_content_type() for p in m.walk()]}
                    with open(f'{folder}/{k}.tmp', 'w') as a: json.dump(d, a, ensure_ascii=False)
                    os.rename(f'{folder}/{k}.tmp', f'{folder}/{k}.json'); self.says('250 accepted')
                elif c == 'QUIT': self.says('221 bye'); return
                else: self.says('500 not understood')
        except (EOFError, OSError): pass

class V(socketserver.ThreadingTCPServer): allow_reuse_address = True; daemon_threads = True; handle_error = lambda *a: None
V(('127.0.0.1', port), S).serve_forever()
