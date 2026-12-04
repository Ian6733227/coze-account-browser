import { SAMPLE_INTERVAL_SEC } from './schema.mjs';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** 1 Hz external process observations aligned to probe sampling window. */
export async function collectExternalSeries(pid, seconds, sampler) {
  const observations = [];
  for (let sec = 1; sec <= seconds; sec++) {
    await sleep(SAMPLE_INTERVAL_SEC * 1000);
    try {
      const snap = sampler(pid);
      observations.push({ second: sec, ...snap });
    } catch (err) {
      observations.push({ second: sec, error: String(err) });
    }
  }
  return observations;
}