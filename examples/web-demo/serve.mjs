// A static server for the Plant Diary demo app: serves app/ (and nothing else
// in this directory) on 127.0.0.1.
//
//   node examples/web-demo/serve.mjs [port]     default 8765; 0 picks a free one
//
// The first line it prints is the app's URL. It stops with the process that
// started it, so a shell that is killed does not leave it behind.

import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.join(path.dirname(fileURLToPath(import.meta.url)), 'app');
const TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
};

const arg = process.argv[2];
const PORT = arg === undefined ? 8765 : Number(arg);
if (!Number.isInteger(PORT) || PORT < 0 || PORT > 65535) {
  process.stderr.write('usage: node examples/web-demo/serve.mjs [port]\n');
  process.exit(2);
}

const server = http.createServer((req, res) => {
  let rel;
  try {
    rel = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  } catch {
    res.writeHead(400).end();
    return;
  }
  if (rel.includes('\0')) {
    res.writeHead(400).end();
    return;
  }
  if (rel.endsWith('/')) rel += 'index.html';
  const file = path.join(ROOT, path.normalize(rel));
  if (!file.startsWith(ROOT + path.sep)) {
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

server.on('error', (e) => {
  if (e.code === 'EADDRINUSE') {
    process.stderr.write(
      `port ${PORT} is in use — run \`node examples/web-demo/serve.mjs <other>\` and set APP_URL=http://127.0.0.1:<other>/ for run.sh\n`,
    );
  } else {
    process.stderr.write(`${e.message}\n`);
  }
  process.exit(1);
});

server.listen(PORT, '127.0.0.1', () => {
  process.stdout.write(`http://127.0.0.1:${server.address().port}/\n`);
  // Stops when whoever started it is gone; only ESRCH means gone (EPERM does not).
  const parent = process.ppid;
  setInterval(() => {
    try {
      process.kill(parent, 0);
    } catch (e) {
      if (e && e.code === 'ESRCH') process.exit(0);
    }
  }, 1000).unref();
});
