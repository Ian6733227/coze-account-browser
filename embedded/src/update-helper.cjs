'use strict';
// Runs as a detached Node process only after a user chooses restart/update.
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const {execFileSync} = require('node:child_process');
const {APP_ID} = require('./update-protocol.cjs');
function run(command, args) { return execFileSync(command, args, {encoding:'utf8', timeout:30000}).trim(); }
function info(app, key) { return run('/usr/libexec/PlistBuddy', ['-c', 'Print ' + key, path.join(app, 'Contents/Info.plist')]); }
function digest(file) { return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex'); }
function fingerprint(app) {
  const stat = fs.lstatSync(app);
  if (!stat.isDirectory() || stat.isSymbolicLink()) throw new Error('应用路径无效。');
  return JSON.stringify([stat.dev, stat.ino, info(app, 'CFBundleShortVersionString'),
    digest(path.join(app, 'Contents/_CodeSignature/CodeResources'))]);
}
function verifyBundle(app, version) {
  if (info(app, 'CFBundleIdentifier') !== APP_ID || info(app, 'CFBundleShortVersionString') !== version) throw new Error('安装包身份不匹配。');
  run('/usr/bin/codesign', ['--verify', '--deep', '--strict', app]);
  const base = fs.realpathSync(app);
  function visit(directory) {
    for (const name of fs.readdirSync(directory)) {
      const file = path.join(directory, name), stat = fs.lstatSync(file);
      if (stat.isSymbolicLink()) {
        const resolved = fs.realpathSync(file);
        if (resolved !== base && !resolved.startsWith(base + path.sep)) throw new Error('安装包链接越出应用。');
      } else if (stat.isDirectory()) visit(file);
    }
  }
  visit(app);
}
function allowedTarget(app) {
  const parent = path.dirname(app);
  return !fs.lstatSync(app).isSymbolicLink() && ['/Applications', path.join(os.homedir(), 'Applications')].includes(parent) &&
    fs.realpathSync(parent) === parent && app.endsWith('.app');
}
async function install(plan, operations = fs) {
  if (!allowedTarget(plan.target)) throw new Error('请先将应用放到应用程序目录。');
  const directory = path.dirname(plan.incoming);
  if (path.dirname(directory) !== path.dirname(plan.target) || !path.basename(directory).startsWith('.ai-workbench-update-') || fs.realpathSync(directory) !== directory || plan.backup !== path.join(directory, 'previous.app')) throw new Error('更新暂存位置无效。');
  if (fingerprint(plan.target) !== plan.expected) throw new Error('应用已被其他安装操作更新，本次停止。');
  verifyBundle(plan.target, plan.oldVersion);
  verifyBundle(plan.incoming, plan.version);
  const lock = path.join(path.dirname(plan.target), '.' + path.basename(plan.target) + '.update.lock');
  try { fs.mkdirSync(lock, {mode:0o700}); }
  catch (error) { throw new Error('更新锁未释放，请保留当前应用并检查 ' + lock + '：' + error.message); }
  fs.writeFileSync(path.join(lock,'owner.json'),JSON.stringify({pid:process.pid,at:Date.now()}),{mode:0o600});
  let moved = false;
  try {
    if (fingerprint(plan.target) !== plan.expected) throw new Error('应用已经变化，本次停止。');
    if (fs.existsSync(plan.backup)) throw new Error('回退位置已存在。');
    fs.renameSync(plan.target, plan.backup);
    moved = true;
    operations.renameSync(plan.incoming, plan.target);
    verifyBundle(plan.target, plan.version);
    return {phase:'installed', version:plan.version, backup:plan.backup};
  } catch (error) {
    if (moved) {
      const failures=[];
      try { if (fs.existsSync(plan.target)) fs.renameSync(plan.target, path.join(directory, 'failed-update.app')); }
      catch (rollback) { failures.push(rollback.message); }
      try { if (!fs.existsSync(plan.target)) fs.renameSync(plan.backup, plan.target); }
      catch (rollback) { failures.push(rollback.message); }
      if (failures.length) error.message += '；回退未确认：' + failures.join('；') + '。旧包位置：' + plan.backup;
    }
    throw error;
  } finally { fs.unlinkSync(path.join(lock,'owner.json')); fs.rmdirSync(lock); }
}
async function waitForShutdown(plan) {
  const deadline = Date.now() + 90000;
    let exited = false;
    while (Date.now() < deadline) {
      try {
        process.kill(plan.pid, 0);
        if (run('/bin/ps', ['-p', String(plan.pid), '-o', 'lstart=']) !== plan.started) { exited = true; break; }
      } catch { exited = true; break; }
      await new Promise(resolve => setTimeout(resolve, 200));
    }
    if (!exited || fs.readFileSync(plan.shutdown, 'utf8') !== plan.nonce) throw new Error('旧版退出保存尚未确认，更新已取消。');
}
async function main(planFile) {
  const plan = JSON.parse(fs.readFileSync(planFile, 'utf8'));
  const resultFile = path.join(path.dirname(planFile), 'result.json');
  const record = result => { for(const file of [resultFile,plan.result].filter(Boolean)) { try {fs.writeFileSync(file,JSON.stringify({...result,at:Date.now()}),{mode:0o600});} catch {} } };
  const reopen = () => {const env={...process.env};delete env.ELECTRON_RUN_AS_NODE;execFileSync('/usr/bin/open',['-a',plan.target,'--args',...(plan.relaunchArgs || [])],{env,timeout:15000});};
  try {
    await waitForShutdown(plan);
    const result = await install(plan);
    record(result);
    reopen();
  } catch (error) {
    record({phase:'failed',message:error.message,backup:plan.backup});
    try {reopen();} catch {}
    process.exitCode = 1;
  }
}
if (require.main === module) {
  if(process.argv[2] === '--verify-bundle') {verifyBundle(process.argv[3],process.argv[4]);}
  else main(process.argv[2]);
}
module.exports = {fingerprint, verifyBundle, allowedTarget, install, waitForShutdown};
