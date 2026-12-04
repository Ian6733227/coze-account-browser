'use strict';
const {shellEnv}=require('./windows-shell.cjs');
// Detached Windows update bootstrap — runs outside the portable folder to avoid exe locks.
const fs = require('./physical-fs.cjs');
const path = require('node:path');
const crypto = require('node:crypto');
const {execFileSync, spawn} = require('node:child_process');
const {APP_ID, verifyManifest, WIN_X64} = require('./update-protocol.cjs');
const {archiveManifestHash} = require('./windows-archive.cjs');
const {windowsExe, windowsPortableDir, windowsUpdateFolder, displayName, internalName} = require('./branding.cjs');
const {verifyManifestTree, manifestPath} = require('./package-manifest.cjs');
const {verifyPeX64} = require('./pe-verify.cjs');

function readJson(file) {
  return JSON.parse(fs.readFileSync(file, 'utf8'));
}

function packageMeta(appDir) {
  const file = path.join(appDir, 'resources', 'app', 'package.json');
  if (!fs.existsSync(file)) throw new Error('安装包缺少 package.json。');
  return readJson(file);
}

function identityFile(appDir) {
  const file = path.join(appDir, 'resources', 'app', 'app-identity.json');
  if (!fs.existsSync(file)) throw new Error('安装包缺少身份文件。');
  return readJson(file);
}

