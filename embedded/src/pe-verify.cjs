'use strict';
const {shellEnv}=require('./windows-shell.cjs');
const fs = require('node:fs');

const IMAGE_FILE_MACHINE_AMD64 = 0x8664;

function readUInt16(buf, off) { return buf.readUInt16LE(off); }
function readUInt32(buf, off) { return buf.readUInt32LE(off); }

function verifyPeX64(exePath, { productVersion, fileVersion, internalName } = {}) {
  const buf = fs.readFileSync(exePath);
  if (buf.length < 0x200) throw new Error('可执行文件过短。');
  if (readUInt16(buf, 0) !== 0x5a4d) throw new Error('缺少 MZ 头。');
  const peOff = readUInt32(buf, 0x3c);
  if (peOff + 24 > buf.length || buf.toString('ascii', peOff, peOff + 4) !== 'PE\0\0') {
    throw new Error('缺少 PE 头。');
  }
  const machine = readUInt16(buf, peOff + 4);
  if (machine !== IMAGE_FILE_MACHINE_AMD64) throw new Error('可执行文件不是 x64 PE（machine=0x' + machine.toString(16) + '）。');
  const optionalMagic = readUInt16(buf, peOff + 24);
  if (optionalMagic !== 0x20b) throw new Error('可执行文件不是 PE32+ 格式。');

  if (productVersion || fileVersion || internalName) {
    const info = readVersionInfo(exePath);
    if (productVersion && info.productVersion !== productVersion) throw new Error('ProductVersion 不匹配：' + JSON.stringify({expected:productVersion,actual:info.productVersion}));
    if (fileVersion && info.fileVersion !== fileVersion) throw new Error('FileVersion 不匹配：' + JSON.stringify({expected:fileVersion,actual:info.fileVersion}));
    if (internalName && info.internalName && !info.internalName.includes(internalName.slice(0, 8))) {
      throw new Error('内部名称元数据不匹配。');
    }
  }
  return { machine, pePlus: true };
}

function readVersionInfo(exePath) {
  try {
    const { execFileSync } = require('node:child_process');
    const out = execFileSync('powershell.exe', ['-NoProfile', '-Command',
      `$i=[System.Diagnostics.FileVersionInfo]::GetVersionInfo(${"\'" + exePath.replace(/'/g, "''") + "\'"});` +
      '@{ProductVersion=$i.ProductVersion;FileVersion=$i.FileVersion;CompanyName=$i.CompanyName;ProductName=$i.ProductName;InternalName=$i.InternalName} | ConvertTo-Json -Compress'],
    { env:shellEnv(), encoding: 'utf8', timeout: 45000, windowsHide:true }).trim();
    const raw = JSON.parse(out);
    return Object.fromEntries(Object.entries(raw).map(([key, value]) => [key[0].toLowerCase() + key.slice(1), value]));
  } catch (cause) {
    throw new Error('无法读取可执行程序版本信息。', {cause});
  }
}

module.exports = { verifyPeX64, IMAGE_FILE_MACHINE_AMD64 };