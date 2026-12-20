#!/usr/bin/env bash
# Issue #6 Antigravity CLI trial, run on the Tab A8 inside the Linux guest.
# https://github.com/erroldee1984/TabA8project/issues/6
#
# termux-setup.sh installs this inside the Linux guest as `taba8-agy`.
# Run it as the normal `node` user in a throwaway directory before adding
# sensitive repositories (PRoot shares access to Termux files):
#
#   taba8-agy preflight         check tools and confirm no private data is in reach
#   taba8-agy install           download, inspect with less, run official installer, check --version
#   taba8-agy trial             run official interactive sign-in, reviewed hello.js edit, and node run
#   taba8-agy verify-baseline   confirm Node, Git and editor still work without the CLI
#
# Results are appended to ~/taba8-issue-6-results.md (redacted). A documented
# compatibility failure is a valid result. Avoid patched binaries and unofficial
# token helpers.

set -euo pipefail

EXPECT_PLATFORM="${TABA8_EXPECT_PLATFORM:-linux}"
EXPECT_ARCH="${TABA8_EXPECT_ARCH:-arm64}"
NODE_MAJOR="${TABA8_NODE_MAJOR:-24}"
EDITOR_CMD="${TABA8_EDITOR:-nano}"
PAGER_CMD="${TABA8_PAGER:-less}"
INSTALLER_URL="${TABA8_AGY_INSTALLER_URL:-https://antigravity.google/cli/install.sh}"
TRIAL_DIR="${TABA8_AGY_DIR:-$HOME/agy-check}"
AGY_BIN="${TABA8_AGY_BIN:-$HOME/.local/bin/agy}"
RESULTS="${TABA8_AGY_RESULTS:-$HOME/taba8-issue-6-results.md}"

case ":$PATH:" in
  *:/usr/local/bin:*) ;;
  *) export PATH="${PATH:+$PATH:}/usr/local/bin" ;;
esac

FAILED=0
RESULT_LINES=()
pass() { RESULT_LINES+=("PASS $1"); printf '  PASS %s\n' "$1"; }
flunk() { RESULT_LINES+=("FAIL $1"); printf '  FAIL %s\n' "$1"; FAILED=1; }
note_line() { RESULT_LINES+=("NOTE $1"); printf '  NOTE %s\n' "$1"; }
format_exit() {
  local rc="$1"
  if (( rc == 137 )); then
    printf 'exited 137 (SIGKILL / possible memory limit)'
  else
    printf 'exited %s' "$rc"
  fi
}
ask() { printf '%s ' "$1"; local reply=""; read -r reply || true; printf '%s' "$reply" > "$ANSWER"; }

usage() {
  sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  printf 'Usage: taba8-agy {preflight|install|trial|verify-baseline}\n'
}

