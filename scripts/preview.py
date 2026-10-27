"""Serve only the synthetic UI for local review; Native Messaging is unavailable here."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit, parse_qs

ROOT = Path(__file__).resolve().parents[1]


class PreviewHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(ROOT / 'extension'), **kwargs)

    def log_message(self, *args):
        pass

    def end_headers(self):
        self.send_header('Cache-Control', 'no-store')
        super().end_headers()

    def do_GET(self):
        parsed = urlsplit(self.path)
        if parsed.path == '/review':
            width = parse_qs(parsed.query).get('width', ['420'])[0]
            if width not in ['320', '420', '600']:
                self.send_error(400)
                return
            html = ('<!doctype html><html lang="ko"><meta charset="utf-8"><title>Sidechat 화면 검토</title>'
                    '<style>body{margin:0;min-height:100vh;display:grid;place-items:start center;'
                    'padding:24px 0;box-sizing:border-box;background:#0e100f}iframe{border:1px solid #444;'
                    'border-radius:14px;height:960px;background:#1c1e1d}</style>'
                    '<iframe title="Sidechat 가상 대화 미리보기" width="' + width + '" src="/sidepanel.html"></iframe></html>').encode()
            self.send_response(200)
            self.send_header('Content-Type', 'text/html; charset=utf-8')
            self.send_header('Content-Length', str(len(html)))
            self.end_headers()
            self.wfile.write(html)
        else:
            if parsed.path == '/':
                self.path = '/sidepanel.html'
            super().do_GET()


if __name__ == '__main__':
    print('Sidechat synthetic preview: http://127.0.0.1:41733/review?width=420', flush=True)
    ThreadingHTTPServer(('127.0.0.1', 41733), PreviewHandler).serve_forever()
