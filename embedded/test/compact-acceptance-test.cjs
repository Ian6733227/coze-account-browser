'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {execFileSync}=require('node:child_process');
const toolbar=require('./toolbar-driver.cjs');
exports.run=async({win,browser,store,root})=>{
  const shell=code=>win.webContents.executeJavaScript(code);
  const until=async fn=>{for(let n=0;n<300;n++){if(await fn())return;await new Promise(r=>setTimeout(r,25));}throw new Error('Compact UI timeout');};
  const accounts=fs.readFileSync(store.file);
  const metrics=[];
  for(const height of [840,650])for(const compact of [false,true]){
    win.setBounds({width:960,height});browser.setSidebarCollapsed(compact);
    browser.startupWarning='账号信息暂未确认，当前头像与昵称可能是缓存；请登录后重新同步。'.repeat(10);browser.onUpdate(true);
    await until(()=>shell(`document.body.classList.contains('sidebar-collapsed')===${compact} && !document.querySelector('#more-notice').hidden`));
    const m=await shell(`(()=>{const f=document.querySelector('.sidebar-footer'),n=document.querySelector('#accounts');return {height:f.getBoundingClientRect().height,navHeight:n.getBoundingClientRect().height,buttons:[...f.querySelectorAll('button')].map(x=>({id:x.id,text:x.innerText,width:x.getBoundingClientRect().width,height:x.getBoundingClientRect().height})),inlineMessage:f.contains(document.querySelector('#message'))};})()`);
    assert.ok(m.height<=(compact?88:60),JSON.stringify(m));assert.equal(m.buttons.length,2);assert.equal(m.inlineMessage,false);assert.ok(m.navHeight>=400,JSON.stringify(m));for(const b of m.buttons)assert.ok(b.width>=28&&b.height>=28,JSON.stringify({compact,...m}));
    metrics.push({windowHeight:height,compact,...m});
    await toolbar.open(win,'查看提示…');await until(()=>shell('document.querySelector("#notice-dialog").open'));
    assert.equal(browser.overlay,true);assert.match(await shell('document.querySelector("#message").textContent'),/当前头像/);
    await shell('document.querySelector("#notice-close").click();null');await until(()=>!browser.overlay);
    if(process.env.COZE_COMPACT_PREVIEW){await shell('new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))');const image=await win.webContents.capturePage({x:0,y:0,width:compact?76:232,height:await shell('innerHeight')});fs.writeFileSync(process.env.COZE_COMPACT_PREVIEW+'-'+height+'-'+compact+'.png',image.toPNG());}
  }
  const plist=path.resolve(path.dirname(process.execPath),'../Info.plist');
  assert.equal(execFileSync('/usr/libexec/PlistBuddy',['-c','Print :CFBundleDisplayName',plist],{encoding:'utf8'}).trim(),'智进化 AI 聚合工作台');
  assert.equal(await shell('document.title'),'智进化 AI 聚合工作台');
  assert.deepEqual(fs.readFileSync(store.file),accounts);
  browser.startupWarning='';browser.onUpdate(true);
  fs.writeFileSync(path.join(root,'compact-metrics.json'),JSON.stringify(metrics,null,2));
  console.log('PASS compact footer <=88px, expanded <=60px at 650/840px, 2 accessible controls, long notice in dialog, new display name and unchanged accounts');
};
