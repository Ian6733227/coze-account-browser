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
    console.error(name + ' failed with status ' + result.status);
    console.error((result.stderr || '').slice(-12000));
    console.error((result.stdout || '').slice(-4000));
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

function guiSuite(name, flags, phases = 1) {
  const dataRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'coze-win-accept-'));
  const env = { ...process.env }; delete env.ELECTRON_RUN_AS_NODE;
  for (let phase = 1; phase <= phases; phase++) {
    const result = runStep(`${name}_${phase}`, exe, [
      '--self-test', '--hidden-test', '--data-root', dataRoot, ...flags
    ], { timeout: 240000, env });
    if (result.status !== 0) return;
  }
  fs.rmSync(dataRoot, { recursive: true, force: true });
}
guiSuite('sessions_and_cold_restart', [], 2);
guiSuite('windows_cli_and_minimize', ['--windows-packaged-acceptance']);
guiSuite('themes', ['--theme-acceptance']);
guiSuite('batch_refresh', ['--refresh-acceptance']);
guiSuite('platforms', ['--platform-acceptance']);
if (process.argv.includes('--update-e2e')) {
  // Run as a separate command below; the asynchronous helper must be awaited.
  throw new Error('Use windows-update-e2e-run.cjs for detached update acceptance.');
}

fs.writeFileSync(manifestOut, JSON.stringify({
  platform: process.platform, arch: process.arch, node: process.version,
  zipSha256: fs.existsSync(path.join(dist, '智进化 AI 聚合工作台-2.4.15-windows-x64.zip'))
    ? crypto.createHash('sha256').update(fs.readFileSync(path.join(dist, '智进化 AI 聚合工作台-2.4.15-windows-x64.zip'))).digest('hex') : null,
  records
}, null, 2) + '\n');
console.log(manifestOut);