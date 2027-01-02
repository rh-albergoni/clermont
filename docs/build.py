#!/usr/bin/env python3
"""Builds the documentation site from en/*.md (the default language) and pt-BR/*.md.

    pip install markdown pygments
    python3 docs/build.py [output folder]     default: build/docs

The result is plain HTML, CSS and JavaScript with relative links: open build/docs/index.html, no server needed."""
import html, json, os, re, shutil, sys, textwrap, unicodedata
import markdown
from pygments import highlight
from pygments.formatters import HtmlFormatter
from pygments.lexers import get_lexer_by_name

DOCS = os.path.dirname(os.path.abspath(__file__))
SITE = os.path.join(DOCS, 'site')
ROOT = os.path.dirname(DOCS)
OUT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(ROOT, 'build', 'docs')
URL = 'https://rh-albergoni.github.io/clermont/'
REPO = 'https://github.com/rh-albergoni/clermont'
LANGS = {'en': '', 'pt-BR': 'pt-BR/'}
SHORT = {'en': ('EN', 'English'), 'pt-BR': ('PT', 'Português')}
ELSEWHERE = {('en', 'examples'): 'examples/README.md'}   # chapters kept outside docs/

def read(*path):
    with open(os.path.join(*path), encoding='utf-8') as f: return f.read()

def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8') as f: f.write(text)

GROUPS = json.loads(read(SITE, 'chapters.json'))
TEXTS = json.loads(read(SITE, 'strings.json'))
TEMPLATE = read(SITE, 'page.html')
PAGES = [p for g in GROUPS for p in g['pages']]
NAMES = [p[0] for p in PAGES]

def source(lang, name): return ELSEWHERE.get((lang, name), 'docs/%s/%s.md' % (lang, name))
def plain(h): return html.unescape(re.sub('<[^>]+>', '', h))
def fill(template, values): return re.sub(r'\{\{([\w.]+)\}\}', lambda m: values[m[1]], template)

def slug(text):
    text = unicodedata.normalize('NFKD', plain(text)).encode('ascii', 'ignore').decode()
    return re.sub(r'[^a-z0-9]+', '-', text.lower()).strip('-')

def guess(code):
    if re.match(r'\s*[{\[]\s*"', code): return 'json'
    if re.search(r':=|^\s*(function|procedure|type|uses|begin|property)\b|\);', code, re.M): return 'pascal'
    if re.search(r'clermont|curl|sudo|git |export |bin|cp ', code): return 'bash'
    return 'text'

def colored(code, lang):
    lexer = get_lexer_by_name('delphi' if lang == 'pascal' else lang, stripnl=False)
    return highlight(code, lexer, HtmlFormatter(nowrap=True))

def block(code, lang, t):
    return ('<div class="code%s"><pre tabindex="0"><code>%s</code></pre><button class="copy" type="button" aria-label="%s">'
            '<svg class="sheet" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round"><path d="M7 7h9v10H7zM13 7V3H4v10h3"/></svg>'
            '<svg class="tick" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="m4 10.5 4 4 8-9"/></svg></button></div>'
            % (' term' if lang in ('bash', 'text') else '', colored(code, lang), t['copy']))

def loosen(text):
    """Markdown wants a blank line before a list or a table; GitHub does not."""
    out, last = [], ''
    for line in text.split('\n'):
        table, item = line.startswith('|'), re.match(r'(- |\d+\. )', line)
        if last.strip() and ((table and not last.startswith('|')) or (item and not re.match(r'(- |\d+\. |\s+)', last))): out.append('')
        out.append(line); last = line
    return '\n'.join(out)

def link(m):
    url, text = m[1], m[2]
    if re.match('https?://|#', url): return m[0]
    if url.endswith('examples/README.md'): return '<a href="examples.html">%s</a>' % text
    example = re.search(r'([a-z]+)/README\.md$', url)
    if example and os.path.exists(os.path.join(ROOT, 'examples', example[1])): return '<a href="%s/tree/master/examples/%s">%s</a>' % (REPO, example[1], text)
    page = re.search(r'([\w-]+)\.md(#.*)?$', url)
    if page and page[1] in NAMES: return '<a href="%s.html%s">%s</a>' % (page[1], page[2] or '', text)
    raise SystemExit('Broken link: ' + url)

