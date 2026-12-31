#!/usr/bin/env python3
"""Hostile server: hostile.py http_port smtp_port redis_port. Each route/port answers raw bytes."""
import socket, sys, threading, time

HTTP = {
    '/nolength': b'HTTP/1.1 200 OK\r\n\r\nbody until close',
    '/chunkbad': b'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nabcde\r\nzz\r\nrest\r\n0\r\n\r\n',
    '/shortchunk': b'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nabcde\r\n',
    '/chunkbig': b'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nffffffff\r\nabc',
    '/chunkdelim': b'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabcXX\r\n0\r\n\r\n',
    '/sizeneg': b'HTTP/1.1 200 OK\r\nContent-Length: -5\r\n\r\nabc',
    '/fakelength': b'HTTP/1.1 200 OK\r\nContent-Length: 99999999999\r\n\r\nabc',
    '/double': b'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nokHTTP/1.1 200 OK\r\nContent-Length: 6\r\n\r\npoison',
    '/longline': b'HTTP/1.1 200 OK\r\nX: ' + b'a' * 300000 + b'\r\nContent-Length: 2\r\n\r\nok',
    '/many': b'HTTP/1.1 200 OK\r\n' + b''.join(b'X-%d: %s\r\n' % (i, b'v' * 100) for i in range(60000)) + b'Content-Length: 2\r\n\r\nok',
    '/junk': b'\x00\xff\x01SSH-2.0\r\n\r\n',
    '/status999': b'HTTP/1.1 999 Hi\r\nContent-Length: 0\r\n\r\n',
    '/two': b'HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Length: 5\r\n\r\nabcde',
    '/double': b'HTTP/1.1 200 OK\r\nX-A: one\r\n two\r\nContent-Length: 2\r\n\r\nok',
}

def http(c, port):
    c.settimeout(20)
    buf = b''
    while True:
        while b'\r\n\r\n' not in buf:
            d = c.recv(65536)
            if not d: return
            buf += d
        hdr, buf = buf.split(b'\r\n\r\n', 1)
        route = hdr.split(b' ')[1].decode()
        if route == '/driphead':
            for b in b'HTTP/1.1 200 OK\r\nX: ' + b'a' * 200: c.sendall(bytes([b])); time.sleep(0.1)
            return
        if route == '/dripbody':
            c.sendall(b'HTTP/1.1 200 OK\r\nContent-Length: 200\r\n\r\n')
            for _ in range(200): c.sendall(b'x'); time.sleep(0.1)
            return
        if route == '/dripend':
            c.sendall(b'HTTP/1.0 200 OK\r\n\r\n')
            for _ in range(200): c.sendall(b'x'); time.sleep(0.1)
            return
        if route == '/infinite':
            c.sendall(b'HTTP/1.0 200 OK\r\n\r\n')
            n = 0
            while n < 400: c.sendall(b'x' * 1048576); n += 1
            return
        if route == '/echo':
            body = hdr
            c.sendall(b'HTTP/1.1 200 OK\r\nContent-Length: %d\r\n\r\n' % len(body) + body); continue
        if route.startswith('/go?'):
            target = route[5:]
            c.sendall(b'HTTP/1.1 302 X\r\nLocation: ' + target.encode() + b'\r\nContent-Length: 0\r\n\r\n'); continue
        r = HTTP.get(route, b'HTTP/1.1 404 X\r\nContent-Length: 0\r\n\r\n')
        c.sendall(r)
        if route in ('/nolength', '/shortchunk', '/junk', '/sizeneg', '/fakelength', '/chunkbig'): return

def smtp(c, port):
    """the EHLO user picks the attack: EHLO <case>.x"""
    c.settimeout(20)
    f = c.makefile('rb')
    c.sendall(b'220 hi\r\n')
    l = f.readline(); scenario = l.split()[1].split(b'.')[0].decode()
    if scenario == 'drip':
        for _ in range(300): c.sendall(b'a'); time.sleep(0.1)
        return
    if scenario == 'infinite':
        while True: c.sendall(b'250-' + b'x' * 1000 + b'\r\n')
    if scenario == 'letters': c.sendall(b'abc\r\n'); time.sleep(1); return
    if scenario == 'inject':  # STARTTLS with an early response
        c.sendall(b'250-x\r\n250 STARTTLS\r\n'); f.readline(); c.sendall(b'220 ok\r\n250 fake\r\n'); time.sleep(1); return
    if scenario == 'control': c.sendall(b'550 \x1b[31mbad\x07\xff\r\n'); f.readline(); c.sendall(b'550 \x1b[31mbad\x07\xff\r\n'); time.sleep(1); return
    c.sendall(b'250 ok\r\n')
    data = False
    while True:
        l = f.readline()
        if not l: return
        if data:
            if l == b'.\r\n': data = False; c.sendall(b'250 accepted\r\n'); 
            if not data and scenario == 'drops': return
            continue
        if l.startswith(b'DATA'):
            data = True; c.sendall(b'354 go\r\n')
        elif l.startswith(b'RCPT') and scenario == 'rcpt': c.sendall(b'550 no\r\n')
        else: c.sendall(b'250 ok\r\n')

def redis(c, port):
    """answers the first commands correctly; the text of the 1st PING argument picks the attack"""
    c.settimeout(20)
    while True:
        d = c.recv(65536)
        if not d: return
        if b'CHUNK' in d: c.sendall(b'+OK\r\n$100\r\nabc'); return
        if b'KIND' in d: c.sendall(b'%3\r\n'); time.sleep(1); return
        if b'HUGE' in d: c.sendall(b'*2000000000\r\n'); return
        if b'DEEP' in d: c.sendall(b'*1\r\n' * 100000); return
        if b'NEGATIVE' in d: c.sendall(b'$-7\r\n'); continue
        if b'LEFTOVER' in d: c.sendall(b'+OK\r\n+POISON\r\n'); continue
        if b'MULTI' in d: c.sendall(b'+OK\r\n+QUEUED\r\n'); return
        c.sendall(b'+PONG\r\n')

def serve(port, f):
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('127.0.0.1', port)); s.listen(64)
    def one(c):
        try: f(c, port)
        except (OSError, IndexError, UnicodeDecodeError): pass
        finally: c.close()
    while True:
        c, _ = s.accept(); threading.Thread(target=one, args=(c,), daemon=True).start()

for p, f in zip(sys.argv[1:], (http, smtp, redis)): threading.Thread(target=serve, args=(int(p), f), daemon=True).start()
threading.Event().wait()
