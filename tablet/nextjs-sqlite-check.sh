#!/usr/bin/env bash
# Issue #4 Next.js 16 + React 19 + Node 24 SQLite offline check, run on the Tab A8.
# https://github.com/erroldee1984/TabA8project/issues/4
#
# termux-setup.sh installs this inside the Linux guest as `taba8-nextjs`.
# Run it as the normal `node` user:
#
#   taba8-nextjs setup            create ~/tab-a8-check (ESM, lockfile, Next 16, React 19, SQLite)
#   taba8-nextjs serve            run one Webpack dev server on 127.0.0.1:3000 (session 1)
#   taba8-nextjs warm             warm / and /api/check while online (session 2)
#   taba8-nextjs offline-check    verify offline reload, edit greeting in nano, re-check both routes
#   taba8-nextjs verify-restart   after stopping and restarting serve: verify both routes again
#
# Results are appended to ~/taba8-issue-4-results.md for recording on-tablet
# outcomes separately from the PC test. No credentials or addresses are saved.

set -euo pipefail

EXPECT_PLATFORM="${TABA8_EXPECT_PLATFORM:-linux}"
EXPECT_ARCH="${TABA8_EXPECT_ARCH:-arm64}"
NODE_MAJOR="${TABA8_NODE_MAJOR:-24}"
EDITOR_CMD="${TABA8_EDITOR:-nano}"
PROBE_URL="${TABA8_OFFLINE_PROBE:-https://github.com}"
PROBE_TIMEOUT="${TABA8_PROBE_TIMEOUT:-5}"
FETCH_TIMEOUT="${TABA8_FETCH_TIMEOUT:-120}"
PORT="${TABA8_PORT:-3000}"
PROJECT="${TABA8_NEXTJS_PROJECT:-$HOME/tab-a8-check}"
RESULTS="${TABA8_NEXTJS_RESULTS:-$HOME/taba8-issue-4-results.md}"
STATE="${TABA8_NEXTJS_STATE:-$HOME/.taba8-nextjs-state}"
SERVER_RUN_FILE="${TABA8_NEXTJS_SERVER_RUN:-$HOME/.taba8-nextjs-server-run}"
TRIES=3
SEED_GREETING="Tab A8 ready."
SEED_LABEL="offline OK"

case ":$PATH:" in
  *:/usr/local/bin:*) ;;
  *) export PATH="${PATH:+$PATH:}/usr/local/bin" ;;
esac

FAILED=0
RESULT_LINES=()
pass() { RESULT_LINES+=("PASS $1"); printf '  PASS %s\n' "$1"; }
flunk() { RESULT_LINES+=("FAIL $1"); printf '  FAIL %s\n' "$1"; FAILED=1; }
ask() { printf '%s ' "$1"; local reply=""; read -r reply || true; printf '%s' "$reply" > "$ANSWER"; }

usage() {
  sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  printf 'Usage: taba8-nextjs {setup|serve|warm|offline-check|verify-restart}\n'
}

# online returns 0 when the probe URL answers, 1 when offline, 2 when the probe fails.
online() {
  local rc=0
  command -v curl >/dev/null 2>&1 || return 2
  curl -sS --max-time "$PROBE_TIMEOUT" -o /dev/null "$PROBE_URL" 2>/dev/null || rc=$?
  case "$rc" in
    0) return 0 ;;
    5|6|7|28) return 1 ;;
    *) return 2 ;;
  esac
}

record_results() {
  local title="$1" verdict=PASS line
  (( FAILED )) && verdict=FAIL
  {
    printf '\n## %s: %s\n\n' "$title" "$verdict"
    printf -- '- Date: %s\n' "$(date '+%F %H:%M')"
    for line in "${RESULT_LINES[@]}"; do printf -- '- %s\n' "$line"; done
  } >> "$RESULTS"
  printf '\n%s: %s. Results appended to %s\n' "$title" "$verdict" "$RESULTS"
}

