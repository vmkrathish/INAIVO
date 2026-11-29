// Serves the release Flutter web build and proxies /api/* to the backend (same-origin, like the React Vite proxy).
// usage: BACKEND=http://localhost:8000 PORT=5174 node tool/serve_web.mjs
import http from 'node:http';
import https from 'node:https';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../build/web');
const backend = new URL(process.env.BACKEND ?? 'http://localhost:8000');
const port = Number(process.env.PORT ?? 5174);
const types = { '.html': 'text/html', '.js': 'text/javascript', '.json': 'application/json', '.png': 'image/png', '.otf': 'font/otf', '.ttf': 'font/ttf', '.wasm': 'application/wasm', '.css': 'text/css', '.ico': 'image/x-icon', '.svg': 'image/svg+xml' };

http.createServer((req, res) => {
  if (req.url.startsWith('/api/')) {
    // An https backend (the hosted API) needs the https client on 443; the plain http client only gets a 301/307 redirect to the https URL,
    // which a browser cannot follow for a preflighted request, so every API call (sign-in included) would fail or loop.
    const tls = backend.protocol === 'https:';
    const up = (tls ? https : http).request({ hostname: backend.hostname, port: backend.port || (tls ? 443 : 80), path: req.url, method: req.method, headers: { ...req.headers, host: backend.host } }, (r) => {
      res.writeHead(r.statusCode ?? 502, r.headers);
      r.pipe(res);
    });
    up.on('error', () => { res.writeHead(502, { 'content-type': 'application/json' }); res.end('{"code":"BACKEND_UNREACHABLE","message":"Backend not reachable"}'); });
    req.pipe(up);
    return;
  }
  let file = path.join(root, decodeURIComponent(req.url.split('?')[0]));
  if (!file.startsWith(root)) { res.writeHead(403); return res.end(); }
  if (!fs.existsSync(file) || fs.statSync(file).isDirectory()) file = path.join(root, 'index.html');
  res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-cache' });
  fs.createReadStream(file).pipe(res);
}).listen(port, '127.0.0.1', () => console.log(`INAIVO Flutter web on http://localhost:${port} -> ${backend.origin}`));
