'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict'),crypto=require('node:crypto');
const {createManifest}=require('../scripts/create-update-manifest.cjs');
const {verifyManifest,DARWIN_ARM64,WIN_X64}=require('../src/update-protocol.cjs');
test('publisher preserves the existing Mac routes and separates Windows feed identity and ZIP',()=>{
 const keys=crypto.generateKeyPairSync('ed25519'),bytes=Buffer.from('synthetic archive');
 const mac=createManifest(bytes,'2.4.15',keys.privateKey,keys.publicKey);
 const win=createManifest(bytes,'2.4.15',keys.privateKey,keys.publicKey,'windows-x64');
 assert.deepEqual(verifyManifest(mac,keys.publicKey,DARWIN_ARM64).urls,[
 'https://soft.jiunai.tech/download/zhijinhua-ai-workbench-241500',
 'https://github.com/Ian6733227/coze-account-browser/releases/download/v2.4.15/ZhijinhuaAIWorkbench-2.4.15-update-macos-arm64.zip']);
 assert.match(verifyManifest(win,keys.publicKey,WIN_X64).urls[0],/update-windows-x64\.zip$/);
 assert.throws(()=>verifyManifest(win,keys.publicKey,DARWIN_ARM64));
 assert.throws(()=>createManifest(bytes,'2.4.15',keys.privateKey,crypto.generateKeyPairSync('ed25519').publicKey,'windows-x64'));
});
