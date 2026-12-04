'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const { spawnSync } = require('node:child_process');

if (process.platform !== 'win32') {
  console.error('windows-native-check 必须在 win32 上运行。');
  process.exit(2);
}

const root = path.join(__dirname, '..');
const dist = path.join(root, 'dist');
const portable = path.join(dist, '智进化 AI 聚合工作台');
const exe = path.join(portable, 'CozeAccountBrowser.exe');
const manifestOut = path.join(dist, 'windows-check-manifest.json');
const records = [];

function runStep(name, command, args, options = {}) {
  const started = Date.now();
  const result = spawnSync(command, args, { encoding: 'utf8', cwd: options.cwd || root, env: options.env, timeout: options.timeout || 300000 });
  const ok = result.status === 0;
  records.push({
    name, ok, status: result.status, command: [command, ...args].join(' '),
    stdout: (result.stdout || '').slice(0, 4000), stderr: (result.stderr || '').slice(0, 4000),
    ms: Date.now() - started
  });
  if (!ok && options.required !== false) {
    fs.writeFileSync(manifestOut, JSON.stringify({ platform: process.platform, arch: process.arch, records }, null, 2));
    process.exit(result.status || 1);
  }
  return result;
}

runStep('unit_tests', process.execPath, ['--test', 'test/*.test.cjs']);
if (!fs.existsSync(exe)) runStep('package_win', process.execPath, ['scripts/package-win.cjs']);

const pe = fs.readFileSync(exe);
const machine = pe.readUInt16LE(pe.readUInt32LE(0x3c) + 4);
records.push({ name: 'pe_amd64', ok: machine === 0x8664, machine: '0x' + machine.toString(16), command: 'read PE header' });
if (machine !== 0x8664) process.exit(1);

const dataRoot = path.join(os.tmpdir(), 'coze-win-accept-' + crypto.randomUUID());
fs.mkdirSync(dataRoot, { recursive: true });
const self = runStep('self_test_packaged', exe, [
  '--self-test', '--hidden-test', '--data-root', dataRoot, '--windows-packaged-acceptance'
], { timeout: 240000, env: { ...process.env } });

if (self.status !== 0) {
  fs.writeFileSync(manifestOut, JSON.stringify({ platform: process.platform, arch: process.arch, records, dataRoot }, null, 2));
  process.exit(self.status || 1);
}

try { fs.rmSync(dataRoot, { recursive: true, force: true }); } catch { /* preserve evidence path in manifest */ }

fs.writeFileSync(manifestOut, JSON.stringify({
  platform: process.platform, arch: process.arch, node: process.version,
  zipSha256: fs.existsSync(path.join(dist, '智进化 AI 聚合工作台-2.4.15-windows-x64.zip'))
    ? crypto.createHash('sha256').update(fs.readFileSync(path.join(dist, '智进化 AI 聚合工作台-2.4.15-windows-x64.zip'))).digest('hex') : null,
  records
}, null, 2) + '\n');
console.log(manifestOut);