redact_line() {
  local s="${1//$'\n'/ / }"
  printf '%s' "$s" | sed -E \
    -e 's#([Hh][Tt][Tt][Pp][Ss]?|[Ww][Ss][Ss]?)://[^[:space:]]*[^[:space:].,;)]#[redacted-url]#g' \
    -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[redacted-email]/g' \
    -e ':u' -e 's/(^|[^0-9A-Fa-f-])[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}([^0-9A-Fa-f-]|$)/\1[redacted-id]\2/g' -e 'tu' \
    -e 's/\[([0-9A-Fa-f]*:)+(([0-9]{1,3}\.){3}[0-9]{1,3}|[0-9A-Fa-f]+|:)\](:[0-9]+)?/[redacted-ip]/g' \
    -e ':m' -e 's/(^|[^0-9A-Fa-f:])(([0-9A-Fa-f]{1,4}:){1,7}:[0-9A-Fa-f:]*|::([0-9A-Fa-f:]*:)?|([0-9A-Fa-f]{1,4}:){3,7})([0-9]{1,3}\.){3}[0-9]{1,3}(:[0-9]+)?(%[A-Za-z0-9._-]+)?([^0-9A-Fa-f:]|$)/\1[redacted-ip]\9/g' -e 'tm' \
    -e ':v' -e 's/(^|[^0-9A-Fa-f:])(([0-9A-Fa-f]{1,4}:){1,7}:[0-9A-Fa-f:]*|::[0-9A-Fa-f:]+|([0-9A-Fa-f]{1,4}:){3,7}[0-9A-Fa-f]{1,4})(%[A-Za-z0-9._-]+)?([^0-9A-Fa-f:]|$)/\1[redacted-ip]\6/g' -e 'tv' \
    -e ':i' -e 's/(^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}(:[0-9]+)?([^0-9.]|\.[^A-Za-z0-9]|\.$|$)/\1[redacted-ip]\4/g' -e 'ti' \
    -e ':n' -e 's/(^|[^A-Za-z0-9.-])[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.([Ll][Oo][Cc][Aa][Ll]|[Ll][Aa][Nn]|[Hh][Oo][Mm][Ee]\.[Aa][Rr][Pp][Aa]|[Tt][Ss]\.[Nn][Ee][Tt]|[Ii][Nn][Tt][Ee][Rr][Nn][Aa][Ll])(:[0-9]+)?([^A-Za-z0-9.]|\.[^A-Za-z0-9]|\.$|$)/\1[redacted-host]\5/g' -e 'tn' \
    -e ':s' -e 's/(^|[^A-Za-z0-9])R[0-9][A-Z0-9]{9}([^A-Za-z0-9]|$)/\1[redacted-serial]\2/g' -e 'ts' \
    -e ':h' -e 's/(^|[^A-Za-z0-9])[A-Z0-9]{3,}(-[A-Z0-9]{3,})+([^A-Za-z0-9]|$)/\1[redacted-code]\3/g' -e 'th' \
    -e ':c' -e 's/(^|[^A-Za-z0-9.])[0-9]{6,}([^A-Za-z0-9.]|\.[^A-Za-z0-9]|\.$|$)/\1[redacted-code]\2/g' -e 'tc'
}

record_results() {
  local title="$1" verdict="${2:-}" line
  if [[ -z "$verdict" ]]; then
    if (( FAILED )); then verdict=FAIL; else verdict=PASS; fi
  fi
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
  else
    flunk "node: not installed"
  fi
  if command -v curl >/dev/null 2>&1; then pass "curl: available"
  else flunk "curl: not installed (apt-get install curl)"; fi
  if command -v git >/dev/null 2>&1; then
    if got=$(git --version 2>/dev/null); then pass "git: $(awk '{print $3}' <<< "$got")"
    else flunk "git: failed to run"; fi
  else
    flunk "git: not installed"
  fi
  if command -v "$EDITOR_CMD" >/dev/null 2>&1; then pass "editor: $(basename "$EDITOR_CMD")"
  else flunk "editor: $EDITOR_CMD not found"; fi
  if command -v "$PAGER_CMD" >/dev/null 2>&1; then pass "pager: $(basename "$PAGER_CMD")"
  else flunk "pager: $PAGER_CMD not found (apt-get install less)"; fi
  if [[ -w "$HOME" ]]; then pass "home: writable"; else flunk "home: $HOME is not writable"; fi
  if [[ "$(id -u)" != 0 ]]; then pass "user: $(id -un)"
  else flunk "user: root (log in with --user node)"; fi
  case "$TRIAL_DIR" in
    "$HOME"/*) pass "throwaway dir: inside home" ;;
    *) flunk "throwaway dir: $TRIAL_DIR is outside $HOME" ;;
  esac
}

cmd_preflight() {
  local reason
  printf 'Checking environment for the Antigravity CLI trial\n'
  check_env
  if (( FAILED )); then record_results preflight; return 1; fi

  printf '\nBefore continuing:\n'
  printf '  - Stop Next.js or other heavy processes to free memory.\n'
  printf '  - PRoot shares access to Termux files; keep sensitive repos and credentials out of reach.\n'
  ask "Are heavy processes stopped and sensitive material out of reach? [y/N]"
  if [[ "$(cat "$ANSWER")" =~ ^[Yy] ]]; then
    pass "isolation: throwaway environment confirmed"
    record_results preflight
    printf 'Next: taba8-agy install\n'
    return 0
  fi

  ask "Why can the trial not safely proceed? (redacted before saving):"
  reason=$(redact_line "$(cat "$ANSWER")")
  note_line "isolation: trial stopped safely (${reason:-sensitive material in reach})"
  record_results preflight STOPPED
  return 1
}

resolve_agy() {
  if [[ -x "$AGY_BIN" ]]; then
    printf '%s' "$AGY_BIN"
    return 0
  fi
  if command -v agy >/dev/null 2>&1; then
    command -v agy
    return 0
  fi
  return 1
}

cmd_install() {
  local rc=0 agy_path ver
  if [[ "$(id -u)" == 0 ]]; then
    flunk "user: root (run as normal node user, never root)"
    record_results install
    return 1
  fi
  if ! command -v curl >/dev/null 2>&1; then
    flunk "curl: not installed (apt-get install curl)"
    record_results install
    return 1
  fi
  if ! command -v "$PAGER_CMD" >/dev/null 2>&1; then
    flunk "pager: $PAGER_CMD not found (apt-get install less)"
    record_results install
    return 1
  fi
  if [[ -e "$TRIAL_DIR" ]]; then
    printf '%s already exists. Remove or rename it before running install again.\n' "$TRIAL_DIR" >&2
    return 1
  fi
  mkdir -p "$TRIAL_DIR"
  cd "$TRIAL_DIR"

  printf 'Downloading Google official installer to %s/install-agy.sh\n' "$TRIAL_DIR"
  curl -fsSL "$INSTALLER_URL" -o "$TRIAL_DIR/install-agy.sh" || rc=$?
  if (( rc != 0 )); then
    flunk "stage: download official installer (curl $(format_exit "$rc"))"
    record_results install
    return 1
  fi
  pass "download: official installer fetched"

  printf 'Opening install-agy.sh for inspection (exit %s with q).\n' "$(basename "$PAGER_CMD")"
  "$PAGER_CMD" "$TRIAL_DIR/install-agy.sh" || true
  ask "Did you inspect install-agy.sh and want to run it as $(id -un)? [y/N]"
  if ! [[ "$(cat "$ANSWER")" =~ ^[Yy] ]]; then
    flunk "stage: installer inspection declined by owner"
    record_results install STOPPED
    return 1
  fi
  pass "inspect: owner reviewed install-agy.sh"

  rc=0
  bash "$TRIAL_DIR/install-agy.sh" || rc=$?
  if (( rc != 0 )); then
    flunk "stage: run official installer ($(format_exit "$rc"))"
    note_line "Avoid patched binaries and unofficial token helpers; run taba8-agy verify-baseline."
    record_results install
    return 1
  fi
  pass "installer: completed"

  if ! agy_path=$(resolve_agy); then
    flunk "stage: locate agy binary (not found at $AGY_BIN or PATH)"
    record_results install
    return 1
  fi

  rc=0
  ver=$("$agy_path" --version 2>&1) || rc=$?
  if (( rc != 0 || ${#ver} == 0 )); then
    flunk "stage: agy --version ($(format_exit "$rc"))"
    record_results install
    return 1
  fi
  pass "version: $(redact_line "$ver")"
  note_line "A version check alone does not pass the test; run taba8-agy trial next."
  record_results install
  printf 'Next: taba8-agy trial\n'
}

cmd_trial() {
  local agy_path agy_rc=0 rc=0 stage_failed detail out
  if [[ "$(id -u)" == 0 ]]; then
    flunk "user: root (run as normal node user, never root)"
    record_results trial
    return 1
  fi
  if [[ ! -d "$TRIAL_DIR" ]]; then
    printf '%s does not exist. Run taba8-agy install first.\n' "$TRIAL_DIR" >&2
    return 1
  fi
  if ! agy_path=$(resolve_agy); then
    printf 'agy binary not found. Run taba8-agy install first.\n' >&2
    return 1
  fi

  cd "$TRIAL_DIR"
  cat <<'EOF'
Starting the official Antigravity CLI in the throwaway directory:
  1. Use ONLY the official interactive sign-in flow and require review of commands.
  2. Ask it to create a single hello.js that prints a greeting.
  3. Review the change, then exit the CLI.
  4. Stop on authentication, permission or stability issues (no patched binaries or unofficial token helpers).
EOF

  "$agy_path" || agy_rc=$?
  if (( agy_rc != 0 )); then
    printf '  NOTE cli: %s\n' "$(format_exit "$agy_rc")"
  fi

  ask "Did official sign-in, reviewed edit, and CLI exit succeed? [y/N]"
  if ! [[ "$(cat "$ANSWER")" =~ ^[Yy] ]]; then
    if (( agy_rc != 0 )); then
      RESULT_LINES+=("NOTE cli: $(format_exit "$agy_rc")")
    fi
    ask "Which stage failed? (e.g. startup, sign-in, permission review, edit, stability):"
    stage_failed=$(redact_line "$(cat "$ANSWER")")
    ask "Short failure note (URLs, emails, IPs and codes are redacted):"
    detail=$(redact_line "$(cat "$ANSWER")")
    note_line "failing stage: ${stage_failed:-unspecified}"
    [[ -n "$detail" ]] && note_line "detail: $detail"
    note_line "Documented compatibility failure is a valid result. Avoid patched binaries and unofficial token helpers; use remote T3 Code when the PC is online."
    record_results trial COMPATIBILITY_FAILURE
    printf 'Next: taba8-agy verify-baseline\n'
    return 0
  fi

  if (( agy_rc != 0 )); then
    flunk "cli: $(format_exit "$agy_rc")"
    record_results trial
    return 1
  fi

  if [[ ! -s "$TRIAL_DIR/hello.js" ]]; then
    flunk "edit: hello.js was not created in $TRIAL_DIR (a version check alone does not pass)"
    record_results trial
    return 1
  fi
  printf '\n--- %s/hello.js ---\n' "$TRIAL_DIR"
  cat "$TRIAL_DIR/hello.js"
  printf '\n---\n'
  ask "Did you review hello.js and want to run it with Node? [y/N]"
  if ! [[ "$(cat "$ANSWER")" =~ ^[Yy] ]]; then
    flunk "review: owner declined running hello.js"
    record_results trial
    return 1
  fi
  pass "review: hello.js inspected"

  rc=0
  out=$(node "$TRIAL_DIR/hello.js" 2>&1) || rc=$?
  if (( rc != 0 || ${#out} == 0 )); then
    flunk "run: node hello.js failed ($(format_exit "$rc"))"
    record_results trial
    return 1
  fi
  pass "run: $(redact_line "$out")"
  record_results trial
  printf 'Next: taba8-agy verify-baseline\n'
}

cmd_verify_baseline() {
  local got scratch
  printf 'Verifying normal editing, Git and Node work without the CLI\n'
  if got=$(node -e 'process.stdout.write("node-ok")' 2>/dev/null) && [[ "$got" == "node-ok" ]]; then
    pass "node: works without CLI"
  else
    flunk "node: failed without CLI"
  fi

  scratch="$TMP_DIR/git-baseline"
  mkdir -p "$scratch"
  if git init -q -b main "$scratch" &&
     git -C "$scratch" config user.name "Tab A8 baseline" &&
     git -C "$scratch" config user.email "baseline@tab-a8.invalid" &&
     printf 'ok\n' > "$scratch/check.txt" &&
     git -C "$scratch" add check.txt &&
     git -C "$scratch" commit -q -m "Baseline check" &&
     [[ -z "$(git -C "$scratch" status --porcelain)" ]]; then
    pass "git: commit works without CLI"
  else
    flunk "git: failed without CLI"
  fi
  rm -rf "$scratch"

  if command -v "$EDITOR_CMD" >/dev/null 2>&1 && "$EDITOR_CMD" --version >/dev/null 2>&1; then
    pass "editor: $(basename "$EDITOR_CMD") runs without CLI"
  else
    flunk "editor: $EDITOR_CMD failed to run"
  fi

  note_line "Remote alternative when PC is online: T3 Code (verified in docs/test-notes/issue-2.md). Antigravity CLI remains optional for real project work."
  record_results verify-baseline
  if (( ! FAILED )); then
    printf 'Copy %s into docs/test-notes/issue-6.md.\n' "$RESULTS"
  fi
  (( ! FAILED ))
}

TMP_DIR=$(mktemp -d)
ANSWER="$TMP_DIR/answer"
trap 'rm -rf "$TMP_DIR"' EXIT

case "${1:-}" in
  preflight)
    (( $# == 1 )) || { usage >&2; exit 2; }
    cmd_preflight ;;
  install)
    (( $# == 1 )) || { usage >&2; exit 2; }
    cmd_install ;;
  trial)
    (( $# == 1 )) || { usage >&2; exit 2; }
    cmd_trial ;;
  verify-baseline)
    (( $# == 1 )) || { usage >&2; exit 2; }
    cmd_verify_baseline ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