def convert(lang, name, ids):
    """Returns the body, the sections [(id, title html)] and the search entries. ids: the ones of the English page, or None."""
    t, kept = TEXTS[lang], []
    def fence(m):
        code = textwrap.dedent(m[2]).rstrip('\n')
        kept.append(block(code, m[1] or guess(code), t))
        return '\n\nBLOCK%dEND\n\n' % (len(kept) - 1)
    text = re.sub(r'^```(\w*)[ \t]*\n(.*?)^```[ \t]*$', fence, read(ROOT, source(lang, name)), flags=re.S | re.M)
    body = markdown.markdown(loosen(text), extensions=['tables', 'sane_lists'], tab_length=2)
    body = re.sub(r'<h1>.*?</h1>', '', body, count=1, flags=re.S)
    body = re.sub(r'<a href="([^"]+)">(.*?)</a>', link, body, flags=re.S)
    body = re.sub(r'<table>.*?</table>', lambda m: '<div class="table">%s</div>' % m[0].replace('\\|', '|'), body, flags=re.S)
    found, sections = [], []
    def heading(m):
        if ids is None:
            i = slug(m[2]); n = found.count(i); found.append(i)
            if n: i += '-%d' % (n + 1)
        else:
            if len(found) >= len(ids): raise SystemExit('%s: %s has more headings than the English page' % (lang, name))
            i = ids[len(found)]; found.append(i)
        sections.append((m[1], i, m[2]))
        return '<h%s id="%s">%s<a class="at" href="#%s" aria-label="%s">#</a></h%s>' % (m[1], i, m[2], i, t['link'], m[1])
    body = re.sub(r'<h([23])>(.*?)</h\1>', heading, body, flags=re.S)
    if ids is not None and len(found) != len(ids): raise SystemExit('%s: %s has fewer headings than the English page' % (lang, name))

    title, lead = dict(PAGES)[name][lang]
    entries, parts = [], re.split(r'<h[23] id="([^"]+)">(.*?)<a class="at".*?</h[23]>', body, flags=re.S)
    for i in range(0, len(parts), 3):
        words = re.sub(r'BLOCK(\d+)END', lambda m: plain(re.sub('<button.*?</button>', '', kept[int(m[1])], flags=re.S)), parts[i])
        words = re.sub(r'\s+', ' ', plain(words.replace('</td>', ' </td>'))).strip()
        head = (parts[i - 2], plain(parts[i - 1])) if i else ('', '')
        entries.append([name + '.html' + ('#' + head[0] if head[0] else ''), title, head[1], unicodedata.normalize('NFC', words if i else lead + ' ' + words)])
    body = re.sub(r'<p>BLOCK(\d+)END</p>|BLOCK(\d+)END', lambda m: kept[int(m[1] or m[2])], body)
    return body, sections, entries

def page(lang, name, title, description, body, css=''):
    t = TEXTS[lang]
    where = lambda l: LANGS[l] + ('' if name == 'index' else name + '.html')
    up = '../' if LANGS[lang] else ''
    langs = ''.join('<a href="%s" hreflang="%s" lang="%s" title="%s"%s>%s</a>' % (
        up + LANGS[l] + name + '.html', l, l, SHORT[l][1], ' aria-current="true"' if l == lang else '', SHORT[l][0]) for l in LANGS)
    strings = {k: t[k] for k in ('copy', 'copied', 'none', 'offline', 'edge', 'in')}
    strings['first'] = [n + '.html' for n in ('installation', 'first-crud', 'cli', 'routing', 'orm', 'validation')]
    values = {'t.' + k: html.escape(v) for k, v in t.items() if isinstance(v, str)}
    values.update({'lang': lang, 'title': html.escape(title), 'description': html.escape(description), 'root': up, 'class': css, 'repo': REPO,
                   'canonical': URL + where(lang), 'url_en': URL + where('en'), 'url_pt': URL + where('pt-BR'), 'langs': langs, 'body': body,
                   'strings': json.dumps(strings, ensure_ascii=False).replace('<', '\\u003c')})
    write(os.path.join(OUT, LANGS[lang], name + '.html'), fill(TEMPLATE, values))

def menu(lang, current):
    return ''.join('<h2>%s</h2><ul>%s</ul>' % (g[lang], ''.join('<li><a href="%s.html"%s>%s</a></li>' % (
        n, ' aria-current="page"' if n == current else '', d[lang][0]) for n, d in g['pages'])) for g in GROUPS)

def chapter(lang, at, body, sections):
    t, (name, data) = TEXTS[lang], PAGES[at]
    title, lead = data[lang]
    top = [(i, re.sub('</?a[^>]*>', '', h)) for level, i, h in sections if level == '2']
    items = ''.join('<li><a href="#%s">%s</a></li>' % s for s in top)
    toc = fold = end = ''
    if len(top) > 1:
        toc = '<nav class="toc" aria-label="%s"><p>%s</p><ul>%s</ul></nav>' % (t['toc'], t['toc'], items)
        fold = '<details class="fold"><summary>%s</summary><ul>%s</ul></details>' % (t['toc'], items)
    for step, css, label in ((-1, 'prev', t['prev']), (1, 'next', t['next'])):
        if 0 <= at + step < len(PAGES):
            n, d = PAGES[at + step]; end += '<a class="%s" rel="%s" href="%s.html"><span>%s</span>%s</a>' % (css, css, n, label, d[lang][0])
    page(lang, name, '%s | Clermont' % title, lead,
         '<div class="wrap"><nav class="side" aria-label="%s">%s</nav><div class="page"><main id="content"><article class="prose"><h1>%s</h1><p class="lead">%s</p>%s%s</article>'
         '<p class="fix"><a href="%s/edit/master/%s">%s</a></p><nav class="end">%s</nav></main>%s</div></div>'
         % (t['chapters'], menu(lang, name), title, lead, fold, body, REPO, source(lang, name), t['edit'], end, toc), 'has-menu')

