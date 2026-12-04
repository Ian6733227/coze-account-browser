import { existsSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { spawnSync } from 'node:child_process';
import { QA_BUNDLE_ID_PREFIX } from './bench-driver-contract.mjs';

/**
 * Resolve the GUI executable for a QA .app bundle and validate bundle identity.
 * Does not mutate data roots — caller must assertOwnedRoot first.
 */
export function resolveMacQaBenchExecutable(appOrExePath) {
  const resolved = resolve(appOrExePath);
  let appBundle = resolved;
  let exePath = resolved;
  if (resolved.endsWith('.app')) {
    exePath = join(resolved, 'Contents/MacOS/ZhijinhuaNativeCompare');
    if (!existsSync(exePath)) {
      throw new Error(`Mac QA bundle missing executable: ${exePath}`);
    }
  } else if (resolved.includes('.app/Contents/MacOS/')) {
    const idx = resolved.indexOf('.app/');
    appBundle = resolved.slice(0, idx + 4);
  } else {
    throw new Error('Mac bench requires a QA .app bundle path or its MacOS executable');
  }
  if (!existsSync(exePath)) throw new Error(`Native bench executable not found: ${exePath}`);
  const plist = join(appBundle, 'Contents/Info.plist');
  if (!existsSync(plist)) throw new Error(`Missing Info.plist in ${appBundle}`);
  const id = readBundleId(plist);
  if (!id.startsWith(QA_BUNDLE_ID_PREFIX)) {
    throw new Error(`Refusing non-QA bundle id ${id}; expected prefix ${QA_BUNDLE_ID_PREFIX}`);
  }
  return { exePath, appBundle, bundleId: id };
}

function readBundleId(plistPath) {
  const plutil = spawnSync('/usr/bin/plutil', ['-extract', 'CFBundleIdentifier', 'raw', '-o', '-', plistPath], { encoding: 'utf8' });
  if (plutil.status === 0 && plutil.stdout.trim()) return plutil.stdout.trim();
  const raw = readFileSync(plistPath, 'utf8');
  const m = raw.match(/<key>CFBundleIdentifier<\/key>\s*<string>([^<]+)<\/string>/);
  if (!m) throw new Error('Could not read CFBundleIdentifier from plist');
  return m[1];
}

export function assertMacQaBeforeDataTouch({ exePath, dataRoot }) {
  resolveMacQaBenchExecutable(exePath);
  if (!dataRoot) throw new Error('data-root required before bench spawn');
  return true;
}