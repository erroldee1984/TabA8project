#!/usr/bin/env bash
# Smoke tests: drive scripts/issue-2-t3-remote.sh end to end with scripted
# answers and a no-op browser opener. Run: bash tests/issue-2-wizard-smoke.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WIZARD="$ROOT/scripts/issue-2-t3-remote.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in notes"; fi; }
lacks(){ if [[ "$2" != *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] leaked into notes"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/wslview"; chmod +x "$TMP/bin/wslview"

run() {
  local name="$1"; shift
  printf '%s\n' "$@" | env PATH="$TMP/bin:$PATH" \
    NOTES_STATE="$TMP/$name.state" NOTES_FILE="$TMP/$name.md" \
    bash "$WIZARD" > "$TMP/$name.out" 2>&1
}

echo "managed preview server path, everything passes"
run pass_managed \
  "" \
  "service" y y y \
  "app" y y y y \
  y y y \
  "" y "home Wi-Fi -> phone hotspot (mobile data)" "5 minutes" "same thread and preview resumed; no duplicate task" y y \
  n
rc=$?
if (( rc == 0 )); then ok "wizard exits 0"; else fail "wizard exits 0" "rc=$rc; $(tail -8 "$TMP/pass_managed.out")"; fi
md=$(cat "$TMP/pass_managed.md" 2>/dev/null)
out=$(cat "$TMP/pass_managed.out" 2>/dev/null)
has "starts loopback preview server" "$out" "http://127.0.0.1:"
has "records host mode" "$md" "| Host mode | service |"
has "records T3 client" "$md" "| T3 client | app |"
has "records preview server stayed running" "$md" "same loopback server stayed running"
has "records no port forwarding" "$md" "| Public port forwarding used | no |"
has "records network transition" "$md" "| Network transition | home Wi-Fi -> phone hotspot (mobile data) |"
has "records lock duration" "$md" "| Lock duration | 5 minutes |"
has "records reconnect result" "$md" "| Reconnect result | same thread and preview resumed; no duplicate task |"
has "passes overall" "$md" "**Result:** pass"
lacks "never leaks loopback URL into notes" "$md" "127.0.0.1"

echo "manual server path with failures and sensitive strings in notes"
run fail_redacted \
  "" \
  "" n y n "failed on 192.168.1.42:3000 and my-pc.tail1234.ts.net" \
  "browser" "Play listing incompatible" n y n n "used https://app.t3.codes/pair?code=ABCD-EFGH as dev@example.com for thread afc8abb8-3f25-4cb9-bbb8-ffcd2c33d329 code 482913" \
  n n y \
  "" n "" "3 minutes" "" n n "duplicate task on fe80::1a2b:3c4d" \
  n
rc=$?
if (( rc == 0 )); then ok "failure path exits 0"; else fail "failure path exits 0" "rc=$rc; $(tail -8 "$TMP/fail_redacted.out")"; fi
md=$(cat "$TMP/fail_redacted.md" 2>/dev/null)
state=$(cat "$TMP/fail_redacted.state" 2>/dev/null)
has "records browser client" "$md" "| T3 client | browser |"
has "records browser reason" "$md" "| Reason for that client | Play listing incompatible |"
has "records manual server" "$md" "| Preview server check | manual server (not managed by wizard) |"
has "flags missing approval check with preserved reason" "$md" "device approval was not confirmed on"
has "flags missing host mode" "$md" "host mode"
has "flags host not staying up during test" "$md" "host did not stay awake"
has "flags missing network transition and reconnect result" "$md" "network transition was not recorded"
has "flags port forwarding not ruled out" "$md" "public port forwarding was not ruled out"
has "records unconfirmed port forwarding" "$md" "| Public port forwarding used | unconfirmed |"
lacks "does not claim port forwarding was used" "$md" "| Public port forwarding used | yes |"
has "marks overall result not yet passing" "$md" "**Result:** not yet passing"
lacks "redacts IPv4 from notes" "$md" "192.168.1.42"
lacks "redacts tailnet host from notes" "$md" "my-pc.tail1234.ts.net"
lacks "redacts pairing URL from notes" "$md" "app.t3.codes/pair"
lacks "redacts email from notes" "$md" "dev@example.com"
lacks "redacts UUID from notes" "$md" "afc8abb8-3f25-4cb9-bbb8-ffcd2c33d329"
lacks "redacts 6-digit code from notes" "$md" "482913"
lacks "redacts IPv6 from notes" "$md" "fe80::1a2b:3c4d"
lacks "redacts pairing URL from state file" "$state" "app.t3.codes/pair"
lacks "redacts UUID from state file" "$state" "afc8abb8-3f25-4cb9-bbb8-ffcd2c33d329"

echo "managed server dies mid-run: crit_reconnect fails even if user answers yes"
cat > "$TMP/dying-server.mjs" <<'EOF'
import http from 'node:http';
const server = http.createServer((req, res) => {
  res.writeHead(200, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify({ status: 'ok', startedAt: '2026-12-20T00:00:00.000Z', uptimeSeconds: 1, ticks: 1, pings: 0 }));
  server.close(() => process.exit(0));
  if (typeof server.closeAllConnections === 'function') server.closeAllConnections();
});
server.listen(0, '127.0.0.1', () => {
  const { port } = server.address();
  process.stdout.write(`READY http://127.0.0.1:${port}\n`);
});
EOF
printf '%s\n' \
  "" \
  "service" y y y \
  "app" y y y y \
  y y y \
  "" y "home Wi-Fi -> phone hotspot (mobile data)" "5 minutes" "same thread resumed" y y \
  n | env PATH="$TMP/bin:$PATH" PREVIEW_SERVER="$TMP/dying-server.mjs" \
  NOTES_STATE="$TMP/dying.state" NOTES_FILE="$TMP/dying.md" \
  bash "$WIZARD" > "$TMP/dying.out" 2>&1
rc=$?
if (( rc == 0 )); then ok "dying-server run exits 0"; else fail "dying-server run exits 0" "rc=$rc; $(tail -8 "$TMP/dying.out")"; fi
md=$(cat "$TMP/dying.md" 2>/dev/null)
has "records server stopped unexpectedly" "$md" "| Preview server check | loopback server stopped unexpectedly |"
has "fails crit_reconnect when managed server stopped" "$md" "managed loopback preview server stopped or restarted"
has "does not pass overall when managed server stopped" "$md" "**Result:** not yet passing"

echo "pre-test power setting unconfirmed but host stayed awake during test"
run host_awake_split \
  "" \
  "service" y n y \
  "app" y y y y \
  n y y \
  "" y "home Wi-Fi -> phone hotspot (mobile data)" "5 minutes" "same thread resumed" y y \
  n
rc=$?
if (( rc == 0 )); then ok "host_awake_split exits 0"; else fail "host_awake_split exits 0" "rc=$rc; $(tail -8 "$TMP/host_awake_split.out")"; fi
md=$(cat "$TMP/host_awake_split.md" 2>/dev/null)
has "records host stayed awake yes" "$md" "| Host stayed awake | yes |"
has "flags unconfirmed sleep/power settings" "$md" "host sleep/power settings were not confirmed configured"
lacks "does not contradict host stayed awake" "$md" "host staying awake was not confirmed"

echo "signal cleanup stops managed preview server and deletes log"
check_signal() {
  local name="$1" sig="$2" expected_rc="$3"
  local fifo="$TMP/$name.fifo" sdir="$TMP/$name.tmp"
  mkfifo "$fifo"; mkdir -p "$sdir"
  set -m
  env PATH="$TMP/bin:$PATH" TMPDIR="$sdir" \
    NOTES_STATE="$TMP/$name.state" NOTES_FILE="$TMP/$name.md" \
    bash "$WIZARD" < "$fifo" > "$TMP/$name.out" 2>&1 &
  local wpid=$!
  set +m
  exec 3>"$fifo"
  printf '%s\n' \
    "" \
    "service" y y y \
    "app" y y y y \
    y >&3
  local url=""
  for _ in $(seq 1 50); do
    url=$(sed -nE 's/.*(http:\/\/127\.0\.0\.1:[0-9]+).*/\1/p' "$TMP/$name.out" | head -n1)
    [[ -n "$url" ]] && break
    sleep 0.1
  done
  if [[ -z "$url" ]]; then
    exec 3>&-
    kill "$wpid" 2>/dev/null || true
    wait "$wpid" 2>/dev/null || true
    fail "$name started managed server" "$(cat "$TMP/$name.out")"
    return
  fi
  kill "-$sig" "$wpid" 2>/dev/null || true
  wait "$wpid"; local rc=$?
  exec 3>&-
  if [[ "$rc" == "$expected_rc" ]]; then ok "$name exits $expected_rc on SIG$sig"; else fail "$name exits $expected_rc on SIG$sig" "got rc=$rc"; fi
  if curl -fsS "$url/health" >/dev/null 2>&1; then
    fail "$name stops managed preview server" "$url still responding"
  else
    ok "$name stops managed preview server"
  fi
  local leftover
  leftover=$(ls -A "$sdir")
  if [[ -z "$leftover" ]]; then ok "$name deletes preview server log"; else fail "$name deletes preview server log" "leftover: $leftover"; fi
}
check_signal sigterm TERM 143
check_signal sigint INT 130

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
