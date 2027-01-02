"""Build pages: pages/<name>.html holds <title>, optional <meta description>, body and page script.
Shared head, header and footer come from tools/parts.py so every page stays consistent."""
import re, pathlib
import hashlib as _h, pathlib as _p
_R = _p.Path(__file__).resolve().parent.parent
ASSET_V = _h.sha1(b''.join((_R / 'assets' / f).read_bytes() for f in ('site.css', 'app.js', 'site.js') if (_R / 'assets' / f).exists())).hexdigest()[:8]
def _stamp(f):
    t = (_R / f).read_text()
    t = re.sub(r'/assets/(site\.css|app\.js|site\.js)(\?v=[0-9a-f]+)?', lambda m: '/assets/' + m.group(1) + '?v=' + ASSET_V, t)
    (_R / f).write_text(t)
root = pathlib.Path(__file__).resolve().parent.parent
exec((root / 'tools' / 'parts.py').read_text())
HEAD = '''<!DOCTYPE html>
<html lang="he" dir="rtl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="{robots}">
<link rel="icon" type="image/png" href="/assets/favicon.png">
<link rel="manifest" href="/manifest.webmanifest">
<meta name="theme-color" content="#2F2E2E">
<link rel="apple-touch-icon" href="/assets/icon-180.png">
<meta name="apple-mobile-web-app-title" content="SetMatch">
<title>{title}</title>
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Heebo:wght@400;500;700;800&display=swap" rel="stylesheet">
<link rel="stylesheet" href="/assets/site.css?v={v}">
<script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.47.10/dist/umd/supabase.min.js"></script>
<script src="/assets/app.js?v={v}"></script>
</head>
<body>
'''
for src in sorted((root / 'pages').glob('*.html')):
    s = src.read_text()
    title = re.search(r'<title>(.*?)</title>', s).group(1)
    active = re.search(r'<!--\s*nav:(\S+)\s*-->', s)
    body = re.sub(r'<title>.*?</title>\s*', '', s)
    hdr = HDR
    if active:
        hdr = hdr.replace(f'<a href="/{active.group(1)}">', f'<a href="/{active.group(1)}" aria-current="page">')
    robots = 'noindex' if '<!-- noindex -->' in s else 'index,follow'
    out = HEAD.format(title=title, robots=robots, v=ASSET_V) + SYM + '\n<a class="skip" href="#main">דילוג לתוכן</a>\n' + hdr + '\n<main id="main">\n' + body + '\n</main>\n' + FTR + '\n<script src="/assets/site.js?v=' + ASSET_V + '"></script>\n</body>\n</html>\n'
    (root / src.name).write_text(out)
    print('built', src.name)
for _f in ('index.html', 'safety.html'): _stamp(_f)
