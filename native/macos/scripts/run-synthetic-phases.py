"""Run a packaged QA app twice against one local origin."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import sys
from threading import Thread
from urllib.parse import urlsplit

binary, root, page = map(Path, sys.argv[1:])
html = page.read_bytes()


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlsplit(self.path).path
        if path == '/fixture/home':
            status, mime, body = 200, 'text/html; charset=utf-8', html
        elif path == '/fixture/background-stream':
            status, mime, body = 200, 'text/event-stream', b'data: tick\n\n'
        else:
            status, mime, body = 404, 'text/plain', b'not found'
        self.send_response(status)
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


with ThreadingHTTPServer(('127.0.0.1', 0), Fixture) as server:
    thread = Thread(target=server.serve_forever, daemon=True)
    thread.start()
    origin = f'http://127.0.0.1:{server.server_port}'
    try:
        for name, extra in [('self-test-results.json', []), ('self-test-restart.json', ['--qa-restart'])]:
            result = root / name
            cmd = [str(binary), '--data-root', str(root), '--synthetic', '--self-test',
                   '--qa-fixture-origin', origin, '--qa-manifest', str(result), *extra]
            process = subprocess.run(cmd, timeout=120, check=False)
            if not result.is_file():
                raise SystemExit(f'{name}: app exited {process.returncode} without report')
            report = json.loads(result.read_text())
            checks = report['results']
            print(f'{name}: exit={process.returncode} cases={len(checks)}', flush=True)
            if process.returncode or not checks or any(c['ok'] is not True for c in checks):
                raise SystemExit(1)
    finally:
        server.shutdown()
