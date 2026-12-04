'use strict';
const crypto = require('node:crypto');
const APP_ID = 'cn.local.cozeaccounts.browser';
const FEED_NAME = 'update-macos-arm64.json';
const SERVER_FEED = 'https://soft.jiunai.tech/updates/ai-workbench/macos-arm64.json';
const FEED_NAME_WIN = 'update-windows-x64.json';
const SERVER_FEED_WIN = 'https://soft.jiunai.tech/updates/ai-workbench/windows-x64.json';
const GITHUB_API = 'https://api.github.com/repos/Ian6733227/coze-account-browser/releases/latest';

const DARWIN_ARM64 = Object.freeze({ platform: 'darwin', arch: 'arm64' });
const WIN_X64 = Object.freeze({ platform: 'win32', arch: 'x64' });

function tryRuntimeIdentity() {
  if (process.platform === 'win32') return WIN_X64;
  if (process.platform === 'darwin') return { platform: 'darwin', arch: process.arch === 'arm64' ? 'arm64' : 'x64' };
  return null;
}

function platformFeeds(identity = tryRuntimeIdentity()) {
  if (!identity) return { feedName: FEED_NAME, serverFeed: SERVER_FEED, ...DARWIN_ARM64 };
  if (identity.platform === 'win32') return { feedName: FEED_NAME_WIN, serverFeed: SERVER_FEED_WIN, ...identity };
  return { feedName: FEED_NAME, serverFeed: SERVER_FEED, ...identity };
}

function versionParts(value) {
  if (typeof value !== 'string' || !/^\d{1,4}\.\d{1,4}\.\d{1,4}$/.test(value)) throw new Error('版本号无效。');
  return value.split('.').map(Number);
}
function newer(version, current) {
  const a = versionParts(version), b = versionParts(current);
  for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return a[i] > b[i];
  return false;
}
function allowedDownload(value) {
  try {
    const u = new URL(value);
    if (u.protocol !== 'https:' || u.username || u.password || u.port || u.search || u.hash) return false;
    return (u.hostname === 'github.com' && u.pathname.startsWith('/Ian6733227/coze-account-browser/releases/download/')) ||
      (u.hostname === 'soft.jiunai.tech' && /^\/download\/zhijinhua-ai-workbench-\d+$/.test(u.pathname));
  } catch { return false; }
}
function verifyManifest(envelope, publicKey, expect = tryRuntimeIdentity() || DARWIN_ARM64) {
  if (!envelope || typeof envelope.payload !== 'string' || envelope.payload.length > 48000 ||
      typeof envelope.signature !== 'string' || !/^[A-Za-z0-9+/=]+$/.test(envelope.payload) ||
      !/^[A-Za-z0-9+/=]+$/.test(envelope.signature)) throw new Error('更新说明格式无效。');
  const bytes = Buffer.from(envelope.payload, 'base64');
  const signature = Buffer.from(envelope.signature, 'base64');
  if (signature.length !== 64 || !crypto.verify(null, bytes, publicKey, signature)) throw new Error('更新签名校验失败。');
  const data = JSON.parse(bytes.toString('utf8'));
  versionParts(data.version);
  if (data.schema !== 1 || data.appId !== APP_ID || data.platform !== expect.platform || data.arch !== expect.arch ||
      !Number.isSafeInteger(data.size) || data.size < 1 || data.size > 512 * 1024 * 1024 ||
      typeof data.sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(data.sha256) ||
      !Array.isArray(data.urls) || !data.urls.length || data.urls.length > 2 || !data.urls.every(allowedDownload)) {
    throw new Error('更新说明与此应用不匹配。');
  }
  return data;
}
module.exports = {APP_ID, FEED_NAME, SERVER_FEED, FEED_NAME_WIN, SERVER_FEED_WIN, GITHUB_API, platformFeeds,
  tryRuntimeIdentity, DARWIN_ARM64, WIN_X64, versionParts, newer, allowedDownload, verifyManifest};