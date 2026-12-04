"""Detached updater acceptance with fresh owned bundles. Runs only on the test host."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import uuid

app, output = map(Path, sys.argv[1:])
exe = 'Contents/MacOS/ZhijinhuaNativeCompare'


def stage(source, target, ident, version):
    subprocess.run(['/usr/bin/ditto', str(source), str(target)], check=True)
    path = target / 'Contents/Info.plist'
    plist = plistlib.loads(path.read_bytes())
    plist['CFBundleIdentifier'] = ident
    plist['CFBundleShortVersionString'] = version
    path.write_bytes(plistlib.dumps(plist))
    subprocess.run(['/usr/bin/codesign', '--force', '--deep', '--sign', '-', str(target)], check=True)


cases = []
for fail_ready in (False, True):
    work = Path(tempfile.mkdtemp(prefix='native-updater-qa-')).resolve()
    os.chmod(work, 0o700)
    token = uuid.uuid4().hex
    ident = 'cn.zhijinhua.workbench.nativecompare.qa.' + token
    (work / 'OWNED.marker').write_text(token)
    (work / 'persistence.txt').write_text(token)
    if fail_ready:
        (work / 'refuse-ready.marker').write_text('test fixture')
    for label, version in [('Target', '0.1.0'), ('Incoming', '0.1.1'), ('Helper', '0.1.0')]:
        stage(app, work / (label + '.app'), ident, version)

    target = work / 'Target.app'
    subprocess.run([str(target / exe), '--qa-update-old', str(work)], timeout=15, check=True)
    result = subprocess.run([str(work / 'Helper.app' / exe), '--update-helper', str(work / 'plan.json')],
                            timeout=90, check=False)
    status = json.loads((work / 'result.json').read_text())
    version = plistlib.loads((target / 'Contents/Info.plist').read_bytes())['CFBundleShortVersionString']
    kept = (work / 'persistence.txt').read_text() == token
    if fail_ready:
        assert result.returncode == 2 and status['phase'] == 'rolled_back' and version == '0.1.0' and kept
        assert (work / 'rollback-launch.txt').read_text() == version
    else:
        assert result.returncode == 0 and status['phase'] == 'installed' and version == '0.1.1' and kept
        assert (work / 'quarantine/Backup.app').is_dir()
        assert json.loads((work / 'ready.json').read_text())['nonce'] == token
    cases.append({'root': str(work), 'phase': status['phase'], 'version': version, 'persisted': kept})
output.write_text(json.dumps({'cases': cases, 'scope': 'Signed QA app bundles, separate executable helper, synthetic file persistence and relaunch. Live feed and GUI session update are separate.'}, indent=2))
