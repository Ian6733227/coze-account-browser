'use strict';
const fs = require('node:fs'), path = require('node:path'), crypto = require('node:crypto');
const {APP_ID, verifyManifest, DARWIN_ARM64, WIN_X64} = require('../src/update-protocol.cjs');
function createManifest(bytes, version, privateKey, publicKey, target = 'macos-arm64') {
  if (!['macos-arm64','windows-x64'].includes(target)) throw new Error('Unsupported update target.');
  const expect = target === 'windows-x64' ? WIN_X64 : DARWIN_ARM64;
  const name = 'ZhijinhuaAIWorkbench-' + version + '-update-' + target + '.zip';
  const github = 'https://github.com/Ian6733227/coze-account-browser/releases/download/v' + version + '/' + name;
  // The existing macOS server route is stable. Windows publication starts with
  // its own GitHub asset; no unprovisioned server download route is advertised.
  const urls = target === 'windows-x64' ? [github] : [
    'https://soft.jiunai.tech/download/zhijinhua-ai-workbench-' + version.replaceAll('.','') + '00', github];
  const data = {schema:1, appId:APP_ID, ...expect, version, size:bytes.length,
    sha256:crypto.createHash('sha256').update(bytes).digest('hex'), urls};
  const payload = Buffer.from(JSON.stringify(data));
  const envelope = {payload:payload.toString('base64'),signature:crypto.sign(null,payload,privateKey).toString('base64')};
  verifyManifest(envelope,publicKey,expect);
  return envelope;
}
if (require.main === module) {
  const [archive, version, privateKeyFile, output, target = 'macos-arm64'] = process.argv.slice(2);
  if (!archive || !version || !privateKeyFile || !output) throw new Error('Usage: create-update-manifest archive version private-key-file output [macos-arm64|windows-x64]');
  const envelope = createManifest(fs.readFileSync(archive),version,fs.readFileSync(privateKeyFile),
    fs.readFileSync(path.join(__dirname,'../src/update-public-key.pem')),target);
  fs.writeFileSync(output,JSON.stringify(envelope,null,2)+'\n',{flag:'wx'});
  console.log('Signed update manifest written.');
}
module.exports={createManifest};
