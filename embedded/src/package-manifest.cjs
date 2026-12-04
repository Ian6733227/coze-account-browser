'use strict';
const fs = require('./physical-fs.cjs');
const path = require('node:path');
const crypto = require('node:crypto');

const MANIFEST_NAME = 'package-content-manifest.json';

function hashFile(file) {
  return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

function buildManifest(root, filter = () => true) {
  const base = fs.realpathSync(root);
  const files = {};
  function walk(directory, rel = '') {
    for (const name of fs.readdirSync(directory)) {
      const file = path.join(directory, name);
      const stat = fs.lstatSync(file);
      const relative = rel ? path.join(rel, name) : name;
      if (stat.isSymbolicLink()) throw new Error('清单生成时发现符号链接：' + relative);
      if (stat.isDirectory()) walk(file, relative);
      else if (filter(relative, file, stat)) files[relative.replace(/\\/g, '/')] = hashFile(file);
    }
  }
  walk(base);
  return { schema: 1, root: path.basename(base), files };
}

function verifyManifestTree(root, manifest) {
  const base = fs.realpathSync(root);
  if (!manifest || manifest.schema !== 1 || !manifest.files || typeof manifest.files !== 'object') {
    throw new Error('安装包内容清单无效。');
  }
  const seen = new Set();
  for (const [relative, expected] of Object.entries(manifest.files)) {
    if (relative.includes('..') || path.isAbsolute(relative)) throw new Error('安装包清单路径无效。');
    const file = path.join(base, relative);
    const stat = fs.lstatSync(file);
    if (stat.isSymbolicLink() || !stat.isFile()) throw new Error('安装包内容被替换：' + relative);
    const actual = hashFile(file);
    if (actual !== expected) throw new Error('安装包内容校验失败：' + relative);
    seen.add(relative);
  }
  function walkExtra(directory, rel = '') {
    for (const name of fs.readdirSync(directory)) {
      const file = path.join(directory, name);
      const stat = fs.lstatSync(file);
      const relative = (rel ? rel + '/' : '') + name;
      if (stat.isSymbolicLink()) {
        const resolved = fs.realpathSync(file);
        if (resolved !== base && !resolved.startsWith(base + path.sep)) throw new Error('安装包链接越出应用目录。');
      }
      if (stat.isDirectory()) walkExtra(file, relative);
      else if (!seen.has(relative)) {
        const norm = relative.replace(/\\/g, '/');
        if (norm.endsWith('/' + MANIFEST_NAME) || norm === MANIFEST_NAME) continue;
        throw new Error('安装包包含未验证文件：' + relative);
      }
    }
  }
  walkExtra(base);
}

function manifestPath(appRoot) {
  return path.join(appRoot, 'resources', 'app', MANIFEST_NAME);
}

module.exports = { MANIFEST_NAME, buildManifest, verifyManifestTree, manifestPath, hashFile };