'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const {execFileSync} = require('node:child_process');
if (process.platform !== 'win32' || process.arch !== 'x64') {
  throw new Error('此打包脚本面向 Windows x64。请在 win32/x64 环境执行。');
}
const {displayName, internalName, windowsPortableDir, windowsExe, windowsUpdateFolder} = require('../src/branding.cjs');
const {buildManifest} = require('../src/package-manifest.cjs');
const {pngIco} = require('./build-ico.cjs');
const {stamp} = require('./stamp-win-exe.cjs');
const {verifyPeX64} = require('../src/pe-verify.cjs');
const root = path.join(__dirname, '..');
const version = require('../package.json').version;
const APP_ID = require('../src/update-protocol.cjs').APP_ID;

async function main() {
  const electronDist = path.join(root, 'node_modules/electron/dist');
  const electronVersion = require('../package.json').devDependencies.electron;
  if (!fs.existsSync(path.join(electronDist, 'electron.exe'))) {
    throw new Error('缺少 Electron dist；请先执行 node node_modules/electron/install.js');
  }
  const exeVersion = execFileSync('powershell.exe', ['-NoProfile', '-Command',
    `(Get-Item -LiteralPath ${"\'" + path.join(electronDist, 'electron.exe').replace(/'/g, "''") + "\'"}).VersionInfo.FileVersion`],
  {encoding: 'utf8',env:require('../src/windows-shell.cjs').shellEnv()}).trim();
  if (exeVersion.replace(/\.0$/, '') !== electronVersion) {
    throw new Error(`Electron 运行时版本与锁定版本不一致（${exeVersion} vs ${electronVersion}），未打包。`);
  }
  const stage = fs.mkdtempSync(path.join(os.tmpdir(), 'coze-browser-win-package-'));
  const portable = path.join(stage, windowsPortableDir);
  const dist = path.join(root, 'dist');
  const run = (command, args) => execFileSync(command, args, {stdio: 'inherit',...(command==='powershell.exe'?{env:require('../src/windows-shell.cjs').shellEnv()}: {})});
  fs.mkdirSync(portable, {recursive: true});
  for (const name of fs.readdirSync(electronDist)) {
    if (name === 'electron.exe') continue;
    const src = path.join(electronDist, name);
    const dest = path.join(portable, name);
    if (fs.statSync(src).isDirectory()) run('xcopy', [src, dest, '/E', '/I', '/Q', '/Y']);
    else fs.copyFileSync(src, dest);
  }
  const brandedExe = path.join(portable, windowsExe);
  fs.copyFileSync(path.join(electronDist, 'electron.exe'), brandedExe);
  const ico = path.join(root, 'assets', 'ZhijinhuaApp.ico');
  const iconPng = path.join(stage, 'icon-256.png');
  const psQuote = value => "'" + value.replace(/'/g, "''") + "'";
  run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
    `Add-Type -AssemblyName System.Drawing;$source=[Drawing.Image]::FromFile(${psQuote(path.join(root,'assets/zhijinhua-app.png'))});` +
    `$bmp=[System.Drawing.Bitmap]::new(256,256);$g=[Drawing.Graphics]::FromImage($bmp);try{` +
    `$g.InterpolationMode=[Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic;$g.DrawImage($source,0,0,256,256);` +
    `$bmp.Save(${psQuote(iconPng)},[Drawing.Imaging.ImageFormat]::Png)}finally{$g.Dispose();$bmp.Dispose();$source.Dispose()}`]);
  pngIco(iconPng, ico);
  await stamp(brandedExe, ico);
  const appSource = path.join(portable, 'resources', 'app');
  fs.mkdirSync(appSource, {recursive: true});
  for (const dir of ['src', 'ui', 'assets', 'bin']) {
    const src = path.join(root, dir);
    const dest = path.join(appSource, dir);
    fs.mkdirSync(dest, {recursive: true});
    run('xcopy', [src, dest, '/E', '/I', '/Q', '/Y']);
  }
  const identity = {appId: APP_ID, version, displayName, internalName};
  fs.writeFileSync(path.join(appSource, 'app-identity.json'), JSON.stringify(identity, null, 2) + '\n');
  fs.writeFileSync(path.join(appSource, 'package.json'), JSON.stringify({
    name: 'coze-account-browser', productName: internalName, version, main: 'src/main.cjs', private: true
  }, null, 2));
  run('xcopy', [path.join(root, 'test'), path.join(appSource, 'test'), '/E', '/I', '/Q', '/Y']);
  for (const name of ['LICENSE', 'LICENSES.chromium.html']) {
    const source = path.join(electronDist, name);
    if (!fs.existsSync(source)) throw new Error('缺少运行时许可证，未打包。');
    fs.copyFileSync(source, path.join(portable, name));
  }
  const manifest = buildManifest(portable);
  fs.writeFileSync(path.join(appSource, 'package-content-manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
  verifyPeX64(brandedExe, { productVersion: version, fileVersion: version });
  const pe = fs.readFileSync(brandedExe);
  const machine = pe.readUInt16LE(pe.readUInt32LE(0x3c) + 4);
  if (machine !== 0x8664) throw new Error('PE machine 不是 AMD64');
  fs.mkdirSync(dist, {recursive: true});
  const zip = path.join(dist, `${displayName}-${version}-windows-x64.zip`);
  if (fs.existsSync(zip)) fs.unlinkSync(zip);
  run('powershell.exe', ['-NoProfile', '-Command',
    `Compress-Archive -LiteralPath ${psQuote(portable)} -DestinationPath ${psQuote(zip)} -Force`]);
  const updateStage = fs.mkdtempSync(path.join(os.tmpdir(), 'coze-win-update-'));
  const updatePortable = path.join(updateStage, windowsUpdateFolder);
  run('xcopy', [portable, updatePortable, '/E', '/I', '/Q', '/Y']);
  const updateArchive = path.join(dist, `ZhijinhuaAIWorkbench-${version}-update-windows-x64.zip`);
  if (fs.existsSync(updateArchive)) fs.unlinkSync(updateArchive);
  run('powershell.exe', ['-NoProfile', '-Command',
    `Compress-Archive -LiteralPath ${psQuote(updatePortable)} -DestinationPath ${psQuote(updateArchive)} -Force`]);
  fs.cpSync(portable, path.join(dist, windowsPortableDir), {recursive: true});
  fs.writeFileSync(path.join(dist, 'build-windows.json'), JSON.stringify({
    version, electron: electronVersion, arch: 'x64', platform: 'win32',
    stage: portable, archive: zip, updateArchive, exe: brandedExe,
    sha256: crypto.createHash('sha256').update(fs.readFileSync(zip)).digest('hex')
  }, null, 2) + '\n');
  console.log(`Portable app: ${portable}\nZIP: ${zip}\nUpdate ZIP: ${updateArchive}`);
}

main().catch(error => {
  console.error(error.stack || error.message || error);
  process.exitCode = 1;
});