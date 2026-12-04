'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const {spawnSync} = require('node:child_process');

const helper = path.join(__dirname, '../src/update-helper.cjs');
const env = { ...process.env, ELECTRON_RUN_AS_NODE: '1' };

test('update-helper CLI entry rejects a nonexistent bundle with nonzero exit', () => {
  const result = spawnSync(process.execPath, [helper, '--verify-bundle',
    path.join(__dirname, 'fixtures', 'coze-intentionally-nonexistent-verify-path'), '2.4.15'], { env });
  assert.notEqual(result.status, 0, 'verify-bundle must fail for missing paths');
});

test('update-helper wrapper runCli fails closed for missing bundle', async () => {
  const previous = process.exitCode;
  const { runCli } = require('../src/update-helper.cjs');
  await runCli(['node', 'update-helper.cjs', '--verify-bundle',
    path.join(__dirname, 'fixtures', 'coze-intentionally-nonexistent-verify-path'), '2.4.15']);
  assert.equal(process.exitCode, 1);
  process.exitCode = previous;
});