function digest(file) {
  return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

function portableRootFromTarget(target) {
  if (path.basename(target) === windowsExe) return path.dirname(target);
  if (fs.existsSync(path.join(target, windowsExe))) return target;
  throw new Error('应用路径无效。');
}

function fingerprint(target) {
  const root = portableRootFromTarget(target);
  const exe = path.join(root, windowsExe);
  const stat = fs.lstatSync(exe);
  if (!stat.isFile() || stat.isSymbolicLink()) throw new Error('应用路径无效。');
  const version = packageMeta(root).version;
  return JSON.stringify([stat.dev, stat.ino, version, digest(exe)]);
}

function verifyBundle(target, expectedVersion, expectedManifestHash) {
  const root = portableRootFromTarget(target);
  const identity = identityFile(root);
  if (identity.appId !== APP_ID || identity.version !== expectedVersion) throw new Error('安装包身份不匹配。');
  if (packageMeta(root).version !== expectedVersion) throw new Error('安装包版本不匹配。');
  const manifestFile = manifestPath(root);
  if (!fs.existsSync(manifestFile)) throw new Error('安装包缺少内容清单。');
  if (expectedManifestHash && digest(manifestFile) !== expectedManifestHash) throw new Error('安装内容清单与已签名压缩包不匹配。');
  verifyManifestTree(root, JSON.parse(fs.readFileSync(manifestFile, 'utf8')));
  if (process.platform === 'win32') {
    verifyPeX64(path.join(root, windowsExe), { productVersion: expectedVersion, fileVersion: expectedVersion });
  } else {
    verifyPeX64(path.join(root, windowsExe));
  }
  const base = fs.realpathSync(root);
  function visit(directory) {
    for (const name of fs.readdirSync(directory)) {
      const file = path.join(directory, name);
      const stat = fs.lstatSync(file);
      if (stat.isSymbolicLink()) {
        const resolved = fs.realpathSync(file);
        if (resolved !== base && !resolved.startsWith(base + path.sep)) throw new Error('安装包链接越出应用目录。');
      } else if (stat.isDirectory()) visit(file);
    }
  }
  visit(root);
}

function allowedTarget(target) {
  const root = portableRootFromTarget(target);
  const parent = path.dirname(root);
  if (fs.lstatSync(root).isSymbolicLink()) return false;
  try { fs.accessSync(parent, fs.constants.W_OK); } catch { return false; }
  return path.basename(root) === windowsPortableDir || path.basename(root) === windowsUpdateFolder;
}

function installLock(root) {
  return path.join(path.dirname(root), '.' + path.basename(root) + '.update.lock');
}

async function install(plan, operations = fs, publicKey = fs.readFileSync(path.join(__dirname, 'update-public-key.pem'))) {
  const targetRoot = portableRootFromTarget(plan.target);
  const incomingRoot = portableRootFromTarget(plan.incoming);
  const directory = path.dirname(incomingRoot);
  if (path.dirname(directory) !== path.dirname(targetRoot) || !path.basename(directory).startsWith('.ai-workbench-update-') ||
      fs.realpathSync(directory) !== directory || plan.backup !== path.join(directory, 'previous')) {
    throw new Error('更新暂存位置无效。');
  }
  if (fingerprint(plan.target) !== plan.expected) throw new Error('应用已被其他安装操作更新，本次停止。');
  verifyBundle(plan.target, plan.oldVersion);
  const data = verifyManifest(plan.envelope, publicKey, WIN_X64);
  if (data.version !== plan.version || path.dirname(plan.archive) !== directory) throw new Error('更新计划与签名不匹配。');
  const manifestHash = archiveManifestHash(plan.archive, data);
  verifyBundle(plan.incoming, plan.version, manifestHash);
  const lock = installLock(targetRoot);
  try { operations.mkdirSync(lock); }
  catch (error) { throw new Error('更新锁未释放，请保留当前应用并检查 ' + lock + '：' + error.message); }
  operations.writeFileSync(path.join(lock, 'owner.json'), JSON.stringify({pid: process.pid, at: Date.now()}));
  let moved = false;
  try {
    if (fingerprint(plan.target) !== plan.expected) throw new Error('应用已经变化，本次停止。');
    if (operations.existsSync(plan.backup)) throw new Error('回退位置已存在。');
    operations.renameSync(targetRoot, plan.backup);
    moved = true;
    operations.renameSync(incomingRoot, targetRoot);
    verifyBundle(plan.target, plan.version, manifestHash);
    return {phase: 'installed', version: plan.version, backup: plan.backup};
  } catch (error) {
    if (moved) {
      const failures = [];
      try {
        if (operations.existsSync(targetRoot)) operations.renameSync(targetRoot, path.join(directory, 'failed-update'));
      } catch (rollback) { failures.push(rollback.message); }
      try {
        if (!operations.existsSync(targetRoot)) operations.renameSync(plan.backup, targetRoot);
      } catch (rollback) { failures.push(rollback.message); }
      if (failures.length) error.message += '；回退未确认：' + failures.join('；') + '。旧包位置：' + plan.backup;
    }
    throw error;
  } finally {
    try { operations.unlinkSync(path.join(lock, 'owner.json')); operations.rmdirSync(lock); } catch { /* Best effort. */ }
  }
}

function processAlive(pid) {
  try { process.kill(pid, 0); return true; } catch { return false; }
}

function windowsProcessStarted(pid) {
  try {
    const out = execFileSync('powershell.exe', ['-NoProfile', '-Command',
      `(Get-Process -Id ${Number(pid)} -ErrorAction SilentlyContinue | Select-Object -ExpandProperty StartTime | Out-String).Trim()`],
    { env:shellEnv(), encoding: 'utf8', timeout: 15000 }).trim();
    return out || null;
  } catch { return null; }
}

async function waitForShutdown(plan) {
  const deadline = Date.now() + 90000;
  let exited = false;
  while (Date.now() < deadline) {
    if (!processAlive(plan.pid)) { exited = true; break; }
    const started = windowsProcessStarted(plan.pid);
    if (started && started !== plan.started) { exited = true; break; }
    await new Promise(resolve => setTimeout(resolve, 200));
  }
  if (!exited || fs.readFileSync(plan.shutdown, 'utf8') !== plan.nonce) throw new Error('旧版退出保存尚未确认，更新已取消。');
}

function reopen(plan) {
  const root = portableRootFromTarget(plan.target);
  const exe = path.join(root, windowsExe);
  const env = {...process.env}; delete env.ELECTRON_RUN_AS_NODE;
  const args = [...(plan.relaunchArgs || [])];
  return new Promise((resolve, reject) => {
    const child = spawn(exe, args, { env, detached: true, stdio: 'ignore', windowsHide: true });
    child.once('error', reject);
    child.once('spawn', () => { child.unref(); resolve(); });
  });
}

async function main(planFile) {
  const plan = JSON.parse(fs.readFileSync(planFile, 'utf8'));
  const resultFile = path.join(path.dirname(planFile), 'result.json');
  const record = result => {
    for (const file of [resultFile, plan.result].filter(Boolean)) {
      try { fs.writeFileSync(file, JSON.stringify({...result, at: Date.now()})); } catch { /* Best effort. */ }
    }
  };
  try {
    await waitForShutdown(plan);
    const result = await install(plan);
    record(result);
    await reopen(plan);
  } catch (error) {
    record({phase: 'failed', message: error.message, backup: plan.backup});
    try { await reopen(plan); } catch { /* Best effort. */ }
    process.exitCode = 1;
  }
}

module.exports = {fingerprint, verifyBundle, allowedTarget, install, waitForShutdown, main, portableRootFromTarget};