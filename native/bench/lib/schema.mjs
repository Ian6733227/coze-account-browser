export const ACCOUNT_COUNTS = [0, 1, 5, 10];
export const REPEATS = 3;
export const SAMPLE_SECONDS = 30;
export const SAMPLE_INTERVAL_SEC = 1;

export function buildRunMatrix() {
  const runs = [];
  for (const count of ACCOUNT_COUNTS) {
    for (let repeat = 1; repeat <= REPEATS; repeat++) {
      for (const profile of ['cold', 'warm']) {
        const order = repeat % 2 === 1 ? ['native', 'electron'] : ['electron', 'native'];
        for (const stack of order) {
          runs.push({ count, repeat, profile, stack, orderLabel: order.join('>') });
        }
      }
    }
  }
  return runs;
}

export function validateRunRecord(rec) {
  if (!rec.runId || !rec.stack) return false;
  if (rec.error == null && rec.status !== 'ok') return false;
  if (rec.status === 'ok' && (!rec.samples || rec.samples.length !== SAMPLE_SECONDS)) return false;
  return true;
}