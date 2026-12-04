import { existsSync, readFileSync, mkdirSync, writeFileSync, lstatSync, realpathSync, mkdtempSync } from 'node:fs';
import { join, resolve, dirname, sep } from 'node:path';
const created = new Set();
function canonical(path) { return realpathSync(path); }
function marker(path, body) {
  writeFileSync(join(path, 'OWNED.marker'), 'native-comparison-owned\n', { flag: 'wx', mode: 0o600 });
  writeFileSync(join(path, 'ownership-manifest.json'), JSON.stringify({ ...body, root: canonical(path), createdAt: new Date().toISOString() }) + '\n', { flag: 'wx', mode: 0o600 });
}
export function createOwnedRoot(parent, runId) {
  mkdirSync(parent, { recursive: true });
  const root = canonical(mkdtempSync(join(parent, `bench-owned-${runId}-`)));
  marker(root, { kind: 'bench-run', runId, synthetic: true }); created.add(root); return root;
}
export function ensureOwnedDataDir(dir, tag) {
  const full = resolve(dir);
  const owner = [...created].find(root => full.startsWith(root + sep));
  if (!owner) throw new Error('Data root must be inside this run newly created root');
  if (existsSync(full)) {
    assertOwnedRoot(full);
    const info = JSON.parse(readFileSync(join(full, 'ownership-manifest.json'), 'utf8'));
    if (info.tag !== tag || info.runRoot !== owner) throw new Error('Warm profile belongs to another stack/run');
  } else {
    if (canonical(dirname(full)) !== owner) throw new Error('Unexpected profile parent');
    mkdirSync(full, { mode: 0o700 });
    marker(full, { kind: 'bench-data', tag, runRoot: owner, dataRoot: full, synthetic: true, bundleId: 'cn.zhijinhua.workbench.nativecompare.qa.bench' });
  }
  return canonical(full);
}
export function assertOwnedRoot(root) {
  const full = resolve(root);
  if (lstatSync(full).isSymbolicLink()) throw new Error('Owned root cannot be a symlink');
  const real = canonical(full);
  for (const name of ['OWNED.marker', 'ownership-manifest.json']) {
    const path = join(real, name);
    if (!existsSync(path) || !lstatSync(path).isFile() || lstatSync(path).isSymbolicLink()) throw new Error('Missing regular ownership marker');
  }
  const info = JSON.parse(readFileSync(join(real, 'ownership-manifest.json'), 'utf8'));
  if (info.root !== real || !['bench-run', 'bench-data'].includes(info.kind)) throw new Error('Ownership path/schema mismatch');
  return real;
}
export function assertSafeCleanTarget(root, canonicalRepoRoot) {
  const full = assertOwnedRoot(root), canonicalRepo = canonical(canonicalRepoRoot);
  if (!created.has(full)) throw new Error('Only a fresh root created by this process may be cleaned');
  if (full === canonicalRepo || full === join(canonicalRepo, 'embedded') || full.startsWith(join(canonicalRepo, 'embedded') + sep)) throw new Error('Refusing canonical source cleanup');
  return full;
}
