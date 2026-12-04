'use strict';
// Runs only on an ephemeral Windows test runner; all profiles/keys are synthetic.
const fs = require('node:fs'), os = require('node:os'), path = require('node:path'), crypto = require('node:crypto');
const {spawnSync} = require('node:child_process');
const {windowsPortableDir, windowsExe} = require('../src/branding.cjs');
const {buildManifest, manifestPath} = require('../src/package-manifest.cjs');
const rcedit = require('rcedit');
const sleep = ms => new Promise(r => setTimeout(r,ms));
exports.run = async (portable, archive) => {
  if(process.platform!=='win32')throw new Error('Native Windows is required');
  const fixture = fs.mkdtempSync(path.join(os.tmpdir(),'coze-win-e2e-'));
  const target = path.join(fixture,windowsPortableDir), root=path.join(fixture,'synthetic-data');
  fs.cpSync(portable,target,{recursive:true});fs.mkdirSync(root);
  const source=path.join(target,'resources/app');
  const pkg=JSON.parse(fs.readFileSync(path.join(source,'package.json')));pkg.version='2.4.14';fs.writeFileSync(path.join(source,'package.json'),JSON.stringify(pkg));
  const identity=JSON.parse(fs.readFileSync(path.join(source,'app-identity.json')));identity.version='2.4.14';fs.writeFileSync(path.join(source,'app-identity.json'),JSON.stringify(identity));
  const keys=crypto.generateKeyPairSync('ed25519');
  const testKeys={publicKey:keys.publicKey.export({type:'spki',format:'pem'}),privateKey:keys.privateKey.export({type:'pkcs8',format:'pem'})};
  fs.writeFileSync(path.join(source,'src/update-public-key.pem'),testKeys.publicKey);
  await rcedit(path.join(target,windowsExe),{'file-version':'2.4.14','product-version':'2.4.14','version-string':{FileVersion:'2.4.14',ProductVersion:'2.4.14'}});
  fs.writeFileSync(manifestPath(target),JSON.stringify(buildManifest(target,rel=>!rel.endsWith('package-content-manifest.json'))));
  fs.writeFileSync(path.join(root,'e2e-config.json'),JSON.stringify({archive,testKeys}));
  const env={...process.env,LOCALAPPDATA:path.join(fixture,'local-app-data')};delete env.ELECTRON_RUN_AS_NODE;
  const old=spawnSync(path.join(target,windowsExe),['--self-test','--hidden-test','--data-root',root,'--update-e2e-install'],{env,encoding:'utf8',timeout:180000});
  fs.writeFileSync(path.join(fixture,'old.stdout.log'),old.stdout||'');fs.writeFileSync(path.join(fixture,'old.stderr.log'),old.stderr||'');
  if(old.status!==0)throw new Error('Windows E2E parent failed; evidence '+fixture+'\n'+old.stderr+'\n'+old.stdout);
  const end=Date.now()+180000,done=path.join(root,'e2e-next.json'),result=path.join(root,'Updates/last-update-result.json');
  while(Date.now()<end){
    if(fs.existsSync(done)){
      const value=JSON.parse(fs.readFileSync(done));
      if(!value.pass||value.version!=='2.4.15'||value.accounts<5)throw new Error('Invalid restart receipt '+fixture);
      const installed=JSON.parse(fs.readFileSync(result));
      if(installed.phase!=='installed')throw new Error('Update did not install '+fixture);
      const plan=JSON.parse(fs.readFileSync(path.join(root,'e2e-plan.json')));
      const installerLog=path.join(path.dirname(plan.shutdown),'installer.log');
      return {pass:true,fixture,from:'2.4.14',to:'2.4.15',accounts:value.accounts,installerLog,
        shutdownConfirmed:fs.readFileSync(plan.shutdown,'utf8')===plan.nonce,
        bootstrapOutsideTarget:!path.dirname(plan.shutdown).startsWith(target+path.sep),
        result:installed,archiveSha256:crypto.createHash('sha256').update(fs.readFileSync(archive)).digest('hex')};
    }
    if(fs.existsSync(result)&&JSON.parse(fs.readFileSync(result)).phase==='failed')throw new Error('Update helper failed; evidence '+fixture+' '+fs.readFileSync(result));
    await sleep(250);
  }
  throw new Error('Windows E2E timed out; evidence retained '+fixture);
};
