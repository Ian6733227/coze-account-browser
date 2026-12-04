'use strict';
// Only entered with --self-test and an explicitly isolated --data-root.
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
const {APP_ID,platformFeeds}=require('../src/update-protocol.cjs');
const {serverFeed:SERVER_FEED,platform,arch}=platformFeeds();
exports.run=async({app,browser,store,updater,root})=>{
  const done=path.join(root,'e2e-next.json');
  if(process.argv.includes('--update-e2e-check')){
    assert.equal(app.getVersion(),'2.4.15');
    for(const a of store.accounts){const cookies=await browser.entry(a.id).session.cookies.get({name:'upgrade-fixture'});assert.equal(cookies.length,1);assert.equal(cookies[0].value,a.id);}
    fs.writeFileSync(done,JSON.stringify({pass:true,version:app.getVersion(),accounts:store.accounts.length}));
    console.log('PASS real detached update retains encrypted synthetic session cookies');return;
  }
  for(const a of store.accounts)await browser.entry(a.id).session.cookies.set({url:'https://www.coze.cn',name:'upgrade-fixture',value:a.id,expirationDate:Date.now()/1000+86400});
  const cfg=JSON.parse(fs.readFileSync(path.join(root,'e2e-config.json'))),bytes=fs.readFileSync(cfg.archive);
  const keys=cfg.testKeys || crypto.generateKeyPairSync('ed25519');updater.publicKey=cfg.testKeys ? keys.publicKey : keys.publicKey.export({type:'spki',format:'pem'});
  const data={schema:1,appId:APP_ID,platform,arch,version:'2.4.15',size:bytes.length,sha256:crypto.createHash('sha256').update(bytes).digest('hex'),urls:['https://soft.jiunai.tech/download/zhijinhua-ai-workbench-2415']};
  const payload=Buffer.from(JSON.stringify(data)),envelope={payload:payload.toString('base64'),signature:crypto.sign(null,payload,keys.privateKey).toString('base64')};
  updater.fetch=async url=>url===SERVER_FEED?Response.json(envelope):new Response(bytes);
  updater.testRelaunchArgs=['--self-test','--update-e2e-check','--hidden-test'];
  assert.equal((await updater.check()).phase,'available');await updater.download();
  const plan=await updater.launchInstaller();
  fs.writeFileSync(path.join(root,'e2e-plan.json'),JSON.stringify(plan));
  console.log('PASS real update downloaded; entering production shutdown handshake');
};
