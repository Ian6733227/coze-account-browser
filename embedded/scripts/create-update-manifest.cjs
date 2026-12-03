'use strict';
const fs = require('node:fs'), path = require('node:path'), crypto = require('node:crypto');
const {APP_ID, verifyManifest} = require('../src/update-protocol.cjs');
const [archive, version, privateKeyFile, output] = process.argv.slice(2);
if (!archive || !version || !privateKeyFile || !output) throw new Error('Usage: create-update-manifest archive version private-key-file output');
const bytes = fs.readFileSync(archive);
const name = 'ZhijinhuaAIWorkbench-' + version + '-update-macos-arm64.zip';
const data = {schema:1, appId:APP_ID, platform:'darwin', arch:'arm64', version, size:bytes.length,
  sha256:crypto.createHash('sha256').update(bytes).digest('hex'),
  urls:['https://soft.jiunai.tech/download/zhijinhua-ai-workbench-' + version.replaceAll('.','') + '00',
    'https://github.com/Ian6733227/coze-account-browser/releases/download/v' + version + '/' + name]};
const payload = Buffer.from(JSON.stringify(data));
const signature = crypto.sign(null,payload,fs.readFileSync(privateKeyFile));
const envelope = {payload:payload.toString('base64'),signature:signature.toString('base64')};
verifyManifest(envelope,fs.readFileSync(path.join(__dirname,'../src/update-public-key.pem')));
fs.writeFileSync(output,JSON.stringify(envelope,null,2)+'\n',{flag:'wx'});
console.log('Signed update manifest written.');
