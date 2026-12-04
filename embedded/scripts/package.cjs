'use strict';
const fs = require('node:fs'), os = require('node:os'), path = require('node:path');
const { execFileSync } = require('node:child_process');
if (process.platform !== 'darwin' || process.arch !== 'arm64') throw new Error('此打包脚本面向 Apple Silicon macOS。');
const {displayName,internalName,archiveBundle} = require('../src/branding.cjs');
const root = path.join(__dirname, '..'), version = require('../package.json').version;
const stage = fs.mkdtempSync(path.join(os.tmpdir(), 'coze-browser-package-'));
const app = path.join(stage, archiveBundle), dist = path.join(root, 'dist');
const electronVersion = execFileSync('/usr/libexec/PlistBuddy', ['-c', 'Print :CFBundleVersion', path.join(root, 'node_modules/electron/dist/Electron.app/Contents/Frameworks/Electron Framework.framework/Versions/A/Resources/Info.plist')], { encoding: 'utf8' }).trim();
if (electronVersion !== require('../package.json').devDependencies.electron) throw new Error('实际 Electron 运行时版本与锁定版本不一致，未打包。');
const run = (command, args) => execFileSync(command, args, { stdio: 'inherit' });
run('ditto', ['--norsrc', '--noextattr', path.join(root, 'node_modules/electron/dist/Electron.app'), app]);
const plist = path.join(app, 'Contents/Info.plist');
for (const [key, value] of Object.entries({ CFBundleName: internalName, CFBundleDisplayName: displayName, CFBundleIdentifier: 'cn.local.cozeaccounts.browser',
  CFBundleExecutable: 'CozeAccountBrowser', CFBundleIconFile: 'ZhijinhuaApp.icns', CFBundleShortVersionString: version, CFBundleVersion: version.split('.').reduce((value, part) => value * 100 + Number(part), 0).toString() })) {
  try { execFileSync('/usr/libexec/PlistBuddy', ['-c', `Set :${key} ${value}`, plist], { stdio: 'pipe' }); }
  catch { run('/usr/libexec/PlistBuddy', ['-c', `Add :${key} string ${value}`, plist]); }
}
fs.renameSync(path.join(app, 'Contents/MacOS/Electron'), path.join(app, 'Contents/MacOS/CozeAccountBrowser'));
fs.copyFileSync(path.join(root, 'assets/ZhijinhuaApp.icns'), path.join(app, 'Contents/Resources/ZhijinhuaApp.icns'));
const appSource = path.join(app, 'Contents/Resources/app'); fs.mkdirSync(appSource, { recursive: true });
for (const dir of ['src', 'ui', 'assets', 'bin']) run('ditto', ['--norsrc', '--noextattr', path.join(root, dir), path.join(appSource, dir)]);
fs.writeFileSync(path.join(appSource, 'package.json'), JSON.stringify({ name: 'coze-account-browser', productName: internalName, version, main: 'src/main.cjs', private: true }, null, 2));
fs.copyFileSync(path.join(root, 'src/app-identity.json'), path.join(appSource, 'app-identity.json'));
// Self-test code is included to verify the installed bundle with synthetic profiles.
run('ditto', ['--norsrc', '--noextattr', path.join(root, 'test'), path.join(appSource, 'test')]);
for (const name of ['LICENSE', 'LICENSES.chromium.html']) {
  const source = path.join(process.env.COZE_BROWSER_LICENSE_DIR || path.join(root, 'node_modules/electron/dist'), name);
  if (!fs.existsSync(source)) throw new Error('缺少运行时许可证，未打包。');
  fs.writeFileSync(path.join(app, 'Contents/Resources', name), fs.readFileSync(source));
}
run('xattr', ['-cr', app]);
run('codesign', ['--force', '--deep', '--sign', '-', app]);
run('codesign', ['--verify', '--deep', '--strict', app]);
fs.mkdirSync(dist, { recursive: true });
const publicStage = fs.mkdtempSync(path.join(os.tmpdir(), 'coze-public-package-'));
const publicApp = path.join(publicStage, displayName + '.app');
run('ditto', ['--norsrc','--noextattr',app,publicApp]);
run('ditto', ['--norsrc','--noextattr',publicApp,path.join(dist,displayName + '.app')]);
const zip = path.join(dist, `${displayName}-${version}.zip`);
run('ditto', ['-c','-k','--norsrc','--noextattr','--keepParent',publicApp,zip]);
// Existing 2.4.14 clients require the old ZIP root. Keep this separate from the
// newly branded manual installer; both apps contain identical signed bytes.
const updateArchive = path.join(dist, `ZhijinhuaAIWorkbench-${version}-update-macos-arm64.zip`);
run('ditto', ['-c','-k','--norsrc','--noextattr','--keepParent',app,updateArchive]);
const manifest = path.join(dist, `build-${path.basename(stage)}.tmp`);
fs.writeFileSync(manifest, JSON.stringify({ version, electron: electronVersion, arch: process.arch, stage: app, publicStage: publicApp, archive: zip, updateArchive }, null, 2) + '\n');
fs.renameSync(manifest, path.join(dist, 'build.json'));
console.log(`Signed staging app: ${app}\nPackage: ${zip}`);
