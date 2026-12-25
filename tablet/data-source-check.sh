#!/usr/bin/env bash
# Issue #8: verify switching between hosted dev data and offline SQLite fixtures.
# https://github.com/erroldee1984/TabA8project/issues/8
#
# termux-setup.sh installs this inside the Linux guest as `taba8-datasource`.
# On the tablet (as the normal `node` user):
#
#   taba8-datasource preflight DIR
#                     verify SQLite + journal files are gitignored and no privileged
#                     credentials are exposed in tracked files or local .env files
#   taba8-datasource check-hosted DIR
#                     while online, verify credentials and confirm the screen reads
#                     hosted dev data with a visible active-source indicator
#   taba8-datasource check-sqlite DIR URL
#                     while offline, verify the local loopback SQLite endpoint returns
#                     a non-empty JSON fixture, confirm the screen shows it, and verify
#                     Git stays clean of database and journal files
#   taba8-datasource check-reconnect DIR URL
#                     once back online, verify the local endpoint, confirm SQLite
#                     persisted without uploading, and confirm explicit switch back
#
# Results go to ~/taba8-issue-8-results.md without repository, URL, key or file names.

set -euo pipefail

PROBE_URL="${TABA8_OFFLINE_PROBE:-https://github.com}"
PROBE_TIMEOUT="${TABA8_PROBE_TIMEOUT:-5}"
RESULTS="$HOME/taba8-issue-8-results.md"

STEP=""
RESULT_LINES=()
pass() { RESULT_LINES+=("PASS $1"); printf '  PASS %s\n' "$1"; }
say()  { printf '\n▸ %s\n' "$1"; }

usage() { sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
bad_usage() { printf '%s\n\n' "$1" >&2; usage >&2; exit 2; }

record() {
  local line
  {
    printf '\n## %s: %s\n\n- Date: %s\n' "$STEP" "$1" "$(date '+%F %H:%M')"
    for line in "${RESULT_LINES[@]}"; do printf -- '- %s\n' "$line"; done
  } >> "$RESULTS"
  printf '\n%s: %s. Results appended to %s\n' "$STEP" "$1" "$RESULTS"
}

# die PUBLIC [DETAIL]: PUBLIC goes into the redacted results file; DETAIL is screen-only.
die() {
  RESULT_LINES+=("FAIL $1"); printf '  FAIL %s\n' "$1"
  if [[ -n "${2:-}" ]]; then printf '       %s\n' "$2"; fi
  record FAIL
  exit 1
}

# online returns 0 when the probe answers, 1 when offline, 2 when the probe can't tell.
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
is_offline() { local rc=0; online || rc=$?; (( rc == 1 )); }

REPO_ROOT=""
repo_root() {
  local dir="${1:-}"
  [[ -n "$dir" && -d "$dir" ]] || bad_usage "Give a project directory"
  REPO_ROOT=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) ||
    die "repo: not a Git repository" "Point to a checked-out Git repository."
}

