'use strict';
const fs = require('./physical-fs.cjs');
const path = require('node:path');
const { windowsExe } = require('./branding.cjs');
const { updateBootstrapRoot, secureMkdir } = require('./platform.cjs');

function copyRuntimeTree(sourcePortable, destRuntime) {
  fs.mkdirSync(destRuntime, { recursive: true });
  for (const name of fs.readdirSync(sourcePortable)) {
    const src = path.join(sourcePortable, name);
  const dest = path.join(destRuntime, name);
    const stat = fs.lstatSync(src);
    if (stat.isSymbolicLink()) throw new Error('便携版运行时不应包含符号链接：' + name);
    if (name === 'resources') {
      fs.mkdirSync(dest, { recursive: true });
      for (const child of fs.readdirSync(src)) {
        if (child === 'app') continue;
        fs.cpSync(path.join(src, child), path.join(dest, child), { recursive: true, force: false, errorOnExist: true });
      }
      continue;
    }
    fs.cpSync(src, dest, { recursive: stat.isDirectory(), force: false, errorOnExist: true });
  }
  const exe = path.join(destRuntime, windowsExe);
  if (!fs.existsSync(exe)) throw new Error('引导运行时缺少可执行文件。');
  return exe;
}

function helperModules() {
  return ['update-helper.cjs', 'update-helper-win.cjs', 'update-helper-darwin.cjs',
    'update-protocol.cjs', 'branding.cjs', 'platform.cjs', 'package-manifest.cjs', 'pe-verify.cjs', 'windows-archive.cjs', 'windows-shell.cjs', 'physical-fs.cjs', 'update-public-key.pem'];
}

function prepareBootstrapWork({ portableRoot, srcDir }) {
  const bootstrapRoot = updateBootstrapRoot();
  const exists = fs.existsSync(bootstrapRoot);
  secureMkdir(bootstrapRoot);
  if (process.platform === 'win32') require('./windows-private.cjs').check(bootstrapRoot, !exists);
  const work = fs.mkdtempSync(path.join(bootstrapRoot, 'run-'));
  const runtimeDir = path.join(work, 'runtime');
  const bootstrapExe = copyRuntimeTree(portableRoot, runtimeDir);
  for (const name of helperModules()) {
    const src = path.join(srcDir, name);
    if (fs.existsSync(src)) fs.copyFileSync(src, path.join(work, name));
  }
  return { work, bootstrapExe, runtimeDir };
}

module.exports = { prepareBootstrapWork, copyRuntimeTree };