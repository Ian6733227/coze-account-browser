'use strict';
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { timingSafeEqual } = require('node:crypto');
const { isWin, secureChmod } = require('./platform.cjs');

const MARKER = 'endpoint.json';

function randomToken() {
  return crypto.randomBytes(32).toString('base64url');
}

function tokenFromMarker(marker) {
  return typeof marker?.token === 'string' && /^[A-Za-z0-9_-]{32,128}$/.test(marker.token) ? marker.token : null;
}

function readMarkerFile(directory) {
  const file = path.join(directory, MARKER);
  if (!fs.existsSync(file)) return null;
  const stat = fs.lstatSync(file);
  if (!stat.isFile() || stat.isSymbolicLink() || (!isWin && (stat.uid !== process.getuid() || (stat.mode & 0o077)))) throw new Error('本机控制通道权限不正确。');
  return JSON.parse(fs.readFileSync(file, 'utf8'));
}

function writeMarkerFile(directory, payload) {
  const file = path.join(directory, MARKER);
  fs.writeFileSync(file, JSON.stringify(payload) + '\n', { flag: 'wx', ...(isWin ? {} : { mode: 0o600 }) });
  if (!isWin) secureChmod(file, 0o600);
}

function replaceMarkerFile(directory, payload) {
  const file = path.join(directory, MARKER);
  const tmp = path.join(directory, `.${MARKER}.${process.pid}.tmp`);
  fs.writeFileSync(tmp, JSON.stringify(payload) + '\n', { flag: 'wx', ...(isWin ? {} : { mode: 0o600 }) });
  if (!isWin) secureChmod(tmp, 0o600);
  fs.renameSync(tmp, file);
}

function compareToken(provided, expected) {
  if (typeof provided !== 'string' || typeof expected !== 'string') return false;
  const a = Buffer.from(provided), b = Buffer.from(expected);
  if (a.length !== b.length) return false;
  return timingSafeEqual(a, b);
}

function requestAuth(request) {
  return typeof request?.auth === 'string' ? request.auth : null;
}

module.exports = {
  MARKER, randomToken, tokenFromMarker, readMarkerFile, writeMarkerFile, replaceMarkerFile,
  compareToken, requestAuth
};