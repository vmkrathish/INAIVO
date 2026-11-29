// Regression: the Flutter web dev proxy (tool/serve_web.mjs) must reach an https backend instead of answering with its redirect.
// Run: node --test tool/serve_web.test.mjs   (needs openssl to make a throw-away certificate; nothing leaves this machine)
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import https from 'node:https';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync, spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'inaivo-proxy-'));

function freePort() {
  return new Promise((res) => { const s = http.createServer().listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => res(port)); }); });
}
function request(port, opts, body) {
  return new Promise((resolve, reject) => {
    const r = http.request({ hostname: '127.0.0.1', port, ...opts }, (x) => { let b = ''; x.on('data', (c) => (b += c)); x.on('end', () => resolve({ status: x.statusCode, headers: x.headers, body: b })); });
    r.on('error', reject); if (body) r.write(body); r.end();
  });
}
async function startProxy(backendUrl) {
  const port = await freePort();
  const child = spawn(process.execPath, [path.join(here, 'serve_web.mjs')], { env: { ...process.env, BACKEND: backendUrl, PORT: String(port), NODE_TLS_REJECT_UNAUTHORIZED: '0' }, stdio: 'pipe' });
  await new Promise((res, rej) => { child.stdout.on('data', (d) => String(d).includes('INAIVO Flutter web') && res()); child.on('error', rej); setTimeout(() => rej(new Error('proxy did not start')), 8000); });
  return { port, stop: () => child.kill() };
}

test('an https backend is reached over TLS: method, body and Authorization header arrive intact, and no redirect is returned', async (t) => {
  const key = path.join(tmp, 'k.pem'), cert = path.join(tmp, 'c.pem');
  execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', key, '-out', cert, '-days', '1', '-subj', '/CN=localhost'], { stdio: 'ignore' });
  const seen = [];
  const backend = https.createServer({ key: fs.readFileSync(key), cert: fs.readFileSync(cert) }, (req, res) => {
    let b = ''; req.on('data', (c) => (b += c));
    req.on('end', () => { seen.push({ method: req.method, url: req.url, auth: req.headers.authorization, body: b }); res.writeHead(200, { 'content-type': 'application/json' }); res.end('{"ok":true}'); });
  });
  await new Promise((r) => backend.listen(0, '127.0.0.1', r));
  const proxy = await startProxy(`https://localhost:${backend.address().port}`);
  t.after(() => { proxy.stop(); backend.close(); });

  const get = await request(proxy.port, { path: '/api/v1/auth/me', method: 'GET', headers: { authorization: 'Bearer abc' } });
  assert.equal(get.status, 200, 'must not be a 301/307 redirect to the https URL');
  const post = await request(proxy.port, { path: '/api/v1/auth/login', method: 'POST', headers: { 'content-type': 'application/json' } }, '{"identifier":"x"}');
  assert.equal(post.status, 200);
  assert.deepEqual(seen.map((s) => [s.method, s.url, s.auth ?? null, s.body]),
    [['GET', '/api/v1/auth/me', 'Bearer abc', ''], ['POST', '/api/v1/auth/login', null, '{"identifier":"x"}']]);
});

test('a plain http backend (the local FastAPI) still works', async (t) => {
  const seen = [];
  const backend = http.createServer((req, res) => { seen.push(req.url); res.writeHead(200, { 'content-type': 'application/json' }); res.end('{"ok":true}'); });
  await new Promise((r) => backend.listen(0, '127.0.0.1', r));
  const proxy = await startProxy(`http://127.0.0.1:${backend.address().port}`);
  t.after(() => { proxy.stop(); backend.close(); });
  const r = await request(proxy.port, { path: '/api/v1/health', method: 'GET' });
  assert.equal(r.status, 200);
  assert.deepEqual(seen, ['/api/v1/health']);
});

test.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
