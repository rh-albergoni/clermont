#!/usr/bin/env python3
"""Fake S3: s3.py port. In-memory bucket 'bucket'. Checks every v4 signature with its own code (hmac from the standard library)."""
import hashlib, hmac, sys, time, threading, calendar
from email.utils import formatdate
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, quote, parse_qsl
from xml.sax.saxutils import escape
SECRET = 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY'; KEY = 'AKIAIOSFODNN7EXAMPLE'; REGION = 'sa-east-1'
items = {}; failures = {}; lock = threading.Lock()
h = lambda k, m: hmac.new(k, m.encode(), hashlib.sha256).digest()

class S(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'; disable_nagle_algorithm = True
    def log_message(self, *a): pass
    def send(self, st, body=b'', extra=()):
        self.send_response(st)
        for k, v in extra: self.send_header(k, v)
        if not any(k == 'Content-Length' for k, _ in extra): self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        if self.command != 'HEAD': self.wfile.write(body)
    def error(self, st, cod): self.send(st, f'<?xml version="1.0"?><Error><Code>{cod}</Code></Error>'.encode())
    def sign(self, method, uri, q, names, body, data, scope):
        canon = '\n'.join([method, uri, '&'.join(f'{quote(k, safe="-_.~")}={quote(v, safe="-_.~")}' for k, v in sorted(q))] +
            [f'{n}:{" ".join((self.headers.get(n) or "").split())}' for n in names] + ['', ';'.join(names), body])
        text = '\n'.join(['AWS4-HMAC-SHA256', data, scope, hashlib.sha256(canon.encode()).hexdigest()])
        k = ('AWS4' + SECRET).encode()
        for p in scope.split('/'): k = h(k, p)
        return hmac.new(k, text.encode(), hashlib.sha256).hexdigest()
    def verify(self, body):
        uri, _, qs = self.path.partition('?'); q = parse_qsl(qs, keep_blank_values=True); d = dict(q)
        if 'X-Amz-Signature' in d:
            cred = d['X-Amz-Credential'].split('/', 1); q = [x for x in q if x[0] != 'X-Amz-Signature']
            expiry = calendar.timegm(time.strptime(d['X-Amz-Date'], '%Y%m%dT%H%M%SZ')) + int(d['X-Amz-Expires'])
            if time.time() > expiry: return 'Expired'
            ok = self.sign(self.command, uri, q, d['X-Amz-SignedHeaders'].split(';'), 'UNSIGNED-PAYLOAD', d['X-Amz-Date'], cred[1]) == d['X-Amz-Signature']
        else:
            a = self.headers.get('Authorization') or ''
            if not a.startswith('AWS4-HMAC-SHA256 '): return 'NoSignature'
            p = dict(x.split('=', 1) for x in a[17:].split(',')); cred = p['Credential'].split('/', 1); names = p['SignedHeaders'].split(';')
            sum = self.headers['x-amz-content-sha256']
            if sum != hashlib.sha256(body).hexdigest(): return 'DifferentBody'
            if any(k.lower().startswith('x-amz-') and k.lower() not in names for k in self.headers): return 'UnsignedHeader'
            ok = self.sign(self.command, uri, q, names, sum, self.headers['x-amz-date'], cred[1]) == p['Signature']
        if cred[0] != KEY or cred[1].split('/')[1:] != [REGION, 's3', 'aws4_request']: return 'WrongCredential'
        return None if ok else 'SignatureDoesNotMatch'
    def serve(self):
        body = self.rfile.read(int(self.headers.get('Content-Length') or 0))
        e = self.verify(body)
        if e: return self.error(403, e)
        uri, _, qs = self.path.partition('?'); q = dict(parse_qsl(qs, keep_blank_values=True))
        parts = unquote(uri).split('/', 2)
        if parts[1] != 'bucket': return self.error(404, 'NoSuchBucket')
        key = parts[2] if len(parts) > 2 else ''
        with lock:
            if 'unstable' in key:
                failures[key] = failures.get(key, 0) + 1
                if failures[key] < 3: return self.error(503, 'SlowDown')
            if self.command == 'GET' and q.get('list-type') == '2': return self.list(q)
            if self.command == 'PUT' and 'acl' in q: items[key]['acl'] = self.headers['x-amz-acl']; return self.send(200)
            if self.command == 'PUT' and self.headers.get('x-amz-copy-source'):
                o = items.get(unquote(self.headers['x-amz-copy-source']).split('/', 2)[2])
                if not o: return self.error(404, 'NoSuchKey')
                items[key] = dict(o); return self.send(200, b'<CopyObjectResult/>')
            if self.command == 'PUT':
                items[key] = {'c': body, 'm': self.headers.get('Content-Type'), 'acl': self.headers.get('x-amz-acl', 'private')}; return self.send(200)
            if self.command == 'DELETE': items.pop(key, None); return self.send(204)
            o = items.get(key)
            if not o: return self.error(404, 'NoSuchKey')
            if 'acl' in q: return self.send(200, b'<URI>http://acs.amazonaws.com/groups/global/AllUsers</URI>' if o['acl'] == 'public-read' else b'<x/>')
            self.send(200, o['c'], [('Content-Type', o['m'] or ''), ('Last-Modified', 'Wed, 21 Oct 2026 07:28:00 GMT'), ('Content-Length', str(len(o['c'])))] +
                ([('Content-Disposition', q['response-content-disposition'])] if 'response-content-disposition' in q else []))
    def list(self, q):
        pre, delim, ini = q.get('prefix', ''), q.get('delimiter'), q.get('continuation-token', ''); seen = []
        for k in sorted(items):
            if not k.startswith(pre): continue
            r = k[len(pre):]; v = ('P', pre + r.split('/')[0] + '/') if delim and '/' in r else ('C', k)
            if v not in seen: seen.append(v)
        seen = [v for v in seen if v[1] > ini]; page, rest = seen[:3], seen[3:]; x = '<ListBucketResult>'
        for t, k in page: x += f'<Contents><Key>{escape(quote(k))}</Key></Contents>' if t == 'C' else f'<CommonPrefixes><Prefix>{escape(quote(k))}</Prefix></CommonPrefixes>'
        x += f'<IsTruncated>{"true" if rest else "false"}</IsTruncated>' + (f'<NextContinuationToken>{escape(page[-1][1])}</NextContinuationToken>' if rest else '')
        self.send(200, (x + '</ListBucketResult>').encode())
    do_GET = do_PUT = do_DELETE = do_HEAD = serve

ThreadingHTTPServer.daemon_threads = True
ThreadingHTTPServer(('127.0.0.1', int(sys.argv[1])), S).serve_forever()
