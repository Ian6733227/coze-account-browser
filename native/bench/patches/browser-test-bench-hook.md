# Isolated-copy hook (applied by `lib/electron-runner.mjs`)

Inserts before `--memory-check` dispatch in `test/browser-test.cjs`:

```javascript
if (process.argv.includes('--bench-compare')) {
  const entry = process.env.BENCH_PROTOCOL_ENTRY;
  if (!entry) throw new Error('BENCH_PROTOCOL_ENTRY required');
  return require(entry).run(ctx);
}
```

Never edit workspace `embedded/**` directly.