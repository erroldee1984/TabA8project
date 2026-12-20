#!/usr/bin/env bash
# Tests for tablet/nextjs-sqlite-check.sh. Run: bash tests/nextjs-sqlite-check.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/tablet/nextjs-sqlite-check.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1" "expected [$3] got [$2]"; fi; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in: ${2:0:400}"; fi; }

TMP=$(mktemp -d)
BG_PIDS=()
cleanup() {
  local pid
  for pid in "${BG_PIDS[@]}"; do
    if kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  rm -rf "$TMP"
}
trap cleanup EXIT

HOST_PLATFORM=$(node -p 'process.platform')
HOST_ARCH=$(node -p 'process.arch')
HOST_MAJOR=$(node -p 'process.versions.node.split(".")[0]')

# Fake npm that creates package.json, package-lock.json, and a lightweight
# loopback dev server at ./node_modules/.bin/next that serves app/page.js and
# reads demo.sqlite via Node's real node:sqlite!
make_fake_npm() {
  local bin_dir="$1"
  mkdir -p "$bin_dir"
  cat > "$bin_dir/npm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  --version) echo "11.0.0"; exit 0 ;;
  init)
    printf '{"name":"tab-a8-check","version":"1.0.0"}\n' > package.json
    exit 0 ;;
  pkg)
    if [[ "${2:-}" == "set" && "${3:-}" == "type=module" ]]; then
      node -e '
        const fs = require("node:fs");
        const p = JSON.parse(fs.readFileSync("package.json", "utf8"));
        p.type = "module";
        fs.writeFileSync("package.json", JSON.stringify(p, null, 2) + "\n");
      '
    fi
    exit 0 ;;
  install)
    [[ "${FAKE_NPM_FAIL:-}" == "install" ]] && { echo "npm ERR! simulated install failure" >&2; exit 1; }
    mkdir -p node_modules/.bin node_modules/next node_modules/react node_modules/react-dom
    printf '{"name":"next","version":"16.5.3"}\n' > node_modules/next/package.json
    printf '{"name":"react","version":"19.3.1"}\n' > node_modules/react/package.json
    printf '{"name":"react-dom","version":"19.3.1"}\n' > node_modules/react-dom/package.json
    printf '{"name":"tab-a8-check","lockfileVersion":3}\n' > package-lock.json
    cat > node_modules/.bin/next <<'NEXTEOF'
#!/usr/bin/env node
import fs from 'node:fs';
import http from 'node:http';
import { DatabaseSync } from 'node:sqlite';

const args = process.argv.slice(2);
if (process.env.FAKE_NEXT_EXIT) {
  process.stderr.write(process.env.FAKE_NEXT_ERR || 'simulated next failure\n');
  process.exit(Number(process.env.FAKE_NEXT_EXIT));
}
let host = '127.0.0.1';
let port = 3000;
for (let i = 0; i < args.length; i += 1) {
  if (args[i] === '--hostname') host = args[i + 1];
  if (args[i] === '--port') port = Number(args[i + 1]);
}
const server = http.createServer((req, res) => {
  if (req.url === '/') {
    const src = fs.readFileSync('app/page.js', 'utf8');
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end(src);
    return;
  }
  if (req.url === '/api/check') {
    if (fs.existsSync('fail-api')) {
      res.writeHead(500, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Simulated route error');
      return;
    }
    const db = new DatabaseSync('demo.sqlite');
    try {
      const row = db.prepare('SELECT label FROM demo WHERE id = 1').get();
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify(row));
    } finally {
      db.close();
    }
    return;
  }
  res.writeHead(404);
  res.end('not found');
});
const stop = () => {
  server.close(() => process.exit(0));
  if (typeof server.closeAllConnections === 'function') server.closeAllConnections();
};
process.on('SIGINT', stop);
process.on('SIGTERM', stop);
server.listen(port, host, () => {
  process.stdout.write(`Ready on http://${host}:${port}\n`);
});
NEXTEOF
    chmod +x node_modules/.bin/next
    exit 0 ;;
esac
EOF
  chmod +x "$bin_dir/npm"
}

# Fake curl that simulates online/offline for the probe URL while passing real
# loopback HTTP requests through to system curl.
SYS_CURL=$(command -v curl)
make_fake_curl() {
  local bin_dir="$1"
  cat > "$bin_dir/curl" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == *"probe.invalid"* ]]; then
    mode=\$(cat "\${FAKE_NET_FILE:-/dev/null}" 2>/dev/null || echo offline)
    case "\$mode" in
      online) exit 0 ;;
      offline) exit 6 ;;
      broken) exit 35 ;;
    esac
  fi
done
exec "$SYS_CURL" "\$@"
EOF
  chmod +x "$bin_dir/curl"
}

