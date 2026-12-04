'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), os = require('node:os'), path = require('node:path'), crypto = require('node:crypto');
const {execFileSync} = require('node:child_process');
const {Updater} = require('../src/updater.cjs');
const {APP_ID, platformFeeds, GITHUB_API, newer, verifyManifest, allowedDownload} = require('../src/update-protocol.cjs');
const {feedName, serverFeed} = platformFeeds();
const {install, fingerprint, verifyBundle, waitForShutdown} = require('../src/update-helper.cjs');
const {Store} = require('../src/store.cjs');
function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(),'coze-update-'));
  t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
  const keys=crypto.generateKeyPairSync('ed25519');
  const publicKey=keys.publicKey.export({type:'spki',format:'pem'});
  const sign=data=>{const b=Buffer.from(JSON.stringify(data));return {payload:b.toString('base64'),signature:crypto.sign(null,b,keys.privateKey).toString('base64')};};
  const {platform, arch} = platformFeeds();
  const data={schema:1,appId:APP_ID,platform,arch,version:'2.4.15',size:3,
    sha256:crypto.createHash('sha256').update('zip').digest('hex'),
    urls:['https://soft.jiunai.tech/download/zhijinhua-ai-workbench-2415','https://github.com/Ian6733227/coze-account-browser/releases/download/v2.4.15/test.zip']};
  return {root,publicKey,sign,data};
}
test('signed metadata rejects tampering, foreign apps and unsafe download links',t=>{
  const f=fixture(t);
  assert.equal(verifyManifest(f.sign(f.data),f.publicKey).version,'2.4.15');
  const bad=f.sign(f.data);bad.payload=Buffer.from(JSON.stringify({...f.data,version:'9.9.9'})).toString('base64');
  assert.throws(()=>verifyManifest(bad,f.publicKey),/签名/);
  for(const data of [{...f.data,appId:'other'},{...f.data,urls:['https://evil.example/app.zip']},{...f.data,size:-1}])assert.throws(()=>verifyManifest(f.sign(data),f.publicKey));
  assert.equal(newer('2.4.14','2.4.9'),true);
  assert.equal(newer('2.4.14','2.4.14'),false);
  assert.equal(newer('2.4.9','2.4.14'),false);
  assert.equal(allowedDownload('https://soft.jiunai.tech@evil.example/downloads/ai-workbench/app.zip'),false);
});
test('automatic source fallback and in-flight checks are serialized',async t=>{
  const f=fixture(t),calls=[];
  const updater=new Updater({...f,version:'2.4.14',fetch:async url=>{
    calls.push(url);
    if(url===serverFeed)throw new Error('offline server');
    if(url===GITHUB_API)return Response.json({assets:[{name:feedName,browser_download_url:f.data.urls[1]}]});
    return Response.json(f.sign(f.data));
  }});
  const [a,b]=await Promise.all([updater.check(),updater.check()]);
  assert.equal(a.phase,'available');assert.equal(b.resolvedSource,'github');
  assert.equal(calls.filter(x=>x===GITHUB_API).length,1);
  updater.preferences('server',false);
  assert.equal(new Updater({...f,version:'2.4.14'}).source,'server');
  assert.equal((await updater.check()).phase,'error');
});
test('automatic mode can find a newer GitHub release when the server feed is stale',async t=>{
  const f=fixture(t);
  const updater=new Updater({...f,version:'2.4.14',fetch:async url=>{
    if(url===serverFeed)return Response.json(f.sign({...f.data,version:'2.4.13'}));
    if(url===GITHUB_API)return Response.json({assets:[{name:feedName,browser_download_url:f.data.urls[1]}]});
    return Response.json(f.sign(f.data));
  }});
  assert.equal((await updater.check()).version,'2.4.15');
});
test('refresh schedule and theme settings survive each other without changing accounts',t=>{
  const f=fixture(t),s=new Store(f.root),bytes=fs.readFileSync(s.file);
  s.setRefreshMinutes(30);s.setTheme('graphite');s.setSidebarCollapsed(true);
  const next=new Store(f.root);
  assert.equal(next.refreshMinutes,30);assert.equal(next.theme,'graphite');
  assert.deepEqual(fs.readFileSync(s.file),bytes);
  assert.throws(()=>s.setRefreshMinutes(1));
});
test('native download verification, fallback and replacement preserve the existing app on tamper', {skip:process.platform!=='darwin'}, async t=>{
  const f=fixture(t),apps=path.join(os.homedir(),'Applications');
  fs.mkdirSync(apps,{recursive:true});
  const target=path.join(apps,'Workbench-update-test-'+crypto.randomUUID()+'.app');
  const stage=fs.mkdtempSync(path.join(apps,'.ai-workbench-update-'));
  t.after(()=>{fs.rmSync(target,{recursive:true,force:true});fs.rmSync(stage,{recursive:true,force:true});});
  function make(app,version){
    fs.mkdirSync(path.join(app,'Contents/MacOS'),{recursive:true});
    fs.copyFileSync('/usr/bin/true',path.join(app,'Contents/MacOS/Stub'));
    fs.chmodSync(path.join(app,'Contents/MacOS/Stub'),0o755);
    fs.writeFileSync(path.join(app,'Contents/Info.plist'),'<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>'+APP_ID+'</string><key>CFBundleExecutable</key><string>Stub</string><key>CFBundleShortVersionString</key><string>'+version+'</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>');
    execFileSync('/usr/bin/codesign',['--force','--deep','--sign','-',app],{stdio:'pipe'});
  }
  make(target,'2.4.14');
  const incoming=path.join(stage,'智进化 AI 工作台.app');make(incoming,'2.4.15');
  const archive=path.join(f.root,'update.zip');
  execFileSync('/usr/bin/ditto',['-c','-k','--keepParent',incoming,archive]);
  const bytes=fs.readFileSync(archive),data={...f.data,size:bytes.length,sha256:crypto.createHash('sha256').update(bytes).digest('hex')};
  const updater=new Updater({...f,version:'2.4.14',appPath:target,fetch:async url=>{
    if(url===serverFeed)return Response.json(f.sign(data));
    if(url===data.urls[0])throw new Error('first download offline');
    return new Response(bytes);
  }});
  await updater.check();await updater.download();
  assert.equal(updater.state.phase,'ready');
  const restored=new Updater({...f,version:'2.4.14',appPath:target,fetch:async()=>{throw new Error('no redownload');}});
  assert.equal((await restored.check()).phase,'ready');
  assert.equal(restored.prepared.stage,updater.prepared.stage);
  const p=updater.prepared;t.after(()=>fs.rmSync(p.stage,{recursive:true,force:true}));
  const plan={target,incoming:p.incoming,backup:path.join(p.stage,'previous.app'),oldVersion:'2.4.14',version:'2.4.15',expected:fingerprint(target)};
  const original=fingerprint(target);
  fs.appendFileSync(path.join(p.incoming,'Contents/MacOS/Stub'),'bad');
  await assert.rejects(install(plan));
  assert.equal(fingerprint(target),original);
  fs.cpSync(incoming,p.incoming,{recursive:true,force:true});
  await assert.rejects(install({...plan,backup:path.join(f.root,'outside.app')}),/暂存/);
  await assert.rejects(install(plan,{renameSync(){throw new Error('injected swap failure');}}),/injected/);
  assert.equal(fingerprint(target),original,'old app rolled back after first rename');
  assert.equal((await install(plan)).phase,'installed');
  verifyBundle(target,'2.4.15');verifyBundle(plan.backup,'2.4.14');
  const afterInstall=fingerprint(target);
  fs.rmSync(path.join(f.root,'Updates'),{recursive:true,force:true});
  const bad=new Updater({...f,version:'2.4.14',appPath:target,fetch:async url=>url===serverFeed?Response.json(f.sign(data)):new Response(Buffer.from('bad'))});
  await bad.check();await assert.rejects(bad.download(),/下载失败/);
  assert.equal(bad.state.phase,'error');
  assert.equal(fingerprint(target),afterInstall);
});

test('detached installer requires both exited parent and successful shutdown receipt',async t=>{
  const f=fixture(t),shutdown=path.join(f.root,'shutdown-ok');
  const plan={pid:process.pid,started:'different process start',shutdown,nonce:'expected'};
  await assert.rejects(waitForShutdown(plan));
  fs.writeFileSync(shutdown,'wrong');await assert.rejects(waitForShutdown(plan),/退出保存/);
  fs.writeFileSync(shutdown,'expected');await waitForShutdown(plan);
});
