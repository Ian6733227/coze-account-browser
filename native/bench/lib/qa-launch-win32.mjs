import { existsSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { assertOwnedRoot } from './ownership.mjs';
import { OWNED_MARKER_BODY } from './bench-driver-contract.mjs';

const BUILD_SCOPE = 'native-comparison-build';

/**
 * Validate Windows bench executable + owned data contract before spawn.
 */
export function resolveWin32QaBenchExecutable(exePath) {
  const exe = resolve(exePath);
  if (!existsSync(exe)) throw new Error(`Native bench executable not found: ${exe}`);
  const baseName = exe.split(/[\\/]/).pop();
  if (baseName !== '智进化AI聚合工作台-原生对照版.exe')
    throw new Error('Windows benchmark requires the separately published native comparison build');
  const appDir = dirname(exe);
  const distRoot = dirname(appDir);
  const distManifest = join(distRoot, 'ownership-manifest.json');
  const info = JSON.parse(readFileSync(distManifest, 'utf8'));
  if (info.scope !== BUILD_SCOPE || resolve(info.root) !== distRoot)
    throw new Error('Windows benchmark build directory ownership does not match');
  return { exePath: exe, appDir, distRoot };
}

export function assertWin32QaBeforeDataTouch({ exePath, dataRoot }) {
  resolveWin32QaBenchExecutable(exePath);
  const owned = assertOwnedRoot(dataRoot);
  const marker = join(owned, 'OWNED.marker');
  const body = readFileSync(marker, 'utf8');
  if (body !== OWNED_MARKER_BODY) {
    throw new Error('OWNED.marker body mismatch — not a bench harness root');
  }
  return owned;
}