import http from 'node:http';
import { createHash } from 'node:crypto';
import { buildBenchHtml } from './bench-page.mjs';

export async function startBenchFixtureServer() {
  const template = buildBenchHtml();
  const htmlSha256 = createHash('sha256').update(template, 'utf8').digest('hex');
  const navigations = new Map();
  const server = http.createServer((req, res) => {
    const url = new URL(req.url || '/', 'http://127.0.0.1');
    if (url.pathname === '/bench/stream') {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream',
        'Cache-Control': 'no-store',
        Connection: 'keep-alive',
      });
      res.write(': bench stream\n\n');
      const heartbeat = setInterval(() => {
        try {
          res.write(`data: tick ${Date.now()}\n\n`);
        } catch {
          clearInterval(heartbeat);
        }
      }, 1000);
      req.on('close', () => clearInterval(heartbeat));
      return;
    }
    const account = url.searchParams.get('account');
    if (account && (url.pathname === '/' || url.pathname === '/bench/home')) {
      navigations.set(account, (navigations.get(account) || 0) + 1);
    }
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(template);
  });
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', resolve);
  });
  const port = server.address().port;
  const baseUrl = `http://127.0.0.1:${port}/`;
  return {
    baseUrl,
    htmlSha256,
    nodes: 400 * 5,
    resetNavigationCounts: () => navigations.clear(),
    navigationCounts: () => Object.fromEntries(navigations),
    close() {
      server.closeAllConnections?.();
      return new Promise((r) => server.close(r));
    },
    urlForAccount(accountId) {
      return `${baseUrl}?account=${encodeURIComponent(accountId)}`;
    },
  };
}