'use strict';
const fs = require('node:fs');
const path = require('node:path');

function pngIco(pngPath, icoPath) {
  const png = fs.readFileSync(pngPath);
  if (png.length < 24 || png.readUInt32BE(0) !== 0x89504e47) throw new Error('需要 PNG 源图。');
  const header = Buffer.alloc(6);
  header.writeUInt16LE(0, 0);
  header.writeUInt16LE(1, 2);
  header.writeUInt16LE(1, 4);
  const entry = Buffer.alloc(16);
  entry.writeUInt8(0, 0);
  entry.writeUInt8(0, 1);
  entry.writeUInt8(0, 2);
  entry.writeUInt16LE(1, 4);
  entry.writeUInt16LE(32, 6);
  entry.writeUInt32LE(png.length, 8);
  entry.writeUInt32LE(6 + 16, 12);
  fs.writeFileSync(icoPath, Buffer.concat([header, entry, png]));
}

if (require.main === module) {
  const png = process.argv[2] || path.join(__dirname, '../assets/zhijinhua-app.png');
  const ico = process.argv[3] || path.join(__dirname, '../assets/ZhijinhuaApp.ico');
  pngIco(png, ico);
  console.log(ico);
}

module.exports = { pngIco };