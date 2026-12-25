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

CASE_NUM=0
RC=0; OUT=""; RES=""
run_case() {
  local input="$1"; shift
  CASE_NUM=$((CASE_NUM + 1))
  local home="$TMP/home-$CASE_NUM"
  mkdir -p "$home"
  RC=0
  if [[ -n "$input" ]]; then
    OUT=$(HOME="$home" bash "$SCRIPT" "$@" <<< "$input" 2>&1) || RC=$?
  else
    OUT=$(HOME="$home" bash "$SCRIPT" "$@" 2>&1) || RC=$?
  fi
  RES=$(cat "$home/taba8-issue-9-results.md" 2>/dev/null || true)
}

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

run_case "" preflight "$EXPO_GO_DIR"
assert_eq "$RC" "0" "preflight passes on a standard Expo project"
assert_contains "$RES" "## preflight: PASS" "records preflight PASS"
assert_contains "$RES" "PASS expo: ~54.0.0" "records Expo SDK version"
assert_contains "$RES" "PASS client-hint: Expo Go (unless unsupported native modules require a development build)" "hints Expo Go with native-module caveat"
assert_contains "$RES" "keep native builds on the PC" "records native-builds-on-PC note"
assert_not_contains "$RES" "secret-expo-project" "does not leak project folder name"
assert_not_contains "$RES" "@private/mobile-app" "does not leak package name"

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

run_case "" preflight "$DEV_CLIENT_DIR"
assert_eq "$RC" "0" "preflight passes on an expo-dev-client project"
assert_contains "$RES" "PASS client-hint: development build (expo-dev-client present)" "hints development build when expo-dev-client is present"

NON_EXPO_DIR="$TMP/not-expo"
mkdir -p "$NON_EXPO_DIR"
printf '{"name":"plain","dependencies":{"react":"19.0.0"}}\n' > "$NON_EXPO_DIR/package.json"
run_case "" preflight "$NON_EXPO_DIR"
assert_eq "$RC" "1" "preflight fails on a non-Expo project"
assert_contains "$OUT" "FAIL expo: no expo dependency" "reports missing expo dependency"

BAD_JSON_DIR="$TMP/bad-json"
mkdir -p "$BAD_JSON_DIR"
printf '{invalid json\n' > "$BAD_JSON_DIR/package.json"
run_case "" preflight "$BAD_JSON_DIR"
assert_eq "$RC" "1" "preflight fails on invalid package.json"
assert_contains "$OUT" "FAIL expo: package.json is not valid JSON" "distinguishes invalid JSON from missing expo"

UNREADABLE_DIR="$TMP/unreadable-json"
mkdir -p "$UNREADABLE_DIR"
printf '{"dependencies":{"expo":"~54.0.0"}}\n' > "$UNREADABLE_DIR/package.json"
chmod 000 "$UNREADABLE_DIR/package.json"
if [[ ! -r "$UNREADABLE_DIR/package.json" ]]; then
  run_case "" preflight "$UNREADABLE_DIR"
  assert_eq "$RC" "1" "preflight fails on unreadable package.json"
  assert_contains "$OUT" "FAIL expo: failed to read package.json" "distinguishes unreadable package.json from invalid JSON"
fi
chmod 644 "$UNREADABLE_DIR/package.json"

NULL_JSON_DIR="$TMP/null-json"
mkdir -p "$NULL_JSON_DIR"
printf 'null\n' > "$NULL_JSON_DIR/package.json"
run_case "" preflight "$NULL_JSON_DIR"
assert_eq "$RC" "1" "preflight fails on JSON null package.json"
assert_contains "$OUT" "FAIL expo: package.json is not valid JSON" "reports JSON null as invalid package.json"

ARRAY_JSON_DIR="$TMP/array-json"
mkdir -p "$ARRAY_JSON_DIR"
printf '[]\n' > "$ARRAY_JSON_DIR/package.json"
run_case "" preflight "$ARRAY_JSON_DIR"
assert_eq "$RC" "1" "preflight fails on JSON array package.json"
assert_contains "$OUT" "FAIL expo: package.json is not valid JSON" "reports JSON array as invalid package.json"

BOTH_DEPS_DIR="$TMP/both-deps"
mkdir -p "$BOTH_DEPS_DIR"
printf '{"dependencies":{"expo":"~54.0.0"},"devDependencies":{"expo":"~53.0.0"}}\n' > "$BOTH_DEPS_DIR/package.json"
run_case "" preflight "$BOTH_DEPS_DIR"
assert_eq "$RC" "0" "preflight passes when expo is in both dependencies and devDependencies"
assert_contains "$RES" "PASS expo: ~54.0.0" "prefers dependencies.expo over devDependencies.expo"

