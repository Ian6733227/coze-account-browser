'use strict';
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const { displayName, windowsPortableDir, windowsExe } = require('./branding.cjs');

const isWin = process.platform === 'win32';
const isDarwin = process.platform === 'darwin';

function defaultDataRoot() {
  if (isWin) {
    const appData = process.env.APPDATA;
    if (!appData || !appData.trim()) throw new Error('%APPDATA% 不可用，无法定位资料目录。');
    return path.join(appData, 'CozeAccountsBrowser');
  }
  return path.join(os.homedir(), 'Library/Application Support/CozeAccountsBrowser');
}

function legacyAccountsFile() {
  if (isWin) return null;
  return path.join(os.homedir(), 'Library/Application Support/CozeAccounts', 'accounts.json');
}

function localAppData() {
  if (process.env.LOCALAPPDATA?.trim()) return process.env.LOCALAPPDATA;
  if (isWin) return path.join(os.homedir(), 'AppData', 'Local');
  return path.join(os.homedir(), 'Library', 'Caches');
}

function userMarker() {
  if (isWin) {
    return crypto.createHash('sha256').update(os.homedir().toLowerCase()).digest('hex').slice(0, 12);
  }
  if (typeof process.getuid !== 'function') throw new Error('无法确定当前用户。');
  return String(process.getuid());
}

function secureMkdir(dir) {
  fs.mkdirSync(dir, { recursive: true, ...(isWin ? {} : { mode: 0o700 }) });
  if (!isWin) fs.chmodSync(dir, 0o700);
}

function secureChmod(file, mode) {
  if (!isWin) fs.chmodSync(file, mode);
}

function rootDigest(root) {
  return crypto.createHash('sha256').update(fs.realpathSync(root)).digest('hex').slice(0, 16);
}

function controlEndpoint(root) {
  const digest = rootDigest(root);
  if (isWin) {
    const directory = path.join(localAppData(), 'CozeAccountsBrowser', 'control', digest);
    const pipe = `\\\\.\\pipe\\coze-browser-${userMarker()}-${digest}`;
    return { transport: 'pipe', pipe, directory, digest, address: pipe };
  }
  const directory = path.join(os.tmpdir(), `coze-browser-${userMarker()}-${digest}`);
  const socket = path.join(directory, 'control.sock');
  return { transport: 'unix', directory, socket, digest, address: socket };
}

function packagedAppRoot(fromModuleDir) {
  if (isWin) return require('./launcher-resolve.cjs').portableRootFromModuleDir(fromModuleDir);
  const bundle = path.resolve(fromModuleDir, '../../../..');
  if (fs.existsSync(path.join(bundle, 'Contents/MacOS/CozeAccountBrowser'))) return bundle;
  return bundle;
}

function resolveGuiExecutable(hintFromCaller) {
  const env = process.env.COZE_BROWSER_APP;
  if (env && fs.existsSync(env)) {
    if (isWin) return env;
    if (fs.existsSync(path.join(env, 'Contents/MacOS/CozeAccountBrowser'))) return env;
  }
  if (hintFromCaller) {
    const candidate = isWin ? hintFromCaller : path.join(hintFromCaller, 'Contents/MacOS/CozeAccountBrowser');
    if (fs.existsSync(candidate)) return isWin ? candidate : hintFromCaller;
  }
  if (isWin) {
    const bases = [process.env.ProgramFiles, process.env['ProgramFiles(x86)'], path.join(os.homedir(), 'Desktop')]
      .filter(Boolean);
    for (const base of [process.cwd(), path.dirname(process.execPath), ...bases]) {
      const direct = path.join(base, windowsExe);
      if (fs.existsSync(direct)) return direct;
      const folder = path.join(base, windowsPortableDir, windowsExe);
      if (fs.existsSync(folder)) return folder;
    }
    throw new Error('智进化 AI 聚合工作台尚未安装或未找到可执行文件。');
  }
  const { installedBundle } = require('./branding.cjs');
  const names = [installedBundle, '智进化 AI 工作台.app', '扣子账号浏览器.app'];
  const candidates = [path.join(os.homedir(), 'Applications'), '/Applications']
    .flatMap(directory => names.map(name => path.join(directory, name)));
  const appPath = candidates.find(candidate =>
    fs.existsSync(path.join(candidate, 'Contents/MacOS/CozeAccountBrowser')));
  if (!appPath) throw new Error('智进化 AI 聚合工作台尚未安装。');
  return appPath;
}

function updateBootstrapRoot() {
  return path.join(localAppData(), 'CozeAccountsBrowser', 'UpdateBootstrap');
}

function updateIdentity() {
  const { tryRuntimeIdentity } = require('./update-protocol.cjs');
  const id = tryRuntimeIdentity();
  if (!id) throw new Error('不支持的平台：' + process.platform);
  return id;
}

function defaultIsPackagedAppPath(appPath) {
  if (isWin) return path.basename(path.dirname(appPath)) === windowsPortableDir || fs.existsSync(path.join(appPath, '..', 'resources', 'app', 'package.json'));
  return appPath.endsWith('.app');
}

module.exports = {
  isWin, isDarwin, displayName, windowsPortableDir, windowsExe,
  defaultDataRoot, legacyAccountsFile, userMarker, secureMkdir, secureChmod,
  controlEndpoint, packagedAppRoot, resolveGuiExecutable, updateBootstrapRoot, updateIdentity,
  localAppData, rootDigest, defaultIsPackagedAppPath
};