def home(lang):
    t, demo = TEXTS[lang], json.loads(read(SITE, 'demo.json'))
    tabs = ''.join('<button type="button" role="tab" id="tab%d" aria-controls="demo%d" aria-selected="%s" tabindex="%d">%s</button>' % (
        i, i, 'false' if i else 'true', -1 if i else 0, x) for i, x in enumerate(t['tabs']))
    panes = ''.join('<div class="pane" role="tabpanel" id="demo%d" aria-labelledby="tab%d"%s><pre tabindex="0"><code>%s</code></pre><pre tabindex="0"><code>%s</code></pre></div>' % (
        i, i, ' hidden' if i else '', colored('\n'.join(d['code']), 'pascal'), '\n'.join(d['result'])) for i, d in enumerate(demo['panes']))
    steps = ''.join('<li><h3>%s</h3><p>%s</p>%s</li>' % (a, b, block(c, 'bash', t)) for (a, b), c in zip(t['step'], demo['steps']))
    chapters = ''.join('<section><h3>%s</h3><ul>%s</ul></section>' % (g[lang], ''.join(
        '<li><a href="%s.html">%s<small>%s</small></a></li>' % (n, *d[lang]) for n, d in g['pages'])) for g in GROUPS)
    page(lang, 'index', t['home'], t['meta'],
         '<div class="side" hidden></div><main id="content"><section class="hero"><div><h1>%s</h1><p class="lead">%s</p><p class="go"><a href="installation.html">%s</a><a href="first-crud.html">%s</a></p></div>'
         '<figure class="mountain"><svg class="tri" viewBox="0 0 640 560" aria-hidden="true"></svg><figcaption>%s</figcaption></figure></section>'
         '<section class="band"><h2>%s</h2><p>%s</p><div class="show"><div class="tabs" role="tablist">%s</div>%s</div></section>'
         '<section class="band"><h2>%s</h2><p>%s</p><ol class="steps">%s</ol></section>'
         '<section class="band"><h2>%s</h2><p>%s</p><div class="map">%s</div></section></main>'
         '<footer><span>%s</span><a href="%s/blob/master/LICENSE">%s</a></footer>'
         % (t['h1'], t['lead'], t['start'], t['crud'], t['figure'], t['demo'], t['demolead'], tabs, panes, t['steps'], t['stepslead'], steps,
            t['map'], t['maplead'], chapters, t['footer'], REPO, t['license']), 'home')

for lang in LANGS:
    have = {f[:-3] for f in os.listdir(os.path.join(DOCS, lang)) if f.endswith('.md')} | {n for l, n in ELSEWHERE if l == lang}
    if have != set(NAMES): raise SystemExit('%s: chapters and files differ: %s' % (lang, ', '.join(sorted(have ^ set(NAMES)))))

ids = {}
for lang, folder in LANGS.items():
    index = []
    for at, name in enumerate(NAMES):
        body, sections, entries = convert(lang, name, ids.get(name))
        ids.setdefault(name, [i for _, i, _ in sections])
        index += entries
        chapter(lang, at, body, sections)
    home(lang)
    write(os.path.join(OUT, folder, 'search.js'), 'window.CLERMONT_DOCS=%s;' % json.dumps(index, ensure_ascii=False, separators=(',', ':')))
# GitHub Pages serves 404.html at any address, so its links need an absolute base
page('en', '404', 'Page not found | Clermont', 'This page does not exist.',
     '<div class="side" hidden></div><main id="content" class="lost"><h1>This page does not exist</h1><p class="lead">Search the docs with Ctrl K, or start from the <a href="index.html">home page</a>.</p>'
     '<p lang="pt-BR">Esta página não existe. Veja a <a href="pt-BR/index.html">documentação em português</a>.</p></main>')
lost = os.path.join(OUT, '404.html')
write(lost, read(lost).replace('<meta charset="utf-8">', '<meta charset="utf-8">\n<base href="%s">\n<meta name="robots" content="noindex">' % URL, 1)
      .replace('href="pt-BR/404.html"', 'href="pt-BR/index.html"').replace('href="404.html"', 'href="index.html"'))
shutil.copytree(os.path.join(SITE, 'fonts'), os.path.join(OUT, 'fonts'), dirs_exist_ok=True)
for f in ('style.css', 'app.js', 'icon.svg', 'install.sh'): shutil.copy(os.path.join(SITE, f), OUT)
write(os.path.join(OUT, '.nojekyll'), '')
print('%d chapters in %d languages: %s' % (len(NAMES), len(LANGS), os.path.join(OUT, 'index.html')))
