'use strict';
const net = require('node:net');
const fs = require('node:fs');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { isWin, controlEndpoint, secureChmod, rootDigest } = require('./platform.cjs');
const {
  randomToken, tokenFromMarker, readMarkerFile, writeMarkerFile, replaceMarkerFile,
  compareToken, requestAuth
} = require('./control-auth.cjs');

const LIMIT = 16384;

function endpoint(root) {
  const target = controlEndpoint(root);
  if (target.transport === 'unix') return { transport: 'unix', directory: target.directory, socket: target.socket, address: target.socket };
  return { transport: 'pipe', directory: target.directory, pipe: target.pipe, address: target.pipe };
}

function assertPrivateDirectory(directory) {
  const stat = fs.lstatSync(directory);
  if (!stat.isDirectory() || stat.isSymbolicLink()) throw new Error('本机控制目录权限不正确。');
  if (isWin) require('./windows-private.cjs').check(directory);
  if (!isWin) {
    if (stat.uid !== process.getuid() || (stat.mode & 0o077)) throw new Error('本机控制目录权限不正确。');
  }
}

function assertPrivateSocket(socketPath) {
  const socket = fs.lstatSync(socketPath);
  if (!socket.isSocket() || socket.isSymbolicLink()) throw new Error('本机控制通道权限不正确。');
  if (!isWin && (socket.uid !== process.getuid() || (socket.mode & 0o077))) throw new Error('本机控制通道权限不正确。');
}

function validateMarker(root, marker, requireLive = false) {
  if (!marker) {
    if (requireLive) throw new Error('本机控制通道权限不正确。');
    return null;
  }
  if (marker.digest !== rootDigest(root) || !tokenFromMarker(marker)) throw new Error('本机控制目录权限不正确。');
  return marker;
}

function privateEndpoint(root, requireLive = false) {
  const target = endpoint(root);
  if (!fs.existsSync(target.directory)) {
    throw Object.assign(new Error('本机控制通道尚未启动。'), { code: 'ENOENT' });
  }
  assertPrivateDirectory(target.directory);
  const marker = validateMarker(root, readMarkerFile(target.directory), requireLive);
  if (requireLive && target.transport === 'unix') assertPrivateSocket(target.socket);
  return { ...target, token: marker ? tokenFromMarker(marker) : null };
}

function ensureControlDirectory(root) {
  const target = endpoint(root);
  const parent = path.dirname(target.directory);
  // Unix endpoint lives directly in the system/user temporary directory;
  // never chmod/adopt that shared parent. Only our leaf must be private.
  if (isWin) fs.mkdirSync(parent, { recursive: true });
  if (fs.existsSync(target.directory)) {
    assertPrivateDirectory(target.directory);
    return target;
  }
  try {
    fs.mkdirSync(target.directory, isWin ? undefined : { mode: 0o700 });
  } catch (error) {
    if (error.code !== 'EEXIST') throw error;
    assertPrivateDirectory(target.directory);
  }
  if (isWin) require('./windows-private.cjs').check(target.directory, true);
  else secureChmod(target.directory, 0o700);
  return target;
}

async function probeAddress(address) {
  return new Promise((resolve, reject) => {
    const probe = net.createConnection(address);
    probe.once('connect', () => { probe.destroy(); resolve(true); });
    probe.once('error', error => {
      probe.destroy();
      if (['ECONNREFUSED', 'ENOENT', 'ECONNRESET'].includes(error.code)) resolve(false);
      else reject(error);
    });
    probe.setTimeout(1000, () => { probe.destroy(); reject(new Error('已有控制通道未响应；未覆盖。')); });
  });
}

async function prepareListenTarget(root) {
  const target = ensureControlDirectory(root);
  assertPrivateDirectory(target.directory);
  const marker = readMarkerFile(target.directory);
  if (marker && marker.digest !== rootDigest(root)) throw new Error('本机控制目录权限不正确。');
  if (!isWin && fs.existsSync(target.socket) && !fs.lstatSync(target.socket).isSocket()) {
    throw new Error('本机控制通道权限不正确。');
  }
  let alive = false;
  try { alive = await probeAddress(target.address); } catch (error) { throw error; }
  if (alive) throw new Error('已有浏览器控制通道，未覆盖。');
  if (marker) {
    try { fs.unlinkSync(path.join(target.directory, 'endpoint.json')); } catch { /* Stale marker from a exited server. */ }
  }
  if (!isWin && fs.existsSync(target.socket)) {
    assertPrivateSocket(target.socket);
    fs.unlinkSync(target.socket);
  }
  return target;
}

