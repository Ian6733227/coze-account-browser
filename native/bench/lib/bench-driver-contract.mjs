/** Shared R9 driver contract — must match native/docs/BENCH-DRIVER-R9.md and BENCH-R7.md */
export const NATIVE_BENCH_TOKEN = 'native-compare-bench-v1';
export const QA_BUNDLE_ID_PREFIX = 'cn.zhijinhua.workbench.nativecompare.qa.';
export const BENCH_ACCOUNT_COUNTS = new Set([0, 1, 5, 10]);
export const OWNED_MARKER_BODY = 'native-comparison-owned\n';

export function parseBenchUrl(benchUrl) {
  const url = new URL(benchUrl);
  if (url.protocol !== 'http:' || url.hostname !== '127.0.0.1') {
    throw new Error('bench-url must be loopback http://127.0.0.1');
  }
  if (Number(url.port) < 1024 || url.username || url.password || url.pathname !== '/' || url.search || url.hash) {
    throw new Error('bench-url must include ephemeral port and no credentials');
  }
  return url;
}

export function benchHomeUrl(benchUrl, accountId) {
  const base = parseBenchUrl(benchUrl);
  const path = base.pathname.endsWith('/') ? `${base.pathname}bench/home` : `${base.pathname}/bench/home`;
  const u = new URL(path, base);
  u.searchParams.set('account', String(accountId));
  return u.href;
}

export function assertBenchToken(env = process.env) {
  if (env.NATIVE_BENCH_TOKEN !== NATIVE_BENCH_TOKEN) {
    throw new Error('NATIVE_BENCH_TOKEN missing or invalid');
  }
}

export function assertBenchAccountCount(n) {
  if (!BENCH_ACCOUNT_COUNTS.has(n)) {
    throw new Error(`bench-accounts must be one of ${[...BENCH_ACCOUNT_COUNTS].join(', ')}`);
  }
}