NON_OBJ_DEPS_DIR="$TMP/non-obj-deps"
mkdir -p "$NON_OBJ_DEPS_DIR"
printf '{"dependencies":null,"devDependencies":{"expo":"~54.0.0"}}\n' > "$NON_OBJ_DEPS_DIR/package.json"
run_case "" preflight "$NON_OBJ_DEPS_DIR"
assert_eq "$RC" "0" "preflight handles null dependencies when devDependencies declares expo"
assert_contains "$RES" "PASS expo: ~54.0.0" "reads devDependencies.expo when dependencies is null"

LINK_DEP_DIR="$TMP/link-dep"
mkdir -p "$LINK_DEP_DIR"
printf '{"dependencies":{"expo":"link:../secret-app"}}\n' > "$LINK_DEP_DIR/package.json"
run_case "" preflight "$LINK_DEP_DIR"
assert_eq "$RC" "0" "preflight redacts link: expo dependency"
assert_not_contains "$RES" "secret-app" "does not leak link: dependency path"
assert_not_contains "$RES" "link:" "does not leak link: prefix"

SCP_DEP_DIR="$TMP/scp-dep"
mkdir -p "$SCP_DEP_DIR"
printf '{"dependencies":{"expo":"git@github.com:org/secret-scp.git"}}\n' > "$SCP_DEP_DIR/package.json"
run_case "" preflight "$SCP_DEP_DIR"
assert_eq "$RC" "0" "preflight redacts SCP git expo dependency"
assert_not_contains "$RES" "secret-scp" "does not leak SCP git repo path"
assert_not_contains "$RES" "git@github.com" "does not leak SCP git host"

printf 'check-metro\n'
run_case "" check-metro "$METRO_OK"
assert_eq "$RC" "0" "check-metro passes when Metro responds packager-status:running"
assert_contains "$RES" "## metro: PASS" "records metro PASS"
assert_contains "$RES" "PASS metro: local Metro responded packager-status:running" "records Metro status"
assert_not_contains "$RES" "$METRO_OK" "does not leak Metro URL or port"

run_case "" check-metro "$METRO_WRONG"
assert_eq "$RC" "1" "check-metro fails when endpoint returns unexpected body"
assert_contains "$OUT" "FAIL metro" "reports unexpected Metro status"

run_case "" check-metro "$METRO_ERR"
assert_eq "$RC" "1" "check-metro fails on HTTP 500"

run_case "" check-metro "http://192.168.1.50:8081/status"
assert_eq "$RC" "2" "check-metro rejects non-loopback URLs"

printf 'record-preview\n'
run_case $'expo-go\n2.32.19 exp://192.168.1.42:8081 ::1 abc-def.exp.direct code 482913 user@example.com\nlan\nWSL2 mirrored networking\ny\ny\ny\ny\n' record-preview
assert_eq "$RC" "0" "record-preview passes when all checks are confirmed"
assert_contains "$RES" "## preview: PASS" "records preview PASS"
assert_contains "$RES" "PASS client: Expo Go (2.32.19" "records client and version"
assert_contains "$RES" "PASS network: LAN (same trusted network)" "records network mode"
assert_contains "$RES" "NOTE prerequisites: WSL2 mirrored networking" "records redacted prerequisites"
assert_contains "$RES" "PASS metro-direct: tablet connected to Metro independently of T3 Connect (native builds kept on PC)" "records direct Metro check"
assert_contains "$RES" "PASS live-reload: PC edit appeared on the tablet" "records live reload"
assert_contains "$RES" "PASS touch: touch interaction worked on the updated screen" "records touch interaction"
assert_contains "$RES" "PASS reconnect: preview reconnected after closing and reopening" "records reconnect"
assert_not_contains "$RES" "192.168.1.42" "redacts private IPv4 address"
assert_not_contains "$RES" "::1" "redacts leading-colon IPv6 address"
assert_not_contains "$RES" "abc-def.exp.direct" "redacts bare exp.direct tunnel hostname"
assert_not_contains "$RES" "exp://" "redacts exp:// URL"
assert_not_contains "$RES" "482913" "redacts 6-digit connection code"
assert_not_contains "$RES" "user@example.com" "redacts email address"