make_fake_editor() {
  local bin_dir="$1"
  cat > "$bin_dir/fake-editor" <<'EOF'
#!/usr/bin/env bash
target="$1"
if [[ -n "${FAKE_EDIT_TEXT:-}" ]]; then
  cat > "$target" <<JSEOF
export default function Page() {
  return <main>${FAKE_EDIT_TEXT} <a href="/api/check">Read SQLite</a></main>
}
JSEOF
fi
if [[ -n "${FAKE_BREAK_API_AFTER_EDIT:-}" ]]; then
  : > "$(dirname "$target")/../fail-api"
fi
if [[ -n "${FAKE_REMOVE_MARKER_AFTER_EDIT:-}" ]]; then
  rm -f "$FAKE_REMOVE_MARKER_AFTER_EDIT"
fi
EOF
  chmod +x "$bin_dir/fake-editor"
}

start_server() {
  local dir="$1" log="$2"
  run_cmd "$dir" serve > "$log" 2>&1 &
  LAST_SRV_PID=$!
  BG_PIDS+=("$LAST_SRV_PID")
  for _ in $(seq 1 50); do
    if grep -q "Ready on http://127.0.0.1:$PORT" "$log" 2>/dev/null; then
      return 0
    fi
    sleep 0.1
  done
  fail "server became ready on port $PORT" "$(cat "$log" 2>/dev/null || true)"
  return 1
}

# Pick a free ephemeral loopback port for the fake Next server.
free_port() {
  node -e '
    const net = require("node:net");
    const s = net.createServer();
    s.listen(0, "127.0.0.1", () => {
      const p = s.address().port;
      s.close(() => process.stdout.write(String(p)));
    });
  '
}

STUBS="$TMP/stubs"
make_fake_npm "$STUBS"
make_fake_curl "$STUBS"
make_fake_editor "$STUBS"

run_cmd() {
  local dir="$1"; shift
  env PATH="$STUBS:$PATH" HOME="$dir" \
    TABA8_EXPECT_PLATFORM="$HOST_PLATFORM" \
    TABA8_EXPECT_ARCH="$HOST_ARCH" \
    TABA8_NODE_MAJOR="$HOST_MAJOR" \
    TABA8_EDITOR="$STUBS/fake-editor" \
    TABA8_OFFLINE_PROBE="https://probe.invalid" \
    TABA8_PORT="${PORT:-3000}" \
    FAKE_NET_FILE="$dir/net" \
    bash "$SCRIPT" "$@"
}

echo "setup"
D1="$TMP/d1"; mkdir -p "$D1"
out=$(run_cmd "$D1" setup 2>&1); rc=$?
eq "setup succeeds" "$rc" "0"
has "reports platform and arch" "$out" "PASS platform: $HOST_PLATFORM $HOST_ARCH"
has "reports node version" "$out" "PASS node: v$HOST_MAJOR."
has "reports node:sqlite available" "$out" "PASS sqlite: node:sqlite"
has "reports next 16 installed" "$out" "PASS next: 16.5.3"
has "reports react 19 installed" "$out" "PASS react: 19.3.1"
has "reports lockfile created" "$out" "PASS lockfile: package-lock.json"
has "reports sqlite seeded" "$out" "PASS seed: offline OK"
eq "sets type=module in package.json" "$(node -p "JSON.parse(require('fs').readFileSync('$D1/tab-a8-check/package.json','utf8')).type")" "module"
eq "creates app/api/check/route.js" "$([[ -f "$D1/tab-a8-check/app/api/check/route.js" ]] && echo yes)" "yes"
has "records setup pass in results" "$(cat "$D1/taba8-issue-4-results.md" 2>/dev/null)" "## setup: PASS"

out=$(run_cmd "$D1" setup 2>&1); rc=$?
eq "refuses to overwrite existing project" "$rc" "1"
has "explains existing directory" "$out" "already exists"

D_FAIL="$TMP/dfail"; mkdir -p "$D_FAIL"
out=$(FAKE_NPM_FAIL=install run_cmd "$D_FAIL" setup 2>&1); rc=$?
eq "fails cleanly when npm install fails" "$rc" "1"
has "records npm install failure in results" "$(cat "$D_FAIL/taba8-issue-4-results.md" 2>/dev/null)" "## setup: FAIL"

echo "serve, warm, offline-check, and verify-restart"
PORT=$(free_port)
# When server is down, warm reports single HTTP 000 (not 000000)
echo online > "$D1/net"
out=$(run_cmd "$D1" warm 2>&1); rc=$?
eq "warm fails when server is down" "$rc" "1"
has "reports single HTTP 000 when unreachable" "$out" "HTTP 000 on /"
if [[ "$out" != *"000000"* ]]; then ok "does not double 000 status"; else fail "does not double 000 status" "$out"; fi

start_server "$D1" "$D1/serve.out"
SRV_PID=$LAST_SRV_PID

