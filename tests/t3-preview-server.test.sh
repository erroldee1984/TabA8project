#!/usr/bin/env bash
# Tests for scripts/t3-preview-server.mjs. Run: bash tests/t3-preview-server.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER="$ROOT/scripts/t3-preview-server.mjs"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1" "expected [$3] got [$2]"; fi; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in output"; fi; }

TMP=$(mktemp -d)
SERVER_PID=""
cleanup() {
  if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

echo "CLI argument validation"
out=$(node "$SERVER" --port nope 2>&1); rc=$?
if (( rc != 0 )); then ok "rejects non-numeric port"; else fail "rejects non-numeric port" "rc=0"; fi
has "explains bad port" "$out" "port"

out=$(node "$SERVER" --port 70000 2>&1); rc=$?
if (( rc != 0 )); then ok "rejects out-of-range port"; else fail "rejects out-of-range port" "rc=0"; fi

out=$(node "$SERVER" --bogus 2>&1); rc=$?
if (( rc != 0 )); then ok "rejects unknown flag"; else fail "rejects unknown flag" "rc=0"; fi

echo "loopback HTTP behavior"
node "$SERVER" --port 0 > "$TMP/server.out" 2> "$TMP/server.err" &
SERVER_PID=$!

ready=""
for _ in $(seq 1 50); do
  if grep -q '^READY ' "$TMP/server.out" 2>/dev/null; then
    ready=$(grep -m1 '^READY ' "$TMP/server.out")
    break
  fi
  sleep 0.1
done

if [[ "$ready" =~ ^READY\ http://127\.0\.0\.1:([0-9]+)$ ]]; then
  ok "binds to 127.0.0.1 and prints READY URL"
  URL="${ready#READY }"
else
  fail "binds to 127.0.0.1 and prints READY URL" "got [$ready] err=[$(cat "$TMP/server.err")]"
  printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
  exit 1
fi

html=$(curl -fsS "$URL/")
rc=$?
eq "GET / returns 200" "$rc" "0"
has "GET / shows preview title" "$html" "Tab A8 Remote Preview Check"
has "GET / shows ping button" "$html" "/ping"

ping_client_out=$(node -e '
const vm = require("node:vm");
const assert = require("node:assert/strict");
const html = process.argv[1];
const match = html.match(/<script>([\s\S]*?)<\/script>/);
assert.ok(match, "missing script tag");
assert.ok(html.includes("id=\"ping-status\""), "missing ping-status element");

function makeEl() {
  return {
    textContent: "",
    listeners: {},
    addEventListener(type, fn) { this.listeners[type] = fn; },
  };
}

const els = {
  "ping-btn": makeEl(),
  "ping-status": makeEl(),
  started: makeEl(),
  uptime: makeEl(),
  ticks: makeEl(),
  pings: makeEl(),
};

let fetchImpl;
const unhandled = [];
process.on("unhandledRejection", (e) => unhandled.push(e));

vm.runInNewContext(match[1], {
  document: { getElementById: (id) => els[id] },
  fetch: (...args) => fetchImpl(...args),
  Error,
});

(async () => {
  fetchImpl = async () => ({
    ok: true,
    status: 200,
    json: async () => ({ startedAt: "t0", uptimeSeconds: 12, ticks: 12, pings: 3 }),
  });
  await els["ping-btn"].listeners.click();
  assert.equal(els.pings.textContent, 3);
  assert.equal(els["ping-status"].textContent, "");

  fetchImpl = async () => ({ ok: false, status: 502, json: async () => ({}) });
  await els["ping-btn"].listeners.click();
  assert.match(els["ping-status"].textContent, /Ping failed.*502/);

  fetchImpl = async () => { throw new Error("offline"); };
  await els["ping-btn"].listeners.click();
  assert.match(els["ping-status"].textContent, /Ping failed.*offline/);

  fetchImpl = async () => ({
    ok: true,
    status: 200,
    json: async () => { throw new Error("bad json"); },
  });
  await els["ping-btn"].listeners.click();
  assert.match(els["ping-status"].textContent, /Ping failed.*bad json/);

  fetchImpl = async () => ({
    ok: true,
    status: 200,
    json: async () => ({ startedAt: "t0", uptimeSeconds: 20, ticks: 20, pings: 4 }),
  });
  await els["ping-btn"].listeners.click();
  assert.equal(els.pings.textContent, 4);
  assert.equal(els["ping-status"].textContent, "");

  assert.equal(unhandled.length, 0);
  process.stdout.write("ok");
})().catch((err) => {
  process.stderr.write(err.stack || String(err));
  process.exit(1);
});
' "$html" 2>&1)
eq "ping client handles success and errors inline" "$ping_client_out" "ok"

health1=$(curl -fsS "$URL/health")
rc=$?
eq "GET /health returns 200" "$rc" "0"
has "GET /health reports status ok" "$health1" '"status":"ok"'
has "GET /health reports zero initial pings" "$health1" '"pings":0'
started1=$(node -e 'const d = JSON.parse(process.argv[1]); console.log(d.startedAt || "");' "$health1")
if [[ -n "$started1" ]]; then ok "GET /health includes startedAt"; else fail "GET /health includes startedAt" "$health1"; fi

ping_resp=$(curl -fsS -X POST "$URL/ping")
rc=$?
eq "POST /ping returns 200" "$rc" "0"
has "POST /ping increments pings to 1" "$ping_resp" '"pings":1'

health2=$(curl -fsS "$URL/health")
started2=$(node -e 'const d = JSON.parse(process.argv[1]); console.log(d.startedAt || "");' "$health2")
eq "startedAt stays identical across requests" "$started2" "$started1"
has "GET /health reflects incremented ping" "$health2" '"pings":1'

code=$(curl -s -o /dev/null -w '%{http_code}' "$URL/does-not-exist")
eq "unknown path returns 404" "$code" "404"

bad_code=$(node -e '
const net = require("node:net");
const u = new URL(process.argv[1]);
const s = net.connect(Number(u.port), u.hostname, () => {
  s.write("GET http://[bad HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n");
});
let data = "";
s.on("data", (c) => { data += c.toString(); });
s.on("end", () => {
  const m = data.match(/^HTTP\/1\.1 ([0-9]{3})/);
  process.stdout.write(m ? m[1] : "");
});
' "$URL")
eq "malformed URL returns 400 without crashing" "$bad_code" "400"
health3=$(curl -fsS "$URL/health")
has "server stays alive after malformed request" "$health3" '"status":"ok"'

echo "clean shutdown"
kill -TERM "$SERVER_PID"
wait "$SERVER_PID"; rc=$?
SERVER_PID=""
eq "exits 0 on SIGTERM" "$rc" "0"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