function attachServer(target, root, dispatch, controlToken) {
  const clients = new Set();
  const state = { stopped: false, pending: 0, queue: Promise.resolve() };
  const server = net.createServer(client => {
    clients.add(client); client.once('close', () => clients.delete(client)); client.on('error', () => {});
    client.setTimeout(5000, () => client.destroy());
    let bytes = 0, input = Buffer.alloc(0), handled = false;
    const reply = value => { if (!client.destroyed) client.end(JSON.stringify(value) + '\n'); };
    client.on('data', data => {
      if (handled) return;
      bytes += data.length;
      if (bytes > LIMIT) { handled = true; reply({ok:false, error:{code:'REQUEST_TOO_LARGE',message:'请求过大。'}}); return; }
      input = Buffer.concat([input, data]);
      const end = input.indexOf(10); if (end < 0) return;
      handled = true;
      let request;
      try { request = JSON.parse(input.subarray(0, end).toString('utf8')); }
      catch { reply({ok:false,error:{code:'INVALID_JSON',message:'请求必须是一行JSON。'}}); return; }
      if (!compareToken(requestAuth(request), controlToken)) {
        reply({ok:false,error:{code:'AUTH_FAILED',message:'控制认证失败。'}});
        return;
      }
      const requestId = typeof request?.requestId === 'string' && /^[a-zA-Z0-9-]{1,64}$/.test(request.requestId) ? request.requestId : null;
      if (state.pending >= 32 || state.stopped) { reply({ok:false,requestId,error:{code:'BUSY',message:'浏览器忙，请稍后重试。'}}); return; }
      state.pending++;
      const task = state.queue.then(() => {
        if (client.destroyed || state.stopped) throw Object.assign(new Error('请求已取消。'), {code:'CANCELLED'});
        return dispatch(request);
      });
      state.queue = task.catch(() => {});
      task.then(result => reply({ok:true,requestId,result}), error => reply({ok:false,requestId,error:{code:error.code || 'COMMAND_FAILED',message:error.message || '操作未完成。'}})).finally(() => state.pending--);
    });
  });
  server.maxConnections = 32;
  return { server, clients, state };
}

async function listen(target, root, dispatch) {
  const controlToken = randomToken();
  const ctx = attachServer(target, root, dispatch, controlToken);
  await new Promise((resolve, reject) => {
    ctx.server.once('error', reject);
    ctx.server.listen(target.address, resolve);
  });
  if (target.transport === 'unix') secureChmod(target.socket, 0o600);
  const markerPayload = { digest: rootDigest(root), pid: process.pid, at: Date.now(), token: controlToken };
  if (readMarkerFile(target.directory)) replaceMarkerFile(target.directory, markerPayload);
  else writeMarkerFile(target.directory, markerPayload);
  ctx.server.on('error', () => {});
  return { socket: target.address, transport: target.transport, close: async () => {
    ctx.state.stopped = true;
    for (const client of ctx.clients) client.destroy();
    await new Promise(resolve => ctx.server.close(resolve));
    await ctx.state.queue;
    try { fs.unlinkSync(path.join(target.directory, 'endpoint.json')); } catch { /* Best effort. */ }
  } };
}

async function startServer(root, dispatch) {
  return listen(await prepareListenTarget(root), root, dispatch);
}

async function createServer(root, dispatch) {
  try { return await startServer(root, dispatch); }
  catch (error) {
    if (!isWin && error.code === 'EEXIST') return listen(endpoint(root), root, dispatch);
    throw error;
  }
}

function request(root, command, options = {}, timeout = 10000) {
  return new Promise((resolve, reject) => {
    let target;
    try { target = privateEndpoint(root, true); }
    catch (error) { reject(error); return; }
    if (!target.token) { reject(new Error('本机控制通道权限不正确。')); return; }
    const requestId = randomUUID(); const client = net.createConnection(target.address);
    let output = Buffer.alloc(0), settled = false;
    const finish = (error, value) => { if (settled) return; settled = true; clearTimeout(timer); client.destroy(); if (error) reject(error); else resolve(value); };
    const timer = setTimeout(() => finish(Object.assign(new Error('控制请求超时；请先查询状态，不自动重复操作。'), {code:'TIMEOUT'})), timeout);
    client.once('connect', () => client.write(JSON.stringify({v:1,requestId,auth:target.token,command,...options}) + '\n'));
    client.on('data', data => {
      output = Buffer.concat([output, data]);
      if (output.length > 1024 * 1024) { finish(new Error('响应过大。')); return; }
      const end = output.indexOf(10); if (end < 0) return;
      try {
        const reply = JSON.parse(output.subarray(0, end).toString('utf8'));
        if (reply.requestId !== requestId) throw new Error('响应与请求不匹配。');
        finish(null, reply);
      } catch (error) { finish(error); }
    });
    client.once('error', error => finish(error));
    client.once('end', () => { if (!settled) finish(new Error('控制通道提前关闭。')); });
  });
}

module.exports = { endpoint, createServer, request, privateEndpoint, LIMIT };