echo offline > "$D1/net"
out=$(run_cmd "$D1" warm 2>&1); rc=$?
eq "warm fails when offline" "$rc" "1"
has "warm explains online requirement" "$out" "offline"

echo online > "$D1/net"
out=$(run_cmd "$D1" warm 2>&1); rc=$?
eq "warm succeeds against running server" "$rc" "0"
has "warm checks home page" "$out" "PASS page: HTTP 200"
has "warm checks sqlite route" "$out" "PASS api: offline OK"
has "records warm pass in results" "$(cat "$D1/taba8-issue-4-results.md")" "## warm (online): PASS"

# Offline check must fail while still online or with broken probe
out=$(printf '\n\n\n' | run_cmd "$D1" offline-check 2>&1); rc=$?
eq "offline-check fails while online" "$rc" "1"
has "says network is still up" "$out" "still online"

echo broken > "$D1/net"
out=$(printf '\n' | run_cmd "$D1" offline-check 2>&1); rc=$?
eq "offline-check fails on broken curl probe" "$rc" "1"
has "reports probe failure" "$out" "probe failed"

# Missing or empty server-run marker must fail offline-check before prompting or saving state
echo offline > "$D1/net"
orig_marker=$(cat "$D1/.taba8-nextjs-server-run")
rm -f "$D1/.taba8-nextjs-server-run"
out=$(printf '\nShould not edit\ny\n' | FAKE_EDIT_TEXT="Should not edit" run_cmd "$D1" offline-check 2>&1); rc=$?
eq "offline-check fails when server-run marker is missing" "$rc" "1"
has "explains how to start server with serve" "$out" "taba8-nextjs serve"
has "reports server run marker missing before edit" "$out" "run marker missing"
if [[ "$out" != *"Opening "* ]]; then ok "offline-check fails before opening editor when marker is missing"; else fail "offline-check fails before opening editor when marker is missing" "$out"; fi
eq "does not save state when server-run marker is missing" "$([[ ! -f "$D1/.taba8-nextjs-state" ]] && echo clean)" "clean"

: > "$D1/.taba8-nextjs-server-run"
out=$(printf '\nShould not edit\ny\n' | FAKE_EDIT_TEXT="Should not edit" run_cmd "$D1" offline-check 2>&1); rc=$?
eq "offline-check fails when server-run marker is empty" "$rc" "1"
has "reports server run marker missing for empty file" "$out" "run marker missing"
eq "does not save state when server-run marker is empty" "$([[ ! -f "$D1/.taba8-nextjs-state" ]] && echo clean)" "clean"
printf '%s\n' "$orig_marker" > "$D1/.taba8-nextjs-server-run"

orig_page=$(cat "$D1/tab-a8-check/app/page.js")
out=$(printf '\nMarker lost mid-edit\ny\n' | FAKE_EDIT_TEXT="Marker lost mid-edit" FAKE_REMOVE_MARKER_AFTER_EDIT="$D1/.taba8-nextjs-server-run" run_cmd "$D1" offline-check 2>&1); rc=$?
eq "offline-check fails when marker disappears during edit" "$rc" "1"
has "reports server run marker missing before saving state" "$out" "run marker missing"
has "explains serve requirement before saving state" "$out" "taba8-nextjs serve"
eq "does not save state when marker disappears during edit" "$([[ ! -f "$D1/.taba8-nextjs-state" ]] && echo clean)" "clean"
printf '%s\n' "$orig_marker" > "$D1/.taba8-nextjs-server-run"
printf '%s\n' "$orig_page" > "$D1/tab-a8-check/app/page.js"

# Greetings already present in pre-edit / HTML must be rejected
echo offline > "$D1/net"
out=$(printf '\nTab A8\nready\nRead SQLite\n' | run_cmd "$D1" offline-check 2>&1); rc=$?
eq "offline-check rejects substrings of pre-edit page" "$rc" "1"
has "reports no usable greeting entered" "$out" "no usable greeting entered"
eq "does not save state on rejected greeting substrings" "$([[ ! -f "$D1/.taba8-nextjs-state" ]] && echo clean)" "clean"

# Post-edit API failure must NOT write state
echo offline > "$D1/net"
out=$(printf '\nBroken api edit\ny\n' | FAKE_EDIT_TEXT="Broken api edit" FAKE_BREAK_API_AFTER_EDIT=1 run_cmd "$D1" offline-check 2>&1); rc=$?
eq "offline-check fails when post-edit api fails" "$rc" "1"
eq "does not save state when post-edit api fails" "$([[ ! -f "$D1/.taba8-nextjs-state" ]] && echo clean)" "clean"
rm -f "$D1/tab-a8-check/fail-api"

