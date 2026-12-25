#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/tablet/data-source-check.sh"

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

make_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q
  git -C "$dir" config user.name "Test"
  git -C "$dir" config user.email "test@example.com"
  cat > "$dir/.gitignore" <<'EOF'
.env.local
.local-fixtures/
*.sqlite
*.sqlite-wal
*.sqlite-shm
*.sqlite-journal
EOF
  printf '# SUPABASE_SERVICE_ROLE_KEY=commented-out-is-ignored\nVITE_SUPABASE_URL=https://dev-proj.supabase.co\nVITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_demo_key\n' > "$dir/.env.local"
  printf 'ok\n' > "$dir/README.md"
  git -C "$dir" add .gitignore README.md
  git -C "$dir" commit -q -m "init"
}

start_fixture_server() {
  local port_file="$TMP/port"
  node -e '
    const http = require("node:http");
    const fs = require("node:fs");
    const server = http.createServer((req, res) => {
      if (req.url === "/__dev/sqlite/sample") {
        res.writeHead(200, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ total: 123456, source: "sqlite" }));
        return;
      }
      if (req.url === "/__dev/sqlite/empty") {
        res.writeHead(200, { "Content-Type": "application/json" });
        res.end("{}");
        return;
      }
      if (req.url === "/probe-ok") {
        res.writeHead(200, { "Content-Type": "text/plain" });
        res.end("ok");
        return;
      }
      res.writeHead(404);
      res.end("not found");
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
start_fixture_server
FIXTURE_URL="http://127.0.0.1:$PORT/__dev/sqlite/sample"
EMPTY_URL="http://127.0.0.1:$PORT/__dev/sqlite/empty"
ONLINE_PROBE="http://127.0.0.1:$PORT/probe-ok"
OFFLINE_PROBE="http://127.0.0.1:1/unreachable"

printf 'preflight\n'
REPO_OK="$TMP/secret-repo-name"
HOME_OK="$TMP/home-ok"
mkdir -p "$HOME_OK"
make_repo "$REPO_OK"

rc=0
out=$(HOME="$HOME_OK" bash "$SCRIPT" preflight "$REPO_OK" 2>&1) || rc=$?
assert_eq "$rc" "0" "preflight passes on a repo with SQLite gitignore, publishable key, and commented env line"
results=$(cat "$HOME_OK/taba8-issue-8-results.md")
assert_contains "$results" "## preflight: PASS" "records preflight PASS"
assert_contains "$results" "PASS gitignore: SQLite database and journal files ignored" "records gitignore PASS"
assert_contains "$results" "PASS credentials: no privileged keys in repo or local env" "records credentials PASS"
assert_not_contains "$results" "secret-repo-name" "does not leak repository name in results"
assert_not_contains "$results" "sb_publishable_demo_key" "does not leak key in results"

# Missing journal ignore fails preflight
REPO_NO_WAL="$TMP/repo-no-wal"
HOME_NOWAL="$TMP/home-nowal"
mkdir -p "$HOME_NOWAL"
make_repo "$REPO_NO_WAL"
printf '*.sqlite\n' > "$REPO_NO_WAL/.gitignore"
rc=0
out=$(HOME="$HOME_NOWAL" bash "$SCRIPT" preflight "$REPO_NO_WAL" 2>&1) || rc=$?
assert_eq "$rc" "1" "preflight fails when SQLite WAL/journal files are not gitignored"
assert_contains "$out" "FAIL gitignore" "reports gitignore failure"

# Untracked sqlite inside an unignored subdirectory fails preflight
REPO_SUBDIR="$TMP/repo-subdir"
HOME_SUBDIR="$TMP/home-subdir"
mkdir -p "$HOME_SUBDIR"
make_repo "$REPO_SUBDIR"
mkdir -p "$REPO_SUBDIR/unignored dir"
touch "$REPO_SUBDIR/unignored dir/my db.db"
rc=0
out=$(HOME="$HOME_SUBDIR" bash "$SCRIPT" preflight "$REPO_SUBDIR" 2>&1) || rc=$?
assert_eq "$rc" "1" "preflight catches untracked database file inside an unignored subdirectory with spaces"
assert_contains "$out" "FAIL git-clean" "reports git-clean failure for nested db file"

# Privileged service_role key in .env.local fails preflight
REPO_BAD_ENV="$TMP/repo-bad-env"
HOME_BADENV="$TMP/home-badenv"
mkdir -p "$HOME_BADENV"
make_repo "$REPO_BAD_ENV"
printf 'SUPABASE_SERVICE_ROLE_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.secret\n' >> "$REPO_BAD_ENV/.env.local"
rc=0
out=$(HOME="$HOME_BADENV" bash "$SCRIPT" preflight "$REPO_BAD_ENV" 2>&1) || rc=$?
assert_eq "$rc" "1" "preflight fails when a service_role key is present in .env.local"
assert_contains "$out" "FAIL credentials" "reports credential failure"
assert_not_contains "$(cat "$HOME_BADENV/taba8-issue-8-results.md")" "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9" "never writes leaked token to results"

# Privileged key in a large .env.local (>64 KiB) is not missed due to SIGPIPE
REPO_BIG_ENV="$TMP/repo-big-env"
HOME_BIGENV="$TMP/home-bigenv"
mkdir -p "$HOME_BIGENV"
make_repo "$REPO_BIG_ENV"
printf 'SUPABASE_SERVICE_ROLE_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.secret\n' >> "$REPO_BIG_ENV/.env.local"
node -e '
  const fs = require("node:fs");
  fs.appendFileSync(process.argv[1], "FILLER_VALUE=0123456789abcdef\n".repeat(4000));
' "$REPO_BIG_ENV/.env.local"
rc=0
out=$(HOME="$HOME_BIGENV" bash "$SCRIPT" preflight "$REPO_BIG_ENV" 2>&1) || rc=$?
assert_eq "$rc" "1" "preflight fails when a service_role key appears in a >64 KiB .env.local"
assert_contains "$out" "FAIL credentials" "reports credential failure for large .env.local"

# Non-git directory prints failure message to terminal
DIR_NOT_GIT="$TMP/not-a-git-dir"
HOME_NONGIT="$TMP/home-nongit"
mkdir -p "$DIR_NOT_GIT" "$HOME_NONGIT"
rc=0
out=$(HOME="$HOME_NONGIT" bash "$SCRIPT" preflight "$DIR_NOT_GIT" 2>&1) || rc=$?
assert_eq "$rc" "1" "preflight fails on a directory outside Git"
assert_contains "$out" "FAIL repo: not a Git repository" "prints non-git failure to terminal"
assert_contains "$out" "Point to a checked-out Git repository." "prints remediation detail to terminal"

# Renamed tracked database file fails git-clean check
REPO_RENAME="$TMP/repo-rename"
HOME_RENAME="$TMP/home-rename"
mkdir -p "$HOME_RENAME"
make_repo "$REPO_RENAME"
printf 'db' > "$REPO_RENAME/a.db"
git -C "$REPO_RENAME" add -f a.db
git -C "$REPO_RENAME" commit -q -m "add db"
git -C "$REPO_RENAME" mv a.db a.txt
rc=0
out=$(HOME="$HOME_RENAME" bash "$SCRIPT" preflight "$REPO_RENAME" 2>&1) || rc=$?
assert_eq "$rc" "1" "preflight catches renamed tracked database file via porcelain -z"
assert_contains "$out" "FAIL git-clean" "reports git-clean failure for renamed database file"

# Corrupt git index fails closed in preflight, check-hosted, and check-sqlite
REPO_CORRUPT="$TMP/repo-corrupt"
HOME_CORRUPT="$TMP/home-corrupt"
mkdir -p "$HOME_CORRUPT"
make_repo "$REPO_CORRUPT"
printf 'not-a-valid-index' > "$REPO_CORRUPT/.git/index"
rc=0
out=$(HOME="$HOME_CORRUPT" bash "$SCRIPT" preflight "$REPO_CORRUPT" 2>&1) || rc=$?
assert_eq "$rc" "1" "preflight fails closed when git grep errors on corrupt index"
assert_contains "$out" "FAIL credentials: unable to inspect tracked repository files" "reports git grep error in preflight"

HOME_CORRUPT_HOSTED="$TMP/home-corrupt-hosted"
mkdir -p "$HOME_CORRUPT_HOSTED"
rc=0
out=$(HOME="$HOME_CORRUPT_HOSTED" TABA8_OFFLINE_PROBE="$ONLINE_PROBE" bash "$SCRIPT" check-hosted "$REPO_CORRUPT" <<< $'y\n' 2>&1) || rc=$?
assert_eq "$rc" "1" "check-hosted fails closed when git grep errors on corrupt index"
assert_contains "$out" "FAIL credentials: unable to inspect tracked repository files" "reports git grep error in check-hosted"

HOME_CORRUPT_SQLITE="$TMP/home-corrupt-sqlite"
mkdir -p "$HOME_CORRUPT_SQLITE"
rc=0
out=$(HOME="$HOME_CORRUPT_SQLITE" TABA8_OFFLINE_PROBE="$OFFLINE_PROBE" bash "$SCRIPT" check-sqlite "$REPO_CORRUPT" "$FIXTURE_URL" <<< $'y\n' 2>&1) || rc=$?
assert_eq "$rc" "1" "check-sqlite fails closed when git status errors on corrupt index"
assert_contains "$out" "FAIL git-clean: unable to inspect Git status" "reports git status error in check-sqlite"

# Unreadable .env.local fails closed in check_credentials
if (( $(id -u) != 0 )); then
  REPO_UNREADABLE_ENV="$TMP/repo-unreadable-env"
  HOME_UNREADABLE_ENV="$TMP/home-unreadable-env"
  mkdir -p "$HOME_UNREADABLE_ENV"
  make_repo "$REPO_UNREADABLE_ENV"
  chmod 000 "$REPO_UNREADABLE_ENV/.env.local"
  rc=0
  out=$(HOME="$HOME_UNREADABLE_ENV" bash "$SCRIPT" preflight "$REPO_UNREADABLE_ENV" 2>&1) || rc=$?
  chmod 644 "$REPO_UNREADABLE_ENV/.env.local"
  assert_eq "$rc" "1" "preflight fails closed when .env.local is unreadable"
  assert_contains "$out" "FAIL credentials: unable to inspect local env file" "reports unreadable env file error"

  REPO_UNREADABLE_DIR="$TMP/repo-unreadable-dir"
  HOME_UNREADABLE_DIR="$TMP/home-unreadable-dir"
  mkdir -p "$HOME_UNREADABLE_DIR"
  make_repo "$REPO_UNREADABLE_DIR"
  mkdir -p "$REPO_UNREADABLE_DIR/locked"
  chmod 000 "$REPO_UNREADABLE_DIR/locked"
  rc=0
  out=$(HOME="$HOME_UNREADABLE_DIR" bash "$SCRIPT" preflight "$REPO_UNREADABLE_DIR" 2>&1) || rc=$?
  chmod 755 "$REPO_UNREADABLE_DIR/locked"
  assert_eq "$rc" "1" "preflight fails closed when env scan cannot traverse a directory"
  assert_contains "$out" "FAIL credentials: unable to scan local env files" "reports env scan error"
fi

# Commented credential in a tracked file is allowed even with git grep display config enabled
REPO_GREP_CFG="$TMP/repo-grep-cfg"
HOME_GREP_CFG="$TMP/home-grep-cfg"
mkdir -p "$HOME_GREP_CFG"
make_repo "$REPO_GREP_CFG"
printf '# SUPABASE_SERVICE_ROLE_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.commented\n' > "$REPO_GREP_CFG/notes.txt"
git -C "$REPO_GREP_CFG" add notes.txt
git -C "$REPO_GREP_CFG" commit -q -m "add commented example"
git -C "$REPO_GREP_CFG" config grep.lineNumber true
git -C "$REPO_GREP_CFG" config grep.column true
git -C "$REPO_GREP_CFG" config color.grep always
git -C "$REPO_GREP_CFG" config color.ui always
rc=0
out=$(HOME="$HOME_GREP_CFG" bash "$SCRIPT" preflight "$REPO_GREP_CFG" 2>&1) || rc=$?
assert_eq "$rc" "0" "preflight allows commented credential in tracked file with git grep display config enabled"
assert_contains "$out" "PASS credentials" "records credentials PASS with git grep display config enabled"

printf 'check-hosted (online)\n'
HOME_HOSTED="$TMP/home-hosted"
mkdir -p "$HOME_HOSTED"
rc=0
out=$(HOME="$HOME_HOSTED" TABA8_OFFLINE_PROBE="$OFFLINE_PROBE" bash "$SCRIPT" check-hosted "$REPO_OK" <<< $'y\n' 2>&1) || rc=$?
assert_eq "$rc" "1" "check-hosted fails while offline"

rc=0
out=$(HOME="$HOME_HOSTED" TABA8_OFFLINE_PROBE="$ONLINE_PROBE" bash "$SCRIPT" check-hosted "$REPO_OK" <<< $'y\n' 2>&1) || rc=$?
assert_eq "$rc" "0" "check-hosted passes online when hosted dev read is confirmed"
results=$(cat "$HOME_HOSTED/taba8-issue-8-results.md")
assert_contains "$results" "## hosted-online: PASS" "records hosted-online PASS"
assert_contains "$results" "PASS hosted: screen displayed hosted development data with active-source indicator" "records hosted confirmation"

printf 'check-sqlite (offline)\n'
HOME_SQLITE="$TMP/home-sqlite"
mkdir -p "$HOME_SQLITE"
rc=0
out=$(HOME="$HOME_SQLITE" TABA8_OFFLINE_PROBE="$ONLINE_PROBE" bash "$SCRIPT" check-sqlite "$REPO_OK" "$FIXTURE_URL" <<< $'y\n' 2>&1) || rc=$?
assert_eq "$rc" "1" "check-sqlite refuses when the device is still online"
assert_contains "$out" "FAIL offline" "reports online refusal"

rc=0
out=$(HOME="$HOME_SQLITE" TABA8_OFFLINE_PROBE="$OFFLINE_PROBE" bash "$SCRIPT" check-sqlite "$REPO_OK" "$EMPTY_URL" <<< $'y\n' 2>&1) || rc=$?
assert_eq "$rc" "1" "check-sqlite rejects empty JSON object fixtures"
assert_contains "$out" "FAIL sqlite" "reports empty fixture failure"

touch "$REPO_OK/sample.sqlite" "$REPO_OK/sample.sqlite-wal" "$REPO_OK/sample.sqlite-shm"
rc=0
out=$(HOME="$HOME_SQLITE" TABA8_OFFLINE_PROBE="$OFFLINE_PROBE" bash "$SCRIPT" check-sqlite "$REPO_OK" "$FIXTURE_URL" <<< $'y\n' 2>&1) || rc=$?
assert_eq "$rc" "0" "check-sqlite passes offline when endpoint returns non-empty JSON and screen is confirmed"
results=$(cat "$HOME_SQLITE/taba8-issue-8-results.md")
assert_contains "$results" "## sqlite-offline: PASS" "records sqlite-offline PASS"
assert_contains "$results" "PASS offline: no network before or after fixture read" "records offline PASS"
assert_contains "$results" "PASS sqlite: local endpoint returned non-empty JSON fixture" "records fixture PASS"
assert_contains "$results" "PASS sqlite-ui: screen displayed distinguishable synthetic fixture with active-source indicator" "records sqlite UI confirmation"
assert_contains "$results" "PASS git-clean: no untracked SQLite or journal files" "records git-clean PASS"
assert_not_contains "$results" "$FIXTURE_URL" "does not leak local URL or port in results"

rc=0
out=$(HOME="$HOME_SQLITE" TABA8_OFFLINE_PROBE="$OFFLINE_PROBE" bash "$SCRIPT" check-sqlite "$REPO_OK" "https://example.com/api" <<< $'y\n' 2>&1) || rc=$?
assert_eq "$rc" "2" "check-sqlite rejects non-loopback URLs"

printf 'check-reconnect (online)\n'
HOME_RECONNECT="$TMP/home-reconnect"
mkdir -p "$HOME_RECONNECT"
rc=0
out=$(HOME="$HOME_RECONNECT" TABA8_OFFLINE_PROBE="$OFFLINE_PROBE" bash "$SCRIPT" check-reconnect "$REPO_OK" "$FIXTURE_URL" <<< $'y\ny\n' 2>&1) || rc=$?
assert_eq "$rc" "1" "check-reconnect fails while still offline"

rc=0
out=$(HOME="$HOME_RECONNECT" TABA8_OFFLINE_PROBE="$ONLINE_PROBE" bash "$SCRIPT" check-reconnect "$REPO_OK" "$FIXTURE_URL" <<< $'y\nn\n' 2>&1) || rc=$?
assert_eq "$rc" "1" "check-reconnect fails when hosted restoration is not confirmed"

rc=0
out=$(HOME="$HOME_RECONNECT" TABA8_OFFLINE_PROBE="$ONLINE_PROBE" bash "$SCRIPT" check-reconnect "$REPO_OK" "$FIXTURE_URL" <<< $'y\ny\n' 2>&1) || rc=$?
assert_eq "$rc" "0" "check-reconnect passes when online and both checks are confirmed"
results=$(cat "$HOME_RECONNECT/taba8-issue-8-results.md")
assert_contains "$results" "## reconnect: PASS" "records reconnect PASS"
assert_contains "$results" "PASS online: network reconnected" "records online PASS"
assert_contains "$results" "PASS persist: SQLite selection persisted on reconnect with no upload" "records persistence PASS"
assert_contains "$results" "PASS switch-back: explicit switch to Hosted restored original dev data" "records switch-back PASS"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
