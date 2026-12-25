import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { extname, resolve, sep } from 'node:path';

const root = fileURLToPath(new URL('.', import.meta.url));
const assets = resolve(root, 'web');
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.json': 'application/json' };
const port = Number(process.env.PORT || 4173);

const server = createServer(async (req, res) => {
  try {
    const url = new URL(req.url, 'http://localhost');
    const pathname = decodeURIComponent(url.pathname);
    const path =
      pathname === '/' || pathname === '/index.html'
        ? resolve(root, 'index.html')
        : resolve(root, '.' + pathname);
    if (path !== resolve(root, 'index.html') && !path.startsWith(assets + sep)) {
      res.writeHead(404).end();
      return;
    }
    if (!['GET', 'HEAD'].includes(req.method)) {
      res.writeHead(405, { Allow: 'GET, HEAD' }).end();
      return;
    }
    const data = await readFile(path);
    res.writeHead(200, {
      'Content-Type': (types[extname(path)] || 'application/octet-stream') + '; charset=utf-8',
      'Cache-Control': 'no-cache',
      'X-Content-Type-Options': 'nosniff',
    });
    res.end(req.method === 'HEAD' ? undefined : data);
  } catch {
    res.writeHead(404).end();
  }
});
server.on('error', (error) => {
  console.error('Dayfold를 열 수 없습니다.', error.message);
  process.exitCode = 1;
});
server.listen(port, '127.0.0.1', () => console.log('Dayfold  http://localhost:' + port));
