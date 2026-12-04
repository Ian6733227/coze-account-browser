'use strict';
const {shellEnv}=require('./windows-shell.cjs');
const fs = require('node:fs');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
const { windowsUpdateFolder } = require('./branding.cjs');

function archiveManifestHash(archive, data) {
  const bytes = fs.readFileSync(archive);
  if (bytes.length !== data.size || crypto.createHash('sha256').update(bytes).digest('hex') !== data.sha256) {
    throw new Error('更新原始压缩包校验失败。');
  }
  const q = "'" + archive.replace(/'/g, "''") + "'";
  const entry = windowsUpdateFolder + '/resources/app/package-content-manifest.json';
  const script = `$ErrorActionPreference='Stop';Add-Type -AssemblyName System.IO.Compression.FileSystem;` +
    `$z=[IO.Compression.ZipFile]::OpenRead(${q});try{` +
    `$entries=@($z.Entries|Where-Object {$_.FullName.Replace('\\','/') -eq '${entry}'});` +
    `if($entries.Count -ne 1 -or $entries[0].Length -gt 1048576){throw 'Invalid manifest entry'};` +
    `$s=$entries[0].Open();$m=New-Object System.IO.MemoryStream;try{$s.CopyTo($m);[Convert]::ToBase64String($m.ToArray())}finally{$s.Dispose();$m.Dispose()}` +
    `}finally{$z.Dispose()}`;
  const raw = execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', script],
    { env:shellEnv(), encoding: 'utf8', timeout: 30000, maxBuffer: 2 * 1024 * 1024, windowsHide: true }).trim();
  return crypto.createHash('sha256').update(Buffer.from(raw, 'base64')).digest('hex');
}
module.exports = { archiveManifestHash };
