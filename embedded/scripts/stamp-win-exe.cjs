'use strict';
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { displayName, internalName } = require('../src/branding.cjs');
const version = require('../package.json').version;

function stamp(exePath, icoPath) {
  const rcedit = require('rcedit');
  return rcedit(exePath, {
    icon: icoPath,
    'file-version': version,
    'product-version': version,
    'version-string': {
      CompanyName: '智进化',
      ProductName: displayName,
      FileDescription: displayName,
      InternalName: internalName,
      OriginalFilename: 'CozeAccountBrowser.exe',
      ProductVersion: version,
      FileVersion: version
    }
  });
}

if (require.main === module) {
  const exe = process.argv[2];
  const ico = process.argv[3] || path.join(__dirname, '../assets/ZhijinhuaApp.ico');
  if (!exe) throw new Error('用法: node stamp-win-exe.cjs <exe> [ico]');
  stamp(exe, ico).then(() => {
    const out = execFileSync('powershell.exe', ['-NoProfile', '-Command',
      `(Get-Item -LiteralPath ${JSON.stringify(exe)}).VersionInfo | Select-Object FileVersion,ProductVersion,ProductName | ConvertTo-Json -Compress`],
    { encoding: 'utf8',env:require('../src/windows-shell.cjs').shellEnv() }).trim();
    console.log(out);
  });
}

module.exports = { stamp };