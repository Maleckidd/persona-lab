// A static file server for the web driver's tests: serves test/fixtures (or
// the directory given) on 127.0.0.1 at a free port.
//
//   node test/serve.mjs [dir]    prints the port, then serves until killed
//
// or, from a test: const { port, close } = await serve(dir).

import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript',
  '.css': 'text/css',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.txt': 'text/plain; charset=utf-8',
  '.pdf': 'application/pdf',
};

export function serve(dir = path.join(path.dirname(fileURLToPath(import.meta.url)), 'fixtures')) {
  const root = path.resolve(dir);
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    // /redirect?to=<url> answers 302 to it: a server-side redirect, the way
    // a sign-in route hands over to another site.
    if (url.pathname === '/redirect' && url.searchParams.get('to')) {
      res.writeHead(302, { Location: url.searchParams.get('to') }).end();
      return;
    }
    let rel = decodeURIComponent(url.pathname);
    if (rel.endsWith('/')) rel += 'index.html';
    const file = path.join(root, path.normalize(rel));
    if (!file.startsWith(root + path.sep)) {
      res.writeHead(403).end();
      return;
    }
    fs.readFile(file, (err, data) => {
      if (err) {
        res.writeHead(404, { 'Content-Type': 'text/plain' }).end('not found');
        return;
      }
      res.writeHead(200, { 'Content-Type': TYPES[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
      res.end(data);
    });
  });
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => resolve({ port: server.address().port, close: () => new Promise((r) => server.close(r)) }));
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  const { port } = await serve(process.argv[2]);
  process.stdout.write(`${port}\n`);
  // A test killed with -9 cannot stop its server: it stops with its parent.
  const parent = process.ppid;
  setInterval(() => {
    try {
      process.kill(parent, 0);
    } catch {
      process.exit(0);
    }
  }, 1000).unref();
}
