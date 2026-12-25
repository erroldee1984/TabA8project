#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/issue-9-expo-preview.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1" >&2; }
assert_eq()       { if [[ "$1" == "$2" ]]; then ok "$3"; else fail "$3 (got '$1', want '$2')"; fi; }
assert_contains() { if [[ "$1" == *"$2"* ]]; then ok "$3"; else fail "$3 (missing '$2')"; fi; }
assert_not_contains() { if [[ "$1" != *"$2"* ]]; then ok "$3"; else fail "$3 (unexpected '$2')"; fi; }

TMP=$(mktemp -d)
SERVER_PID=""
cleanup() {
  [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null || true
  rm -rf "$TMP"
}
trap cleanup EXIT

start_metro_stub() {
  local port_file="$TMP/port"
  node -e '
    const http = require("node:http");
    const fs = require("node:fs");
    const server = http.createServer((req, res) => {
      if (req.url === "/status") {
        res.writeHead(200, { "Content-Type": "text/plain" });
        res.end("packager-status:running");
        return;
      }
      if (req.url === "/wrong") {
        res.writeHead(200, { "Content-Type": "text/plain" });
        res.end("hello");
        return;
      }
      res.writeHead(500);
      res.end("error");
    });
    server.listen(0, "127.0.0.1", () => {
      fs.writeFileSync(process.argv[1], String(server.address().port));
    });
  ' "$port_file" >/dev/null 2>&1 &
  SERVER_PID=$!
  for _ in $(seq 1 50); do
    [[ -s "$port_file" ]] && break
    sleep 0.05
  done
  PORT=$(cat "$port_file")
}

PORT=""
start_metro_stub
METRO_OK="http://127.0.0.1:$PORT/status"
METRO_WRONG="http://127.0.0.1:$PORT/wrong"
METRO_ERR="http://127.0.0.1:$PORT/err"

printf 'preflight\n'
EXPO_GO_DIR="$TMP/secret-expo-project"
mkdir -p "$EXPO_GO_DIR"
cat > "$EXPO_GO_DIR/package.json" <<'EOF'
{
  "name": "@private/mobile-app",
  "dependencies": {
    "expo": "~54.0.0",
    "react-native": "0.81.0"
  }
}
EOF

HOME_1="$TMP/home-1"; mkdir -p "$HOME_1"
rc=0
out=$(HOME="$HOME_1" bash "$SCRIPT" preflight "$EXPO_GO_DIR" 2>&1) || rc=$?
assert_eq "$rc" "0" "preflight passes on a standard Expo project"
res1=$(cat "$HOME_1/taba8-issue-9-results.md")
assert_contains "$res1" "## preflight: PASS" "records preflight PASS"
assert_contains "$res1" "PASS expo: ~54.0.0" "records Expo SDK version"
assert_contains "$res1" "PASS client-hint: Expo Go" "hints Expo Go when expo-dev-client is absent"
assert_not_contains "$res1" "secret-expo-project" "does not leak project folder name"
assert_not_contains "$res1" "@private/mobile-app" "does not leak package name"

DEV_CLIENT_DIR="$TMP/dev-client-project"
mkdir -p "$DEV_CLIENT_DIR"
cat > "$DEV_CLIENT_DIR/package.json" <<'EOF'
{
  "name": "@private/dev-mobile",
  "dependencies": {
    "expo": "~54.0.0",
    "expo-dev-client": "~6.0.0"
  }
}
EOF

HOME_2="$TMP/home-2"; mkdir -p "$HOME_2"
rc=0
out=$(HOME="$HOME_2" bash "$SCRIPT" preflight "$DEV_CLIENT_DIR" 2>&1) || rc=$?
assert_eq "$rc" "0" "preflight passes on an expo-dev-client project"
res2=$(cat "$HOME_2/taba8-issue-9-results.md")
assert_contains "$res2" "PASS client-hint: development build" "hints development build when expo-dev-client is present"

NON_EXPO_DIR="$TMP/not-expo"
mkdir -p "$NON_EXPO_DIR"
printf '{"name":"plain","dependencies":{"react":"19.0.0"}}\n' > "$NON_EXPO_DIR/package.json"
HOME_3="$TMP/home-3"; mkdir -p "$HOME_3"
rc=0
out=$(HOME="$HOME_3" bash "$SCRIPT" preflight "$NON_EXPO_DIR" 2>&1) || rc=$?
assert_eq "$rc" "1" "preflight fails on a non-Expo project"
assert_contains "$out" "FAIL expo" "reports missing expo dependency"

printf 'check-metro\n'
HOME_4="$TMP/home-4"; mkdir -p "$HOME_4"
rc=0
out=$(HOME="$HOME_4" bash "$SCRIPT" check-metro "$METRO_OK" 2>&1) || rc=$?
assert_eq "$rc" "0" "check-metro passes when Metro responds packager-status:running"
res4=$(cat "$HOME_4/taba8-issue-9-results.md")
assert_contains "$res4" "## metro: PASS" "records metro PASS"
assert_contains "$res4" "PASS metro: packager-status:running (verified independently of T3 Connect)" "records Metro status"
assert_not_contains "$res4" "$METRO_OK" "does not leak Metro URL or port"

HOME_5="$TMP/home-5"; mkdir -p "$HOME_5"
rc=0
out=$(HOME="$HOME_5" bash "$SCRIPT" check-metro "$METRO_WRONG" 2>&1) || rc=$?
assert_eq "$rc" "1" "check-metro fails when endpoint returns unexpected body"
assert_contains "$out" "FAIL metro" "reports unexpected Metro status"

HOME_6="$TMP/home-6"; mkdir -p "$HOME_6"
rc=0
out=$(HOME="$HOME_6" bash "$SCRIPT" check-metro "$METRO_ERR" 2>&1) || rc=$?
assert_eq "$rc" "1" "check-metro fails on HTTP 500"

HOME_7="$TMP/home-7"; mkdir -p "$HOME_7"
rc=0
out=$(HOME="$HOME_7" bash "$SCRIPT" check-metro "http://192.168.1.50:8081/status" 2>&1) || rc=$?
assert_eq "$rc" "2" "check-metro rejects non-loopback URLs"

printf 'record-preview\n'
HOME_8="$TMP/home-8"; mkdir -p "$HOME_8"
rc=0
out=$(HOME="$HOME_8" bash "$SCRIPT" record-preview <<< $'expo-go\n2.32.19 exp://192.168.1.42:8081 code 482913 user@example.com\nlan\ny\ny\n' 2>&1) || rc=$?
assert_eq "$rc" "0" "record-preview passes when client, live reload, touch, and reconnect are confirmed"
res8=$(cat "$HOME_8/taba8-issue-9-results.md")
assert_contains "$res8" "## preview: PASS" "records preview PASS"
assert_contains "$res8" "PASS client: Expo Go (2.32.19" "records client and version"
assert_contains "$res8" "PASS network: LAN (same trusted network)" "records network mode"
assert_contains "$res8" "PASS live-reload: PC edit appeared on tablet and touch interaction worked" "records live reload and touch"
assert_contains "$res8" "PASS reconnect: preview reconnected after closing and reopening" "records reconnect"
assert_not_contains "$res8" "192.168.1.42" "redacts private IPv4 address"
assert_not_contains "$res8" "exp://" "redacts exp:// URL"
assert_not_contains "$res8" "482913" "redacts 6-digit connection code"
assert_not_contains "$res8" "user@example.com" "redacts email address"

HOME_9="$TMP/home-9"; mkdir -p "$HOME_9"
rc=0
out=$(HOME="$HOME_9" bash "$SCRIPT" record-preview <<< $'dev-build\n1.0.0\ntunnel\ny\nn\n' 2>&1) || rc=$?
assert_eq "$rc" "1" "record-preview fails when reconnect is declined"
assert_contains "$(cat "$HOME_9/taba8-issue-9-results.md")" "## preview: FAIL" "records preview FAIL on declined reconnect"

printf 'usage\n'
rc=0
out=$(bash "$SCRIPT" bogus 2>&1) || rc=$?
assert_eq "$rc" "2" "rejects unknown subcommand"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
