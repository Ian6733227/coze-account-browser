"""Detached updater acceptance with fresh owned bundles. Runs only on the test host."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from contextlib import contextmanager
from urllib.parse import urlsplit

app, output = map(Path, sys.argv[1:])
exe = 'Contents/MacOS/ZhijinhuaNativeCompare'
fixture_html = (Path(__file__).resolve().parents[1] / 'Sources/ZhijinhuaNativeCompareApp/Resources/fixtures/platform-home.html').read_bytes()


def stage(source, target, ident, version):
    subprocess.run(['/usr/bin/ditto', str(source), str(target)], check=True)
    path = target / 'Contents/Info.plist'
    plist = plistlib.loads(path.read_bytes())
    plist['CFBundleIdentifier'] = ident
    plist['CFBundleShortVersionString'] = version
    path.write_bytes(plistlib.dumps(plist))
    subprocess.run(['/usr/bin/codesign', '--force', '--deep', '--sign', '-', str(target)], check=True)

@contextmanager
def exercise_archive_download(work, target):
    archive = work / 'download.zip'
    subprocess.run(['/usr/bin/ditto', '-c', '-k', '--norsrc', '--keepParent',
                    str(work / 'Incoming.app'), str(archive)], check=True)
    package = archive.read_bytes()

    class PackageHandler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == '/payload.zip':
                mime, payload = 'application/zip', package
            elif urlsplit(self.path).path == '/fixture/home':
                mime, payload = 'text/html; charset=utf-8', fixture_html
            else:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header('Content-Type', mime)
            self.send_header('Content-Length', str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(('127.0.0.1', 0), PackageHandler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            (work / 'qa-download.marker').write_text(json.dumps({'allowedOrigin': f'http://127.0.0.1:{server.server_port}'}))
            subprocess.run([str(target / exe), '--qa-stage-update', str(work)], timeout=30, check=True)
            yield json.loads((work / 'download-proof.json').read_text())
        finally:
            server.shutdown()
            thread.join()


cases = []
for fail_ready in (False, True):
    work = Path(tempfile.mkdtemp(prefix='native-updater-qa-', dir=output.parent.resolve())).resolve()
    os.chmod(work, 0o700)
    token = uuid.uuid4().hex
    ident = 'cn.zhijinhua.workbench.nativecompare.qa.' + token
    (work / 'OWNED.marker').write_text(token)
    (work / 'persistence.txt').write_text(token)
    (work / 'ownership-manifest.json').write_text(json.dumps({'dataRoot': str(work), 'bundleId': ident}))
    if fail_ready:
        (work / 'refuse-ready.marker').write_text('test fixture')
    for label, version in [('Target', '0.1.0'), ('Incoming', '0.1.1'), ('Helper', '0.1.0')]:
        stage(app, work / (label + '.app'), ident, version)

    target = work / 'Target.app'
    with exercise_archive_download(work, target) as download:
        subprocess.run([str(target / exe), '--qa-update-old', str(work)], timeout=45, check=True)
        limit = time.monotonic() + 45
        while not (work / 'result.json').is_file() and time.monotonic() < limit:
            time.sleep(0.1)
    status = json.loads((work / 'result.json').read_text())
    plan = json.loads((work / 'plan.json').read_text())
    shutdown = json.loads((work / 'update-shutdown-receipt.json').read_text())
    assert shutdown['nonce'] == token and shutdown['pid'] == plan['pid'] and plan['incoming'] == download['staged']
    version = plistlib.loads((target / 'Contents/Info.plist').read_bytes())['CFBundleShortVersionString']
    kept = (work / 'persistence.txt').read_text() == token
    if not (work / 'ready.json').is_file():
        raise AssertionError(f"Updated AppKit window did not report readiness: {status}")
    ready = json.loads((work / 'ready.json').read_text())
    assert ready['windowReady'] == 'true' and ready['webSessionKept'] == 'true'
    unready_stopped = None
    if fail_ready:
        assert status['phase'] == 'rolled_back' and version == '0.1.0' and kept
        assert (work / 'rollback-launch.txt').read_text() == version
        assert '就绪回执不匹配' in status['reason']
        try:
            os.kill(int((work / 'unready-child.pid').read_text()), 0)
        except ProcessLookupError:
            unready_stopped = True
        assert unready_stopped is True, 'unready child must exit before accepting the restored app'
    else:
        assert status['phase'] == 'installed' and version == '0.1.1' and kept
        assert (work / 'quarantine/Backup.app').is_dir()
        assert ready['nonce'] == token
    cases.append({'root': str(work), 'phase': status['phase'], 'version': version, 'persisted': kept,
                  'download': download, 'windowReady': True, 'webSessionKept': True, 'menuConfirmed': True, 'shutdownReceiptBound': True,
                  'unreadyChildStopped': unready_stopped})
output.write_text(json.dumps({'cases': cases, 'scope': 'Isolated signed packages. The visible old window enters the update menu, cancels then confirms through its sheet, saves with normal quit, and launches the separate helper.'}, indent=2))
