import { test } from 'node:test';
import assert from 'node:assert/strict';
import { buildRunMatrix, validateRunRecord, ACCOUNT_COUNTS, REPEATS } from '../lib/schema.mjs';
import { assertOwnedRoot, createOwnedRoot, assertSafeCleanTarget } from '../lib/ownership.mjs';
import { buildBenchHtml } from '../lib/bench-page.mjs';
import { createHash } from 'node:crypto';
import { mkdtempSync, rmSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';

const benchDir = dirname(fileURLToPath(import.meta.url));

test('matrix covers account counts and paired order', () => {
  const m = buildRunMatrix();
  for (const c of ACCOUNT_COUNTS) {
    assert.ok(m.some((r) => r.count === c));
  }
  const rep1 = m.filter((r) => r.repeat === 1 && r.profile === 'cold');
  assert.equal(rep1[0].stack, 'native');
  assert.equal(rep1[1].stack, 'electron');
});

test('owned root guard', () => {
  const parent = mkdtempSync(join(tmpdir(), 'coze-bench-test-own-'));
  const owned = createOwnedRoot(parent, 't1');
  assert.doesNotThrow(() => assertOwnedRoot(owned));
  assert.throws(() => assertOwnedRoot(join(benchDir, '../results/no-marker-here')));
  rmSync(parent, { recursive: true, force: true });
});

test('fixture html stable sha', () => {
  const a = createHash('sha256').update(buildBenchHtml()).digest('hex');
  const b = createHash('sha256').update(buildBenchHtml()).digest('hex');
  assert.equal(a, b);
});

test('validateRunRecord rejects fake ok', () => {
  assert.equal(validateRunRecord({ runId: 'x', stack: 'native', status: 'ok', samples: [] }), false);
});

test('safe clean refuses embedded path', () => {
  const repoRoot = join(benchDir, '../..');
  assert.throws(() => assertSafeCleanTarget(join(repoRoot, 'embedded'), repoRoot));
});

test('bench driver contract rejects non-loopback url', async () => {
  const { parseBenchUrl, assertBenchAccountCount } = await import('../lib/bench-driver-contract.mjs');
  assert.throws(() => parseBenchUrl('https://example.com/'));
  assert.throws(() => assertBenchAccountCount(3));
});

test('bench home path uses /bench/home', async () => {
  const { benchHomeUrl } = await import('../lib/bench-driver-contract.mjs');
  assert.equal(
    benchHomeUrl('http://127.0.0.1:4321/', 'abc'),
    'http://127.0.0.1:4321/bench/home?account=abc',
  );
});