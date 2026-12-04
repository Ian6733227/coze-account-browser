#!/usr/bin/env node
import { generateKeyPairSync, sign } from 'node:crypto';
import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const dir = dirname(fileURLToPath(import.meta.url));
const { publicKey, privateKey } = generateKeyPairSync('ed25519');
const payload = Buffer.from(JSON.stringify({
  schema: 1,
  appId: 'cn.zhijinhua.workbench.nativecompare',
  platform: 'darwin',
  arch: 'arm64',
  version: '0.1.1-nativecompare',
  size: 1024,
  sha256: 'a'.repeat(64),
  urls: ['https://soft.jiunai.tech/download/zhijinhua-native-compare-1/pkg.zip'],
}));
const signature = sign(null, payload, privateKey);
const envelope = { payload: payload.toString('base64'), signature: signature.toString('base64') };
mkdirSync(join(dir, 'out'), { recursive: true });
writeFileSync(join(dir, 'out', 'envelope.json'), JSON.stringify(envelope, null, 2));
writeFileSync(join(dir, 'out', 'private.pem'), privateKey.export({ type: 'pkcs8', format: 'pem' }));
writeFileSync(join(dir, 'out', 'public.pem'), publicKey.export({ type: 'spki', format: 'pem' }));
console.log('Synthetic update fixtures in bench/fixtures/out/ (never commit private.pem)');