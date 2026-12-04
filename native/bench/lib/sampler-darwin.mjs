import { spawnSync } from 'node:child_process';

export function sampleProcessTree(rootPid) {
  const ps = spawnSync('ps', ['-axo', 'pid=,ppid=,rss=,time=,comm='], { encoding: 'utf8' });
  if (ps.status !== 0) throw new Error(ps.stderr || 'ps failed');
  const rows = parsePs(ps.stdout);
  const closure = collectDescendants(rootPid, rows);
  const observed = rows.filter((r) => closure.has(r.pid));
  const rssKb = observed.reduce((s, r) => s + r.rss, 0);
  return {
    observed,
    summedRssKb: rssKb,
    note: 'RSS may double-count shared pages; privateBytes not available from ps',
    privateBytesAvailable: false,
    closurePids: [...closure],
  };
}

function parsePs(stdout) {
  return stdout
    .split('\n')
    .map((l) => l.trim())
    .filter(Boolean)
    .map((line) => {
      const m = line.match(/^(\d+)\s+(\d+)\s+(\d+)\s+([\d:.]+)\s+(.+)$/);
      if (!m) return null;
      return { pid: +m[1], ppid: +m[2], rss: +m[3], time: m[4], executable: m[5] };
    })
    .filter(Boolean);
}

function collectDescendants(root, rows) {
  const byParent = new Map();
  for (const r of rows) {
    if (!byParent.has(r.ppid)) byParent.set(r.ppid, []);
    byParent.get(r.ppid).push(r.pid);
  }
  const out = new Set([root]);
  const q = [root];
  while (q.length) {
    const p = q.pop();
    for (const c of byParent.get(p) || []) {
      if (!out.has(c)) {
        out.add(c);
        q.push(c);
      }
    }
  }
  return out;
}