import { createReadStream } from 'node:fs';
import { createInterface } from 'node:readline';

import { appendFileSync } from 'node:fs';

export function appendJsonl(path, obj) {
  appendFileSync(path, JSON.stringify(obj) + '\n', 'utf8');
}

export async function waitForJsonlType(path, type, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const lines = await readJsonl(path);
    const hit = lines.find((l) => l.type === type);
    if (hit) return hit;
    await new Promise((r) => setTimeout(r, 200));
  }
  throw new Error(`JSONL timeout waiting for ${type} in ${path}`);
}

export async function readJsonl(path) {
  const { existsSync } = await import('node:fs');
  if (!existsSync(path)) return [];
  const lines = [];
  const rl = createInterface({ input: createReadStream(path, 'utf8'), crlfDelay: Infinity });
  for await (const line of rl) {
    if (!line.trim()) continue;
    try {
      lines.push(JSON.parse(line));
    } catch {
      lines.push({ type: 'parse_error', raw: line });
    }
  }
  return lines;
}