check_env() {
  local got
  if command -v node >/dev/null 2>&1; then
    if got=$(node -p 'process.platform + " " + process.arch' 2>/dev/null); then
      if [[ "$got" == "$EXPECT_PLATFORM $EXPECT_ARCH" ]]; then pass "platform: $got"
      else flunk "platform: $got (expected $EXPECT_PLATFORM $EXPECT_ARCH)"; fi
    else
      flunk "platform: node failed to run"
    fi
    if got=$(node --version 2>/dev/null); then
      if [[ "$got" == "v$NODE_MAJOR".* ]]; then pass "node: $got"
      else flunk "node: $got (expected v$NODE_MAJOR)"; fi
    else
      flunk "node: failed to run"
    fi
    if node --input-type=module -e "import { DatabaseSync } from 'node:sqlite'; const db = new DatabaseSync(':memory:'); db.close();" 2>/dev/null; then
      pass "sqlite: node:sqlite"
    else
      flunk "sqlite: node:sqlite not available"
    fi
  else
    flunk "node: not installed"
  fi
  if command -v npm >/dev/null 2>&1; then
    if got=$(npm --version 2>/dev/null); then pass "npm: $got"
    else flunk "npm: failed to run"; fi
  else
    flunk "npm: not installed"
  fi
  if command -v curl >/dev/null 2>&1; then pass "curl: available"
  else flunk "curl: not installed (apt-get install curl)"; fi
  if command -v "$EDITOR_CMD" >/dev/null 2>&1; then pass "editor: $(basename "$EDITOR_CMD")"
  else flunk "editor: $EDITOR_CMD not found"; fi
  if [[ -w "$HOME" ]]; then pass "home: writable"; else flunk "home: $HOME is not writable"; fi
  if [[ "$(id -u)" != 0 ]]; then pass "user: $(id -un)"
  else flunk "user: root (log in with --user node)"; fi
  case "$PROJECT" in
    "$HOME"/*) pass "project: inside home" ;;
    *) flunk "project: $PROJECT is outside $HOME" ;;
  esac
}

pkg_version() {
  node -e '
    const fs = require("node:fs");
    try {
      const p = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      process.stdout.write(String(p.version || ""));
    } catch {}
  ' "$1" 2>/dev/null || true
}

fetch_route() {
  local path="$1" out_file="$2" code
  code=$(curl -sS --max-time "$FETCH_TIMEOUT" -o "$out_file" -w '%{http_code}' "http://127.0.0.1:${PORT}${path}" 2>/dev/null || true)
  printf '%s' "${code:-000}"
}

check_api_route() {
  local name="${1:-api}" body_file="$TMP_DIR/api.body" code body label
  code=$(fetch_route "/api/check" "$body_file")
  if [[ "$code" != "200" ]]; then
    flunk "$name: HTTP $code on /api/check"
    return 1
  fi
  body=$(cat "$body_file")
  label=$(node -e '
    try {
      const d = JSON.parse(process.argv[1]);
      process.stdout.write(typeof d.label === "string" ? d.label : "");
    } catch {}
  ' "$body" 2>/dev/null || true)
  if [[ "$label" == "$SEED_LABEL" ]]; then
    pass "$name: $label"
    return 0
  fi
  flunk "$name: unexpected payload [$body]"
  return 1
}

cmd_setup() {
  local rc=0 next_ver react_ver react_dom_ver seeded
  printf 'Checking environment\n'
  check_env
  if (( FAILED )); then record_results setup; return 1; fi

  if [[ -e "$PROJECT" ]]; then
    printf '%s already exists. Remove or rename it before running setup again.\n' "$PROJECT" >&2
    return 1
  fi

  printf '\nCreating %s\n' "$PROJECT"
  mkdir -p "$PROJECT/app/api/check"
  cd "$PROJECT"

  if ! npm init -y >/dev/null 2>&1 || ! npm pkg set type=module >/dev/null 2>&1; then
    flunk "manifest: failed to initialize ESM package.json"
    record_results setup
    return 1
  fi

  printf 'Installing next@16 react@19 react-dom@19 inside the guest...\n'
  npm install --no-audit --no-fund --ignore-scripts next@16 react@19 react-dom@19 || rc=$?
  if (( rc != 0 )); then
    if (( rc == 137 )); then
      flunk "install: npm install exited 137 (SIGKILL / possible memory limit)"
    else
      flunk "install: npm install exited $rc"
    fi
    record_results setup
    return 1
  fi

  if [[ -f "$PROJECT/package-lock.json" ]]; then pass "lockfile: package-lock.json"
  else flunk "lockfile: package-lock.json missing"; fi

  next_ver=$(pkg_version "$PROJECT/node_modules/next/package.json")
  react_ver=$(pkg_version "$PROJECT/node_modules/react/package.json")
  react_dom_ver=$(pkg_version "$PROJECT/node_modules/react-dom/package.json")
  if [[ "$next_ver" == 16.* ]]; then pass "next: $next_ver"
  else flunk "next: ${next_ver:-missing} (expected 16.x)"; fi
  if [[ "$react_ver" == 19.* ]]; then pass "react: $react_ver"
  else flunk "react: ${react_ver:-missing} (expected 19.x)"; fi
  if [[ "$react_dom_ver" == 19.* ]]; then pass "react-dom: $react_dom_ver"
  else flunk "react-dom: ${react_dom_ver:-missing} (expected 19.x)"; fi

  cat > "$PROJECT/app/layout.js" <<'EOF'
export default function Layout({ children }) {
  return <html lang="en"><body>{children}</body></html>
}
EOF
  cat > "$PROJECT/app/page.js" <<'EOF'
export default function Page() {
  return <main>Tab A8 ready. <a href="/api/check">Read SQLite</a></main>
}
EOF
  cat > "$PROJECT/app/api/check/route.js" <<'EOF'
import { DatabaseSync } from 'node:sqlite'
export const runtime = 'nodejs'
export const dynamic = 'force-dynamic'

export function GET() {
  const db = new DatabaseSync('demo.sqlite')
  try {
    const row = db.prepare('SELECT label FROM demo WHERE id = 1').get()
    return Response.json(row)
  } finally {
    db.close()
  }
}
EOF

  seeded=$(node --input-type=module <<'EOF' 2>/dev/null || true
import { DatabaseSync } from 'node:sqlite'
const db = new DatabaseSync('demo.sqlite')
db.exec('CREATE TABLE IF NOT EXISTS demo (id INTEGER PRIMARY KEY, label TEXT)')
db.prepare('INSERT OR REPLACE INTO demo VALUES (1, ?)').run('offline OK')
const row = db.prepare('SELECT label FROM demo WHERE id = 1').get()
db.close()
process.stdout.write(row ? String(row.label) : '')
EOF
  )
  if [[ "$seeded" == "$SEED_LABEL" ]]; then pass "seed: $seeded"
  else flunk "seed: failed to write and read demo.sqlite"; fi

  record_results setup
  if (( ! FAILED )); then
    cat <<EOF

Next:
  1. Session 1: taba8-nextjs serve
  2. Session 2 (online): taba8-nextjs warm
  3. Turn off Wi-Fi, open http://127.0.0.1:${PORT} in Chrome, then run: taba8-nextjs offline-check
EOF
  fi
  (( ! FAILED ))
}

cmd_serve() {
  local rc=0 child="" prev_run="" run_id cur_marker=""
  if [[ ! -x "$PROJECT/node_modules/.bin/next" ]]; then
    printf '%s is not set up. Run taba8-nextjs setup first.\n' "$PROJECT" >&2
    return 1
  fi
  cd "$PROJECT"
  [[ -f "$SERVER_RUN_FILE" ]] && prev_run=$(cat "$SERVER_RUN_FILE" 2>/dev/null || true)
  run_id="$(date +%s)-$$"
  printf '%s\n' "$run_id" > "$SERVER_RUN_FILE"
  printf 'Starting Next.js Webpack dev server on http://127.0.0.1:%s\n' "$PORT"
  printf 'Stop with Ctrl+C when ready to test restart.\n'

  trap '[[ -n "$child" ]] && { kill -TERM "$child" 2>/dev/null || true; wait "$child" 2>/dev/null || true; }; exit 0' INT TERM
  NEXT_TELEMETRY_DISABLED=1 ./node_modules/.bin/next dev --webpack --hostname 127.0.0.1 --port "$PORT" &
  child=$!
  wait "$child" || rc=$?
  trap - INT TERM

  if (( rc != 0 && rc != 130 && rc != 143 )); then
    [[ -f "$SERVER_RUN_FILE" ]] && cur_marker=$(cat "$SERVER_RUN_FILE" 2>/dev/null || true)
    if [[ "$cur_marker" == "$run_id" ]]; then
      if [[ -n "$prev_run" ]]; then
        printf '%s\n' "$prev_run" > "$SERVER_RUN_FILE"
      else
        rm -f "$SERVER_RUN_FILE"
      fi
    fi
    if (( rc == 137 )); then
      flunk "serve: dev server exited 137 (SIGKILL / possible memory limit)"
    else
      flunk "serve: dev server exited $rc (compiler or runtime failure)"
    fi
    record_results serve
    return "$rc"
  fi
  return 0
}

cmd_warm() {
  local rc=0 page_file="$TMP_DIR/page.body" code body
  printf 'Checking online state and warming routes on http://127.0.0.1:%s\n' "$PORT"
  online || rc=$?
  if (( rc == 2 )); then
    flunk "online: probe failed (check curl, probe URL and timeout; apt-get install curl)"
    record_results "warm (online)"
    return 1
  elif (( rc != 0 )); then
    flunk "online: network is offline (warm must run while online)"
    record_results "warm (online)"
    return 1
  fi
  pass "online: network up for warm"

  code=$(fetch_route "/" "$page_file")
  body=$(cat "$page_file" 2>/dev/null || true)
  if [[ "$code" == "200" && "$body" == *"$SEED_GREETING"* && "$body" == *"/api/check"* ]]; then
    pass "page: HTTP 200 with greeting and /api/check link"
  else
    flunk "page: HTTP $code on / (is taba8-nextjs serve running?)"
  fi
  check_api_route api || true
  record_results "warm (online)"
  (( ! FAILED ))
}

cmd_offline_check() {
  local i rc msg page_file="$TMP_DIR/page.body" code body initial_body="" srv_run=""
  printf 'Checking offline state\n'
  for (( i = 1; i <= TRIES; i++ )); do
    ask "Turn off Wi-Fi and mobile data on the tablet, then press Enter."
    rc=0
    online || rc=$?
    if (( rc == 2 )); then
      flunk "offline: probe failed (check curl, probe URL and timeout; apt-get install curl)"
      record_results offline-check
      return 1
    fi
    if (( rc != 0 )); then break; fi
    printf '  The network still answers.\n'
  done
  if (( i > TRIES )); then
    flunk "offline: network still online after $TRIES tries"
    record_results offline-check
    return 1
  fi
  pass "offline: no network during the edit"

  code=$(fetch_route "/" "$page_file")
  body=$(cat "$page_file" 2>/dev/null || true)
  if [[ "$code" == "200" && "$body" == *"/api/check"* ]]; then
    pass "offline page: HTTP 200"
    initial_body="$body"
  else
    flunk "offline page: HTTP $code on / (is taba8-nextjs serve running?)"
    record_results offline-check
    return 1
  fi
  if ! check_api_route "api (offline)"; then
    record_results offline-check
    return 1
  fi
  [[ -f "$SERVER_RUN_FILE" ]] && srv_run=$(cat "$SERVER_RUN_FILE" 2>/dev/null || true)
  if [[ -z "$srv_run" ]]; then
    flunk "server: run marker missing (start the dev server with taba8-nextjs serve)"
    record_results offline-check
    return 1
  fi

  for (( i = 1; i <= TRIES; i++ )); do
    ask "Type the new greeting you'll put in app/page.js (no quotes, backslashes, <, >, { or }):"
    msg=$(cat "$ANSWER")
    if [[ -n "$msg" && "$msg" != "$SEED_GREETING" && "$initial_body" != *"$msg"* && "$msg" != *"'"* && "$msg" != *'"'* && "$msg" != *\\* && "$msg" != *'<'* && "$msg" != *'>'* && "$msg" != *'{'* && "$msg" != *'}'* ]]; then
      break
    fi
    printf '  Use a plain greeting that differs from [%s] and does not already appear on /.\n' "$SEED_GREETING"
  done
  if (( i > TRIES )); then
    flunk "edit: no usable greeting entered"
    record_results offline-check
    return 1
  fi

  for (( i = 1; i <= TRIES; i++ )); do
    printf 'Opening %s/app/page.js. Replace "%s" with "%s", then save and exit.\n' "$PROJECT" "$SEED_GREETING" "$msg"
    "$EDITOR_CMD" "$PROJECT/app/page.js" || true
    code=$(fetch_route "/" "$page_file")
    body=$(cat "$page_file" 2>/dev/null || true)
    if [[ "$code" == "200" && "$body" == *"$msg"* ]]; then
      break
    fi
    printf '  HTTP %s on /, expected [%s] in page body.\n' "$code" "$msg"
    (( i < TRIES )) && ask "Press Enter to edit again."
  done
  if (( i > TRIES )); then
    flunk "reload: [$msg] did not appear on / (last HTTP $code)"
    record_results offline-check
    return 1
  fi
  pass "reload: $msg"

  ask "Refresh http://127.0.0.1:${PORT}/ in Chrome with Wi-Fi still off. Did you see the new text? [y/N]"
  if [[ "$(cat "$ANSWER")" =~ ^[Yy] ]]; then
    pass "chrome: reloaded offline"
  else
    flunk "chrome: browser reload not confirmed"
    record_results offline-check
    return 1
  fi

  rc=0
  online || rc=$?
  if (( rc == 2 )); then
    flunk "offline: probe failed after edit"
    record_results offline-check
    return 1
  elif (( rc == 0 )); then
    flunk "offline: network came back before verification finished"
    record_results offline-check
    return 1
  fi

  if ! check_api_route "api (after edit)"; then
    record_results offline-check
    return 1
  fi

  srv_run=""
  [[ -f "$SERVER_RUN_FILE" ]] && srv_run=$(cat "$SERVER_RUN_FILE" 2>/dev/null || true)
  if [[ -z "$srv_run" ]]; then
    flunk "server: run marker missing (start the dev server with taba8-nextjs serve)"
    record_results offline-check
    return 1
  fi
  printf 'greeting=%s\nserver_run=%s\n' "$msg" "$srv_run" > "$STATE"
  record_results offline-check
  if (( ! FAILED )); then
    printf 'Next: stop the dev server (Ctrl+C), start `taba8-nextjs serve` from a fresh session, then run `taba8-nextjs verify-restart`.\n'
  fi
  (( ! FAILED ))
}

state_get() { grep "^$1=" "$STATE" 2>/dev/null | tail -n1 | cut -d= -f2- || true; }

cmd_verify_restart() {
  local want prev_run cur_run page_file="$TMP_DIR/page.body" code body
  if [[ ! -f "$STATE" ]]; then
    printf 'No saved state. Run taba8-nextjs offline-check first.\n' >&2
    return 1
  fi
  want=$(state_get greeting)
  if [[ -z "$want" ]]; then
    flunk "state: saved greeting missing"
    record_results verify-restart
    return 1
  fi
  prev_run=$(state_get server_run)
  cur_run=""
  [[ -f "$SERVER_RUN_FILE" ]] && cur_run=$(cat "$SERVER_RUN_FILE" 2>/dev/null || true)
  if [[ -z "$prev_run" || -z "$cur_run" ]]; then
    flunk "restart: server run marker missing (run taba8-nextjs serve before offline-check and restart it before verify-restart)"
    record_results verify-restart
    return 1
  fi
  if [[ "$cur_run" == "$prev_run" ]]; then
    flunk "restart: server was not restarted (stop serve with Ctrl+C and start a fresh session)"
    record_results verify-restart
    return 1
  fi
  pass "restart: fresh server session"

  code=$(fetch_route "/" "$page_file")
  body=$(cat "$page_file" 2>/dev/null || true)
  if [[ "$code" == "200" && "$body" == *"$want"* ]]; then
    pass "page: $want"
  else
    flunk "page: HTTP $code on / (expected [$want])"
  fi
  check_api_route api || true
  record_results verify-restart
  if (( ! FAILED )); then
    printf 'Copy %s into docs/test-notes/issue-4.md (kept separate from the PC test).\n' "$RESULTS"
  fi
  (( ! FAILED ))
}

TMP_DIR=$(mktemp -d)
ANSWER="$TMP_DIR/answer"
trap 'rm -rf "$TMP_DIR"' EXIT

case "${1:-}" in
  setup)
    (( $# == 1 )) || { usage >&2; exit 2; }
    cmd_setup ;;
  serve)
    (( $# == 1 )) || { usage >&2; exit 2; }
    cmd_serve ;;
  warm)
    (( $# == 1 )) || { usage >&2; exit 2; }
    cmd_warm ;;
  offline-check)
    (( $# == 1 )) || { usage >&2; exit 2; }
    cmd_offline_check ;;
  verify-restart)
    (( $# == 1 )) || { usage >&2; exit 2; }
    cmd_verify_restart ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