REDACT_INPUT=$(cat <<'EOF'
expo-go
2.32.19 exps://192.168.1.42:8081/secret-app ws://192.168.1.42:8081/hot wss://abc-def.exp.direct/ws git+ssh://git@github.com/org/secret-repo.git /home/alice/secret-app C:\Users\alice\secret-win ~/secret-home ../secret-rel link:../secret-link
lan
WSL2/LAN fe80::1%eth0 fd00::1/64 ::1/128 host=::1 "::1" fe80::1; [fe80::1%eth0]:8081 abc-def.exp.direct demo.ngrok.io demo.trycloudflare.com
y
y
y
y
EOF
)
run_case "$REDACT_INPUT" record-preview
assert_eq "$RC" "0" "record-preview redacts paths, IPv6 variants, and URL schemes"
assert_not_contains "$RES" "exps://" "redacts exps:// URL"
assert_not_contains "$RES" "ws://" "redacts ws:// URL"
assert_not_contains "$RES" "wss://" "redacts wss:// URL"
assert_not_contains "$RES" "git+ssh://" "redacts git+ssh:// URL"
assert_not_contains "$RES" "secret-app" "redacts POSIX path"
assert_not_contains "$RES" "secret-win" "redacts Windows path"
assert_not_contains "$RES" "secret-home" "redacts home-relative path"
assert_not_contains "$RES" "secret-rel" "redacts relative path"
assert_not_contains "$RES" "secret-link" "redacts link: path"
assert_not_contains "$RES" "secret-repo" "redacts git+ssh repo path"
assert_not_contains "$RES" "fe80::1" "redacts IPv6 with zone ID and delimiter"
assert_not_contains "$RES" "eth0" "redacts IPv6 zone ID suffix"
assert_not_contains "$RES" "fd00::1/64" "redacts IPv6 CIDR"
assert_not_contains "$RES" "::1" "redacts IPv6 loopback in CIDR, assignment, and quotes"
assert_not_contains "$RES" "abc-def.exp.direct" "redacts exp.direct tunnel hostname"
assert_contains "$RES" "WSL2/LAN" "preserves non-path slash text"
assert_contains "$RES" "demo.ngrok.io" "leaves non-exp.direct ngrok hostname unredacted"
assert_contains "$RES" "demo.trycloudflare.com" "leaves non-exp.direct trycloudflare hostname unredacted"

IP_PATH_INPUT=$(cat <<'EOF'
expo-go
192.168.1.42:8081/ip-port-path 192.168.1.42/ip-path [fe80::1%eth0]:8081/brk-path ::ffff:192.168.1.42:8081/mapped-path ::1/loop-path ::/bare-path 2001:db8::1/v6-path
lan
WSL2;/home/alice/semi-path {/home/alice/brace-path} </home/alice/angle-path> git@github.com:org/secret-scp.git
y
y
y
y
EOF
)
run_case "$IP_PATH_INPUT" record-preview
assert_eq "$RC" "0" "record-preview redacts scheme-less IP paths, delimited paths, and SCP git remotes"
assert_not_contains "$RES" "ip-port-path" "redacts path after IPv4:port"
assert_not_contains "$RES" "ip-path" "redacts path after IPv4"
assert_not_contains "$RES" "brk-path" "redacts path after bracketed IPv6:port"
assert_not_contains "$RES" "mapped-path" "redacts path after IPv4-mapped IPv6:port"
assert_not_contains "$RES" "loop-path" "redacts path after ::1"
assert_not_contains "$RES" "bare-path" "redacts path after ::"
assert_not_contains "$RES" "v6-path" "redacts path after IPv6"
assert_not_contains "$RES" "semi-path" "redacts semicolon-delimited POSIX path"
assert_not_contains "$RES" "brace-path" "redacts brace-delimited POSIX path"
assert_not_contains "$RES" "angle-path" "redacts angle-bracket-delimited POSIX path"
assert_not_contains "$RES" "secret-scp" "redacts SCP git remote path"
assert_not_contains "$RES" "git@github.com" "redacts SCP git remote host"

for alias in expogo "expo go" devbuild "dev build" "development build"; do
  run_case "${alias}"$'\n1.0.0\nlan\nnone\ny\ny\ny\ny\n' record-preview
  assert_eq "$RC" "1" "record-preview rejects client alias '$alias'"
  assert_contains "$RES" "FAIL client: unrecognized client choice" "reports unrecognized choice for '$alias'"
done

run_case $'dev-build\n1.0.0\ntunnel\nnone\ny\ny\nn\ny\n' record-preview
assert_eq "$RC" "1" "record-preview fails separately when touch interaction is declined"
assert_contains "$RES" "FAIL touch" "records touch failure distinctly from live-reload"

run_case $'dev-build\n1.0.0\ntunnel\nnone\ny\ny\ny\nn\n' record-preview
assert_eq "$RC" "1" "record-preview fails when reconnect is declined"
assert_contains "$RES" "## preview: FAIL" "records preview FAIL on declined reconnect"

printf 'usage\n'
run_case "" bogus
assert_eq "$RC" "2" "rejects unknown subcommand"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
