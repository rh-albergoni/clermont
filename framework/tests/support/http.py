#!/usr/bin/env python3
"""Test server: http.py port [cert.pem]. Answers JSON with what it received; special routes below."""
import json, ssl, sys, threading, time, hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
account = {}; lock = threading.Lock(); connections = 0

class H(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    disable_nagle_algorithm = True
    def setup(self):
        global connections
        super().setup()
        with lock: connections += 1
    def finish(self):
        super().finish()
        if isinstance(self.connection, ssl.SSLSocket):  # TLS close notify, as real servers send
            try: self.connection.settimeout(0.2); self.connection.unwrap()
            except OSError: pass
    def log_message(self, *a): pass
    def send(self, status, body=b'', kind='application/json', extra=()):
        self.send_response(status)
        self.send_header('Content-Type', kind)
        for k, v in extra: self.send_header(k, v)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        if self.command != 'HEAD': self.wfile.write(body)
    def serve(self):
        n = int(self.headers.get('Content-Length') or 0)
        body = self.rfile.read(n) if n else b''
        route = self.path.split('?')[0]
        with lock: account[self.path] = account.get(self.path, 0) + 1; turn = account[self.path]
        if route.startswith('/status/'): return self.send(int(route[8:]), b'{"error":"x"}' if route != '/status/204' else b'')
        if route == '/failure2': return self.send(500 if turn < 3 else 200, json.dumps({'turn': turn}).encode())
        if route == '/ephemeral': self.send(200, b'{}'); self.connection.settimeout(0.2); return
        if route == '/slow': time.sleep(2); return self.send(200, b'{}')
        if route == '/wait': time.sleep(0.2); return self.send(200, b'{"ok":true}')
        if route == '/connections': return self.send(200, str(connections).encode())
        if route == '/redir': return self.send(302, extra=[('Location', '/echo?got=redir')])
        if route == '/redir307': return self.send(307, extra=[('Location', '/echo')])
        if route == '/redirout': return self.send(302, extra=[('Location', 'http://localhost:%d/echo' % self.server.server_port)])
        if route == '/loop': return self.send(302, extra=[('Location', '/loop')])
        if route == '/doc': return self.send(302, extra=[('Location', 'file:///etc/passwd')])
        if route == '/text': return self.send(200, b'not json', 'text/plain')
        if route == '/close': self.close_connection = True; self.connection.close(); return
        if route == '/half':
            self.send_response(200); self.send_header('Content-Length', '100'); self.end_headers(); self.wfile.write(b'abc'); self.wfile.flush()
            self.close_connection = True; self.connection.close(); return
        if route == '/drip':
            self.send_response(200); self.send_header('Transfer-Encoding', 'chunked'); self.end_headers()
            try:
                for _ in range(100): self.wfile.write(b'1\r\nx\r\n'); self.wfile.flush(); time.sleep(0.1)
                self.wfile.write(b'0\r\n\r\n')
            except OSError: self.close_connection = True
            return
        if route == '/pieces':
            self.send_response(200); self.send_header('Transfer-Encoding', 'chunked'); self.end_headers()
            for i in range(50): p = (str(i) * 1000).encode(); self.wfile.write(b'%x\r\n' % len(p) + p + b'\r\n')
            self.wfile.write(b'0\r\n\r\n'); return
        if route == '/big': return self.send(200, b'g' * 3000000, 'application/octet-stream')
        self.send(200, json.dumps({'method': self.command, 'path': self.path, 'headers': {k.lower(): v for k, v in self.headers.items()},
            'body': body.decode('latin-1'), 'sha': hashlib.sha256(body).hexdigest(), 'connection': self.client_address[1]}).encode())
    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = do_OPTIONS = serve

ThreadingHTTPServer.daemon_threads = True
ThreadingHTTPServer.handle_error = lambda *a: None  # a client that gives up halfway is part of the test
s = ThreadingHTTPServer(('127.0.0.1', int(sys.argv[1])), H)
if len(sys.argv) > 2:
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(sys.argv[2]); s.socket = c.wrap_socket(s.socket, server_side=True)
s.serve_forever()
