'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const { portableRootFromModuleDir } = require('../src/launcher-resolve.cjs');

test('portable root resolves from resources/app/bin depth', () => {
  const bin = path.join(__dirname, '..', 'bin');
  const src = path.join(__dirname, '..', 'src');
  const fromBin = portableRootFromModuleDir(bin);
  const fromSrc = portableRootFromModuleDir(src);
  assert.equal(fromBin, path.resolve(__dirname, '..'));
  assert.equal(fromSrc, path.resolve(__dirname, '..'));
});

test('PowerShell 5 launcher declares UTF-8 BOM so Chinese strings parse correctly',()=>{
 const bytes=fs.readFileSync(path.join(__dirname,'../bin/coze-browser.ps1'));
 assert.deepEqual([...bytes.subarray(0,3)],[0xef,0xbb,0xbf]);
});
