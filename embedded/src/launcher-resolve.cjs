'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { windowsExe, windowsPortableDir } = require('./branding.cjs');

function portableRootFromModuleDir(moduleDir) {
  const normalized = path.resolve(moduleDir);
  const parent = path.join(normalized, '..');
  if (path.basename(parent) === 'app' && path.basename(path.dirname(parent)) === 'resources') {
    return path.dirname(path.dirname(parent));
  }
  if (fs.existsSync(path.join(parent, 'package.json'))) return parent;
  const portable = path.join(parent, '..', '..');
  if (fs.existsSync(path.join(portable, windowsExe))) return path.resolve(portable);
  const nested = path.join(portable, windowsPortableDir);
  if (fs.existsSync(path.join(nested, windowsExe))) return path.resolve(nested);
  return parent;
}

function resolvePackagedPaths(moduleDir) {
  const portable = process.env.COZE_BROWSER_APP && fs.existsSync(process.env.COZE_BROWSER_APP)
    ? path.dirname(path.resolve(process.env.COZE_BROWSER_APP))
    : portableRootFromModuleDir(moduleDir);
  const exe = path.join(portable, windowsExe);
  const cli = path.join(portable, 'resources', 'app', 'src', 'cli.cjs');
  if (!fs.existsSync(exe)) throw new Error('智进化 AI 聚合工作台尚未安装或未找到可执行文件。');
  if (!fs.existsSync(cli)) throw new Error('CLI 资源缺失：' + cli);
  return { portable, exe, cli };
}

module.exports = { portableRootFromModuleDir, resolvePackagedPaths };