require_loopback_url() {
  local url="${1:-}"
  [[ "$url" =~ ^http://(127\.0\.0\.1|localhost)(:[0-9]+)?(/.*)?$ ]] ||
    bad_usage "URL must be a local loopback URL (http://127.0.0.1:... or http://localhost:...)"
}

check_gitignore_sqlite() {
  local root="$1" sample
  for sample in sample.sqlite sample.sqlite-wal sample.sqlite-shm sample.sqlite-journal; do
    git -C "$root" check-ignore -q --no-index "$sample" 2>/dev/null ||
      die "gitignore: SQLite database or journal files are not ignored" "Add *.sqlite, *.sqlite-wal, *.sqlite-shm, and *.sqlite-journal to .gitignore."
  done
  pass "gitignore: SQLite database and journal files ignored"
}

check_git_clean_sqlite() {
  local root="$1" status_file entry path old_path found=0
  local sqlite_re='\.(sqlite|sqlite-wal|sqlite-shm|sqlite-journal|db|db-wal|db-shm|db-journal)$'
  status_file=$(mktemp) ||
    die "git-clean: unable to inspect Git status" "Check temporary directory permissions and disk space."
  if ! git -C "$root" status --porcelain -uall -z >"$status_file" 2>/dev/null; then
    rm -f "$status_file"
    die "git-clean: unable to inspect Git status" "Ensure the repository index and working tree are readable."
  fi
  while IFS= read -r -d '' entry; do
    path="${entry:3}"
    if [[ "$path" =~ $sqlite_re ]]; then
      found=1
      break
    fi
    if [[ "${entry:0:1}" == [RC] ]]; then
      old_path=""
      IFS= read -r -d '' old_path || true
      if [[ "$old_path" =~ $sqlite_re ]]; then
        found=1
        break
      fi
    fi
  done < "$status_file"
  rm -f "$status_file"
  (( ! found )) ||
    die "git-clean: untracked or modified SQLite/journal files in Git status" "Exclude local database and journal files in .gitignore before continuing."
  pass "git-clean: no untracked SQLite or journal files"
}

# Shared credential pattern: non-empty privileged server-side keys, browser-exposed secrets,
# or MongoDB URIs with embedded passwords. Comment lines (# ...) are stripped before matching.
CREDENTIAL_PATTERN='(SUPABASE_SERVICE_ROLE_KEY[[:space:]]*=[[:space:]]*[^[:space:]#]+|sb_secret_[A-Za-z0-9_]+|(VITE|NEXT_PUBLIC)_[A-Z0-9_]*(SERVICE_ROLE|SECRET|MONGODB_URI)[A-Z0-9_]*[[:space:]]*=[[:space:]]*[^[:space:]#]+|mongodb(\+srv)?://[^[:space:]/]+:[^[:space:]@]+@)'

check_credentials() {
  local root="$1" found="" f env_list grep_file grep_rc filter_rc ps=()
  env_list=$(mktemp) ||
    die "credentials: unable to scan local env files" "Check temporary directory permissions and disk space."
  if ! find "$root" \( -name node_modules -o -name .git -o -name dist -o -name .next \) -prune -o -type f -name '.env*' -print0 >"$env_list" 2>/dev/null; then
    rm -f "$env_list"
    die "credentials: unable to scan local env files" "Ensure project directories are readable by the current user."
  fi
  while IFS= read -r -d '' f; do
    case "$(basename "$f")" in
      *.example|*.sample|*.template) continue ;;
    esac
    if grep -Ev '^[[:space:]]*#' "$f" 2>/dev/null | grep -E "$CREDENTIAL_PATTERN" >/dev/null; then
      found="$f"
      break
    else
      ps=("${PIPESTATUS[@]}")
      if (( ps[0] > 1 || ps[1] > 1 )); then
        rm -f "$env_list"
        die "credentials: unable to inspect local env file" "Ensure local .env files are readable by the current user."
      fi
    fi
  done < "$env_list"
  rm -f "$env_list"

  if [[ -n "$found" ]]; then
    die "credentials: privileged credential detected in local env file" "Keep service_role keys, secret keys, and database passwords off the tablet and out of browser env vars."
  fi

  grep_file=$(mktemp) ||
    die "credentials: unable to inspect tracked repository files" "Check temporary directory permissions and disk space."
  grep_rc=0
  git -C "$root" grep --no-line-number --no-column --no-color -E "$CREDENTIAL_PATTERN" -- ':!*.test.*' ':!*.example' ':!*.sample' ':!*.template' >"$grep_file" 2>/dev/null || grep_rc=$?
  if (( grep_rc > 1 )); then
    rm -f "$grep_file"
    die "credentials: unable to inspect tracked repository files" "Ensure the repository index and tracked files are readable."
  fi
  if (( grep_rc == 0 )); then
    filter_rc=0
    grep -Ev '^[^:]+:[[:space:]]*#' "$grep_file" >/dev/null || filter_rc=$?
    if (( filter_rc == 0 )); then
      rm -f "$grep_file"
      die "credentials: privileged credential detected in tracked repository files" "Remove privileged credentials from version control immediately."
    fi
    if (( filter_rc > 1 )); then
      rm -f "$grep_file"
      die "credentials: unable to inspect tracked repository files" "Ensure temporary files are readable."
    fi
  fi
  rm -f "$grep_file"

  pass "credentials: no privileged keys in repo or local env"
}

fetch_sqlite_json() {
  local url="$1" body
  body=$(curl -fsS --max-time 5 "$url" 2>/dev/null) ||
    die "sqlite: local endpoint did not return HTTP 200" "Start the local dev server on the tablet and verify the SQLite fixture route."
  [[ -n "$body" ]] || die "sqlite: local endpoint returned an empty response"
  printf '%s' "$body" | node -e '
    const fs = require("node:fs");
    const raw = fs.readFileSync(0, "utf8");
    const data = JSON.parse(raw);
    if (!data || typeof data !== "object" || Array.isArray(data) || Object.keys(data).length === 0) process.exit(1);
  ' >/dev/null 2>&1 || die "sqlite: local endpoint did not return a non-empty JSON object"
  pass "sqlite: local endpoint returned non-empty JSON fixture"
}

cmd_preflight() {
  STEP=preflight
  (( $# == 1 )) || bad_usage "Usage: taba8-datasource preflight DIR"
  repo_root "$1"
  say "Checking SQLite ignore rules and credential boundaries"
  check_gitignore_sqlite "$REPO_ROOT"
  check_credentials "$REPO_ROOT"
  check_git_clean_sqlite "$REPO_ROOT"
  record PASS
}

cmd_check_hosted() {
  STEP=hosted-online
  (( $# == 1 )) || bad_usage "Usage: taba8-datasource check-hosted DIR"
  local reply=""
  repo_root "$1"
  say "Verifying hosted development data read (online)"
  online || die "online: network is offline" "Connect Wi-Fi before running check-hosted."
  pass "online: network connected"
  check_credentials "$REPO_ROOT"
  printf '\nDoes the screen show the Hosted dev source indicator and return hosted development data? [y/N] '
  read -r reply || true
  [[ "$reply" =~ ^[Yy] ]] || die "hosted: screen did not confirm hosted development read"
  pass "hosted: screen displayed hosted development data with active-source indicator"
  record PASS
}

cmd_check_sqlite() {
  STEP=sqlite-offline
  (( $# == 2 )) || bad_usage "Usage: taba8-datasource check-sqlite DIR URL"
  local url reply=""
  repo_root "$1"
  url="$2"
  require_loopback_url "$url"
  say "Verifying offline synthetic SQLite fixture read"
  is_offline || die "offline: network is still reachable" "Turn off Wi-Fi on the tablet before running check-sqlite."
  fetch_sqlite_json "$url"
  printf '\nDoes the screen show the local SQLite indicator and a distinguishable synthetic fixture? [y/N] '
  read -r reply || true
  [[ "$reply" =~ ^[Yy] ]] || die "sqlite-ui: screen did not confirm distinguishable synthetic fixture"
  pass "sqlite-ui: screen displayed distinguishable synthetic fixture with active-source indicator"
  is_offline || die "offline: network came back during the check" "Keep Wi-Fi off until check-sqlite finishes."
  pass "offline: no network before or after fixture read"
  check_git_clean_sqlite "$REPO_ROOT"
  record PASS
}

cmd_check_reconnect() {
  STEP=reconnect
  (( $# == 2 )) || bad_usage "Usage: taba8-datasource check-reconnect DIR URL"
  local url reply1="" reply2=""
  repo_root "$1"
  url="$2"
  require_loopback_url "$url"
  say "Verifying reconnect persistence and explicit switch back to hosted dev data"
  online || die "online: network is still offline" "Turn Wi-Fi back on before running check-reconnect."
  pass "online: network reconnected"
  fetch_sqlite_json "$url"
  printf '\nAfter reconnecting Wi-Fi, did the screen keep SQLite selected without uploading test data? [y/N] '
  read -r reply1 || true
  [[ "$reply1" =~ ^[Yy] ]] || die "persist: local SQLite selection did not persist cleanly on reconnect"
  pass "persist: SQLite selection persisted on reconnect with no upload"
  printf 'After switching back explicitly to Hosted, did the screen show the original hosted dev data? [y/N] '
  read -r reply2 || true
  [[ "$reply2" =~ ^[Yy] ]] || die "switch-back: explicit switch to Hosted did not restore original dev data"
  pass "switch-back: explicit switch to Hosted restored original dev data"
  check_git_clean_sqlite "$REPO_ROOT"
  record PASS
}

main() {
  local cmd="${1:-}"
  (( $# )) && shift
  case "$cmd" in
    preflight) cmd_preflight "$@" ;;
    check-hosted) cmd_check_hosted "$@" ;;
    check-sqlite) cmd_check_sqlite "$@" ;;
    check-reconnect) cmd_check_reconnect "$@" ;;
    -h|--help) usage ;;
    *) usage >&2; exit 2 ;;
  esac
}
main "$@"