# Offline check passes when offline, greeting is edited, and Chrome reload confirmed
echo offline > "$D1/net"
out=$(printf '\nEdited offline on Tab A8\ny\n' | FAKE_EDIT_TEXT="Edited offline on Tab A8" run_cmd "$D1" offline-check 2>&1); rc=$?
eq "offline-check succeeds with offline edit" "$rc" "0"
has "verifies offline state" "$out" "PASS offline: no network during the edit"
has "verifies updated greeting on reload" "$out" "PASS reload: Edited offline on Tab A8"
has "verifies Chrome reload confirmation" "$out" "PASS chrome: reloaded offline"
has "verifies sqlite route still works offline" "$out" "PASS api (after edit): offline OK"
has "records offline-check pass" "$(cat "$D1/taba8-issue-4-results.md")" "## offline-check: PASS"

# verify-restart must fail if server was NOT restarted
out=$(run_cmd "$D1" verify-restart 2>&1); rc=$?
eq "verify-restart fails before server restart" "$rc" "1"
has "explains server was not restarted" "$out" "not restarted"

# Failed second serve must restore the previous marker so verify-restart still fails
saved_marker=$(cat "$D1/.taba8-nextjs-server-run")
out=$(FAKE_NEXT_EXIT=1 FAKE_NEXT_ERR="EADDRINUSE" run_cmd "$D1" serve 2>&1); rc=$?
eq "second serve fails when next exits non-zero" "$rc" "1"
eq "failed second serve preserves previous marker" "$(cat "$D1/.taba8-nextjs-server-run")" "$saved_marker"
out=$(run_cmd "$D1" verify-restart 2>&1); rc=$?
eq "verify-restart still fails after failed second serve" "$rc" "1"
has "still explains server was not restarted" "$out" "not restarted"

# verify-restart must fail when current or saved server-run marker is missing
rm -f "$D1/.taba8-nextjs-server-run"
out=$(run_cmd "$D1" verify-restart 2>&1); rc=$?
eq "verify-restart fails when current marker is missing" "$rc" "1"
has "reports missing marker for current session" "$out" "marker missing"
printf '%s\n' "$saved_marker" > "$D1/.taba8-nextjs-server-run"

saved_state=$(cat "$D1/.taba8-nextjs-state")
printf 'greeting=Edited offline on Tab A8\nserver_run=\n' > "$D1/.taba8-nextjs-state"
out=$(run_cmd "$D1" verify-restart 2>&1); rc=$?
eq "verify-restart fails when saved marker is empty" "$rc" "1"
has "reports missing marker for saved session" "$out" "marker missing"
printf '%s\n' "$saved_state" > "$D1/.taba8-nextjs-state"

# Stop and restart server, then run verify-restart
kill -TERM "$SRV_PID"
wait "$SRV_PID" 2>/dev/null || true

PORT=$(free_port)
start_server "$D1" "$D1/serve2.out"
SRV_PID2=$LAST_SRV_PID

out=$(run_cmd "$D1" verify-restart 2>&1); rc=$?
eq "verify-restart succeeds after restart" "$rc" "0"
has "verifies server was restarted" "$out" "PASS restart: fresh server session"
has "verifies edited greeting survived restart" "$out" "PASS page: Edited offline on Tab A8"
has "verifies sqlite route survived restart" "$out" "PASS api: offline OK"
has "records verify-restart pass" "$(cat "$D1/taba8-issue-4-results.md")" "## verify-restart: PASS"

kill -TERM "$SRV_PID2"
wait "$SRV_PID2" 2>/dev/null || true

echo "serve records compiler failure or signal 9 termination"
out=$(FAKE_NEXT_EXIT=137 FAKE_NEXT_ERR="Killed" run_cmd "$D1" serve 2>&1); rc=$?
eq "serve returns non-zero on signal 9" "$rc" "137"
has "records signal 9 in results" "$(cat "$D1/taba8-issue-4-results.md")" "exited 137"
has "notes SIGKILL / memory limit" "$(cat "$D1/taba8-issue-4-results.md")" "SIGKILL"

D_NOMARK="$TMP/dnomark"; mkdir -p "$D_NOMARK/tab-a8-check"
cp -R "$D1/tab-a8-check/node_modules" "$D_NOMARK/tab-a8-check/node_modules"
out=$(FAKE_NEXT_EXIT=137 FAKE_NEXT_ERR="Killed" run_cmd "$D_NOMARK" serve 2>&1); rc=$?
eq "serve with no prior marker returns non-zero on signal 9" "$rc" "137"
eq "failed serve with no prior marker leaves no marker file" "$([[ ! -e "$D_NOMARK/.taba8-nextjs-server-run" ]] && echo clean)" "clean"

echo "usage"
out=$(run_cmd "$D1" bogus 2>&1); rc=$?
eq "rejects unknown subcommand" "$rc" "2"
has "prints usage" "$out" "Usage: taba8-nextjs"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
