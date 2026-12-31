// Serves site/ on this Mac with the same headers Cloudflare will send: node scripts/site.mjs [port]
import { createServer } from 'node:http';
import { createReadStream, readFileSync, statSync } from 'node:fs';
import { extname, join, normalize } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../site', import.meta.url)), port = Number(process.argv[2] ?? 8788);
const types = { '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript', '.webp': 'image/webp', '.png': 'image/png',
  '.jpg': 'image/jpeg', '.mp4': 'video/mp4', '.zip': 'application/zip' };
const rules = [];
for (const line of readFileSync(join(root, '_headers'), 'utf8').split('\n')) {
  if (/^\S/.test(line)) rules.push([line.trim().replace(/\*$/, ''), []]);
  else if (line.trim()) rules.at(-1)[1].push(line.trim().split(/:\s(.*)/s).slice(0, 2));
}
createServer((request, response) => {
  const path = normalize(decodeURIComponent(new URL(request.url, 'http://localhost').pathname));
  for (const [start, headers] of rules) if (path.startsWith(start)) for (const [name, value] of headers) {
    // There is no https here to upgrade to.
    if (name !== 'Strict-Transport-Security') response.setHeader(name, value.replace('; upgrade-insecure-requests', ''));
  }
  let file = join(root, path.endsWith('/') ? path + 'index.html' : path), info;
  try { info = statSync(file); if (!info.isFile() || path.startsWith('/_')) throw 0; } catch { response.statusCode = 404; file = join(root, '404.html'); info = statSync(file); }
  response.setHeader('Content-Type', types[extname(file)] ?? 'application/octet-stream');
  const range = /^bytes=(\d+)-(\d*)$/.exec(request.headers.range ?? '');
  const from = range ? Number(range[1]) : 0, to = range && range[2] ? Math.min(Number(range[2]), info.size - 1) : info.size - 1;
  if (range) { response.statusCode = 206; response.setHeader('Content-Range', `bytes ${from}-${to}/${info.size}`); }
  response.setHeader('Accept-Ranges', 'bytes');
  response.setHeader('Content-Length', to - from + 1);
  createReadStream(file, { start: from, end: to }).pipe(response);
}).listen(port, '127.0.0.1', () => console.log(`http://localhost:${port}`));
