# Раздаёт сценарии в проверочную Windows и складывает ответы. serve.py <папка для ответов>
# В Windows: irm http://10.0.2.2:47990/start.ps1?labels | iex   (или speed, api)
import http.server, os, sys, urllib.parse
here, out = os.path.dirname(os.path.abspath(__file__)), os.path.abspath(sys.argv[1])
os.makedirs(out, exist_ok=True)
START = '''$d="$env:TEMP\\okno-graphics"; [void](mkdir $d -Force)
foreach($f in 'windows','labels','speed','api'){ Invoke-WebRequest "http://10.0.2.2:47990/$f.ps1" -OutFile "$d\\$f.ps1" -UseBasicParsing }
powershell -ep bypass -File "$d\\%s.ps1"
'''
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        name, _, what = os.path.basename(self.path).partition('?')
        if name == 'start.ps1' and what in ('labels', 'speed', 'api'): data = (START % what).encode()
        elif name.endswith('.ps1') and os.path.exists(os.path.join(here, name)): data = open(os.path.join(here, name), 'rb').read()
        else: return self.send_error(404)
        self.send_response(200); self.send_header('Content-Length', str(len(data))); self.end_headers(); self.wfile.write(data)
    def do_POST(self):
        data = self.rfile.read(int(self.headers['Content-Length']))
        open(os.path.join(out, urllib.parse.unquote(os.path.basename(self.path)) + '.txt'), 'wb').write(data)
        self.send_response(200); self.end_headers()
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(('127.0.0.1', 47990), Handler).serve_forever()
