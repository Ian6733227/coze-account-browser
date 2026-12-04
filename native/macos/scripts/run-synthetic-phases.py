"""Run a packaged QA app twice against one local origin."""
import base64
import json
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import sys
from threading import Thread
from urllib.parse import urlsplit

binary, root, page = map(Path, sys.argv[1:])
html = page.read_bytes()
png = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==')
seed = [
    {'id': str(uuid.uuid4()), 'platform': platform, 'name': '测试账号 ' + str(i),
     'note': '', 'archived': False, 'useProfileName': True, 'avatarMode': 'sync', 'customAvatar': '',
     'profile': {'name': '', 'avatar': '', 'syncedAt': 0}}
    for i, platform in enumerate(('coze', 'doubao', 'workbuddy', 'aily', 'qwenwork'), 1)
]
with (root / 'accounts.json').open('x') as out:
    json.dump(seed, out)



class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlsplit(self.path).path
        if path == '/fixture/home':
            status, mime, body = 200, 'text/html; charset=utf-8', html
        elif path == '/fixture/background-stream':
            status, mime, body = 200, 'text/event-stream', b'data: tick\n\n'
        elif path == '/passport/account/info/v2/':
            status, mime = 200, 'application/json'
            body = json.dumps({'message': 'success', 'data': {'uid': 'synthetic', 'name': '合成昵称-coze', 'avatar_url': '/fixture/avatar.png'}}).encode()
        elif path == '/fixture/avatar.png':
            status, mime, body = 200, 'image/png', png
        elif path == '/fixture/download':
            status, mime, body = 200, 'application/octet-stream', b'native-compare-download-fixture'
        else:
            status, mime, body = 404, 'text/plain', b'not found'
        self.send_response(status)
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(body)))
        if path == '/fixture/download':
            self.send_header('Content-Disposition', 'attachment; filename="fixture.bin"')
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
