#!/usr/bin/env node
// Harmless loopback-only preview server for issue #2 (T3 Code away from home).
// Binds strictly to 127.0.0.1 so the tablet reaches it only through T3's
// preview tunnel, never via public port forwarding.

import http from 'node:http';

function usage(exitCode) {
  const out = exitCode === 0 ? process.stdout : process.stderr;
  out.write('Usage: node scripts/t3-preview-server.mjs [--port <0-65535>]\n');
  process.exit(exitCode);
}

let port = 0;
const args = process.argv.slice(2);
for (let i = 0; i < args.length; i += 1) {
  const arg = args[i];
  if (arg === '-h' || arg === '--help') {
    usage(0);
  } else if (arg === '--port') {
    const raw = args[i + 1];
    if (raw === undefined || !/^[0-9]+$/.test(raw)) {
      process.stderr.write('Invalid --port value: expected an integer between 0 and 65535.\n');
      usage(2);
    }
    const parsed = Number(raw);
    if (!Number.isInteger(parsed) || parsed < 0 || parsed > 65535) {
      process.stderr.write('Invalid --port value: expected an integer between 0 and 65535.\n');
      usage(2);
    }
    port = parsed;
    i += 1;
  } else {
    process.stderr.write(`Unknown argument: ${arg}\n`);
    usage(2);
  }
}

const startedAt = new Date().toISOString();
const startMs = Date.now();
let ticks = 0;
let pings = 0;

const ticker = setInterval(() => {
  ticks += 1;
}, 1000);
ticker.unref();

function snapshot() {
  return {
    status: 'ok',
    startedAt,
    uptimeSeconds: Math.floor((Date.now() - startMs) / 1000),
    ticks,
    pings,
  };
}

function renderHtml(state) {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Tab A8 Remote Preview Check</title>
  <style>
    body { font-family: system-ui, sans-serif; max-width: 34rem; margin: 2rem auto; padding: 0 1rem; line-height: 1.5; }
    dl { display: grid; grid-template-columns: auto 1fr; gap: 0.4rem 1rem; background: #f4f5f7; padding: 1rem; border-radius: 8px; }
    dt { font-weight: 600; }
    dd { margin: 0; font-family: ui-monospace, monospace; }
    button { font-size: 1rem; padding: 0.6rem 1.1rem; cursor: pointer; }
    #ping-status { margin-left: 0.6rem; color: #b42318; font-size: 0.9rem; }
  </style>
</head>
<body>
  <h1>Tab A8 Remote Preview Check</h1>
  <p>This loopback server runs on the T3 Code host. After switching networks and locking the tablet for 5 minutes, the start time below should stay the same and uptime should keep increasing.</p>
  <dl>
    <dt>Started at</dt><dd id="started">${state.startedAt}</dd>
    <dt>Uptime (s)</dt><dd id="uptime">${state.uptimeSeconds}</dd>
    <dt>Heartbeat ticks</dt><dd id="ticks">${state.ticks}</dd>
    <dt>Pings</dt><dd id="pings">${state.pings}</dd>
  </dl>
  <p><button id="ping-btn" type="button">Send ping</button><span id="ping-status" role="status" aria-live="polite"></span></p>
  <script>
    const btn = document.getElementById('ping-btn');
    const status = document.getElementById('ping-status');
    btn.addEventListener('click', async () => {
      status.textContent = '';
      try {
        const res = await fetch('/ping', { method: 'POST' });
        if (!res.ok) {
          throw new Error('HTTP ' + res.status);
        }
        const data = await res.json();
        document.getElementById('started').textContent = data.startedAt;
        document.getElementById('uptime').textContent = data.uptimeSeconds;
        document.getElementById('ticks').textContent = data.ticks;
        document.getElementById('pings').textContent = data.pings;
      } catch (err) {
        status.textContent = 'Ping failed (' + (err && err.message ? err.message : 'network error') + ').';
      }
    });
  </script>
</body>
</html>
`;
}

function sendJson(res, statusCode, payload) {
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
  });
  res.end(JSON.stringify(payload));
}

const server = http.createServer((req, res) => {
  let url;
  try {
    url = new URL(req.url || '/', 'http://127.0.0.1');
  } catch {
    sendJson(res, 400, { status: 'bad_request' });
    return;
  }
  if (req.method === 'GET' && url.pathname === '/') {
    res.writeHead(200, {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
    });
    res.end(renderHtml(snapshot()));
    return;
  }
  if (req.method === 'GET' && url.pathname === '/health') {
    sendJson(res, 200, snapshot());
    return;
  }
  if (req.method === 'POST' && url.pathname === '/ping') {
    pings += 1;
    sendJson(res, 200, snapshot());
    return;
  }
  sendJson(res, 404, { status: 'not_found' });
});

function shutdown() {
  clearInterval(ticker);
  server.close(() => process.exit(0));
  if (typeof server.closeAllConnections === 'function') {
    server.closeAllConnections();
  }
}

process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);

server.listen(port, '127.0.0.1', () => {
  const addr = server.address();
  const actualPort = typeof addr === 'object' && addr ? addr.port : port;
  process.stdout.write(`READY http://127.0.0.1:${actualPort}\n`);
});
