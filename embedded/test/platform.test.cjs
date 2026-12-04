'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {defaultDataRoot, controlEndpoint, isWin, isDarwin} = require('../src/platform.cjs');
const {tryRuntimeIdentity, DARWIN_ARM64, WIN_X64} = require('../src/update-protocol.cjs');
const {verifyManifest} = require('../src/update-protocol.cjs');
const crypto = require('node:crypto');
const {APP_ID} = require('../src/update-protocol.cjs');

test('default data root follows platform conventions', () => {
  const root = defaultDataRoot();
  if (isWin) {
    assert.match(root, /CozeAccountsBrowser$/);
    assert.ok(process.env.APPDATA);
    assert.ok(root.startsWith(process.env.APPDATA));
  } else {
    assert.match(root, /CozeAccountsBrowser$/);
    assert.match(root, /Application Support/);
  }
});

test('control endpoint is deterministic and encodes unicode data roots', () => {
  const base = fs.mkdtempSync(path.join(os.tmpdir(), 'coze-unicode-'));
  const root = path.join(base, '资料 目录 test');
  fs.mkdirSync(root, {recursive: true});
  const a = controlEndpoint(root);
  const b = controlEndpoint(root);
  assert.equal(a.digest, b.digest);
  if (isWin) {
    assert.match(a.pipe, /^\\\\\.\\pipe\\coze-browser-/);
    assert.equal(a.transport, 'pipe');
  } else {
    assert.match(a.directory, /coze-browser-/);
    assert.equal(a.transport, 'unix');
  }
  fs.rmSync(base, {recursive: true, force: true});
});

test('signed manifest rejects foreign platform artifacts', () => {
  const keys = crypto.generateKeyPairSync('ed25519');
  const publicKey = keys.publicKey.export({type: 'spki', format: 'pem'});
  const sign = data => {
    const b = Buffer.from(JSON.stringify(data));
    return {payload: b.toString('base64'), signature: crypto.sign(null, b, keys.privateKey).toString('base64')};
  };
  const identity = tryRuntimeIdentity() || DARWIN_ARM64;
  const ok = {schema: 1, appId: APP_ID, platform: identity.platform, arch: identity.arch,
    version: '2.4.15', size: 3, sha256: crypto.createHash('sha256').update('zip').digest('hex'),
    urls: ['https://soft.jiunai.tech/download/zhijinhua-ai-workbench-2415']};
  assert.equal(verifyManifest(sign(ok), publicKey).version, '2.4.15');
  const foreign = isDarwin
    ? {...ok, platform: 'win32', arch: 'x64'}
    : {...ok, platform: identity.platform === 'darwin' ? 'win32' : 'darwin', arch: identity.platform === 'darwin' ? 'x64' : 'arm64'};
  assert.throws(() => verifyManifest(sign(foreign), publicKey), /不匹配/);
});