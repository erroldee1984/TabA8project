#!/usr/bin/env bash
# Issue #3 workspace check, run on the Tab A8.
# https://github.com/erroldee1984/TabA8project/issues/3
#
# termux-setup.sh installs this inside the Linux guest as `taba8-check`.
# Run it as the normal `node` user:
#
#   taba8-check tools              confirm Linux ARM64, Node 24, npm, Git, an editor, a writable home
#   taba8-check first-run          make a throwaway repo, edit it with Wi-Fi off, commit
#   taba8-check verify             after restarting the tablet: same commit, clean tree, same output
#   taba8-check first-run --fallback   same test in native Termux (Git + editor, no Node)
#
# Results are appended to ~/taba8-issue-3-results.md. They hold versions,
# PASS/FAIL lines and a commit hash from the throwaway repo: no accounts,
# addresses or device identifiers. Nothing here needs remote credentials.

set -euo pipefail

EXPECT_PLATFORM="${TABA8_EXPECT_PLATFORM:-linux}"
EXPECT_ARCH="${TABA8_EXPECT_ARCH:-arm64}"
NODE_MAJOR="${TABA8_NODE_MAJOR:-24}"
EDITOR_CMD="${TABA8_EDITOR:-nano}"
PROBE_URL="${TABA8_OFFLINE_PROBE:-https://github.com}"
PROBE_TIMEOUT="${TABA8_PROBE_TIMEOUT:-5}"
WORKSPACE="${TABA8_WORKSPACE:-$HOME/tab-a8-workspace}"
RESULTS="${TABA8_RESULTS:-$HOME/taba8-issue-3-results.md}"
STATE="${TABA8_STATE:-$HOME/.taba8-workspace-state}"
TRIES=3
SEED="Hello from the Tab A8"

case ":$PATH:" in
  *:/usr/local/bin:*) ;;
  *) export PATH="${PATH:+$PATH:}/usr/local/bin" ;;
esac

FAILED=0
LINES=()
pass() { LINES+=("PASS $1"); printf '  PASS %s\n' "$1"; }
flunk() { LINES+=("FAIL $1"); printf '  FAIL %s\n' "$1"; FAILED=1; }
ask() { printf '%s ' "$1"; local reply=""; read -r reply || true; printf '%s' "$reply" > "$ANSWER"; }

usage() {
  sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  printf 'Usage: taba8-check {tools|first-run [--fallback]|verify}\n'
}

# Mode decides which file is edited and how its output is read.
set_mode() {
  if [[ "$1" == fallback ]]; then
    MODE="native Termux fallback"; FILE="notes.txt"; RUN=(cat notes.txt)
  else
    MODE="linux workspace"; FILE="hello.js"; RUN=(node hello.js)
  fi
}

check_tools() {
  local fallback="$1" got
  if [[ "$fallback" != fallback ]]; then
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
    if command -v npm >/dev/null 2>&1; then
      if got=$(npm --version 2>/dev/null); then pass "npm: $got"
      else flunk "npm: failed to run"; fi
    else flunk "npm: not installed"; fi
  else
    if command -v curl >/dev/null 2>&1; then pass "network probe: curl"
    elif command -v node >/dev/null 2>&1; then pass "network probe: node"
    else flunk "network probe: need curl or node"; fi
  fi
  if command -v git >/dev/null 2>&1; then
    if got=$(git --version 2>/dev/null); then pass "git: $(awk '{print $3}' <<< "$got")"
    else flunk "git: failed to run"; fi
  else flunk "git: not installed"; fi
  if command -v "$EDITOR_CMD" >/dev/null 2>&1; then pass "editor: $(basename "$EDITOR_CMD")"
  else flunk "editor: $EDITOR_CMD not found"; fi
  if [[ -w "$HOME" ]]; then pass "home: writable"; else flunk "home: $HOME is not writable"; fi
  if [[ "$(id -u)" != 0 ]]; then pass "user: $(id -un)"
  else flunk "user: root (log in with --user node)"; fi
  case "$WORKSPACE" in
    "$HOME"/*) pass "workspace: inside home" ;;
    *) flunk "workspace: $WORKSPACE is outside $HOME" ;;
  esac
}

# online returns 0 when the probe URL answers, 1 when offline, 2 when the probe fails.
online() {
  local rc=0
  if command -v curl >/dev/null 2>&1; then
    # Any HTTP answer, even an error status, means the network is up.
    curl -sS --max-time "$PROBE_TIMEOUT" -o /dev/null "$PROBE_URL" 2>/dev/null || rc=$?
    case "$rc" in
      0) return 0 ;;
      5|6|7|28) return 1 ;;
      *) return 2 ;;
    esac
  elif command -v node >/dev/null 2>&1; then
    node -e 'const u=new URL(process.argv[1]);if((u.protocol!=="http:"&&u.protocol!=="https:")||u.username||u.password)process.exit(2);const t=Number(process.argv[2]);if(!(t>0))process.exit(2);fetch(u,{redirect:"manual",signal:AbortSignal.timeout(t*1000)}).then(()=>process.exit(0),()=>process.exit(3))' "$PROBE_URL" "$PROBE_TIMEOUT" 2>/dev/null || rc=$?
    case "$rc" in
      0) return 0 ;;
      3) return 1 ;;
      *) return 2 ;;
    esac
  fi
  return 2
}

record_results() {
  local title="$1" verdict=PASS line
  (( FAILED )) && verdict=FAIL
  {
    printf '\n## %s (%s): %s\n\n' "$title" "$MODE" "$verdict"
    printf -- '- Date: %s\n' "$(date '+%F %H:%M')"
    for line in "${LINES[@]}"; do printf -- '- %s\n' "$line"; done
  } >> "$RESULTS"
  printf '\n%s (%s): %s. Results appended to %s\n' "$title" "$MODE" "$verdict" "$RESULTS"
}

first_run() {
  local fallback="" i msg out rc
  case "${1:-}" in
    "") fallback="" ;;
    --fallback) fallback=fallback ;;
    *) usage >&2; exit 2 ;;
  esac
  if (( $# > 1 )); then usage >&2; exit 2; fi
  set_mode "$fallback"

  printf 'Checking tools\n'
  check_tools "$fallback"
  if (( FAILED )); then record_results first-run; return 1; fi

  if [[ -e "$WORKSPACE" ]]; then
    printf '%s already exists. Remove or rename it before running first-run again.\n' "$WORKSPACE" >&2
    return 1
  fi

  printf '\nCreating a throwaway repository in %s\n' "$WORKSPACE"
  mkdir -p "$WORKSPACE"
  cd "$WORKSPACE"
  git init -q -b main
  # A local-only identity: no account details end up in commits.
  git config user.name "Tab A8 workspace"
  git config user.email "workspace@tab-a8.invalid"
  if [[ "$fallback" == fallback ]]; then
    printf '%s\n' "$SEED" > "$FILE"
  else
    printf "console.log('%s')\n" "$SEED" > "$FILE"
  fi
  git add "$FILE"
  git commit -q -m "Add $FILE"
  pass "repo: created with one commit"

  printf '\n'
  for (( i = 1; i <= TRIES; i++ )); do
    ask "Turn off Wi-Fi and mobile data on the tablet, then press Enter."
    rc=0
    online || rc=$?
    if (( rc == 2 )); then
      flunk "offline: probe failed (check curl or node, probe URL and timeout)"
      record_results first-run
      return 1
    fi
    if (( rc != 0 )); then break; fi
    printf '  The network still answers.\n'
  done
  if (( i > TRIES )); then
    flunk "offline: network still online after $TRIES tries"
    record_results first-run
    return 1
  fi
  pass "offline: no network during the edit"

  for (( i = 1; i <= TRIES; i++ )); do
    ask "Type the new message you'll put in $FILE (without single quotes or backslashes):"
    msg=$(cat "$ANSWER")
    if [[ -n "$msg" && "$msg" != "$SEED" && "$msg" != *"'"* && "$msg" != *\\* ]]; then break; fi
    printf '  Use a message that differs from [%s], without single quotes or backslashes.\n' "$SEED"
  done
  if (( i > TRIES )); then
    flunk "edit: no usable message entered"
    record_results first-run
    return 1
  fi
  for (( i = 1; i <= TRIES; i++ )); do
    if [[ "$fallback" == fallback ]]; then
      printf 'Opening %s. Replace its line with your message, then save and exit.\n' "$FILE"
    else
      printf "Opening %s. Replace the text between the quotes with your message, then save and exit.\n" "$FILE"
    fi
    "$EDITOR_CMD" "$FILE" || true
    out=$("${RUN[@]}" 2>&1 || true)
    [[ "$out" == "$msg" ]] && break
    printf '  The output was [%s], which didn'"'"'t match [%s].\n' "$out" "$msg"
    (( i < TRIES )) && ask "Press Enter to edit again."
  done
  if (( i > TRIES )); then
    flunk "output: [$out] didn't match the edit [$msg]"
    record_results first-run
    return 1
  fi
  pass "output: $out"

  rc=0
  online || rc=$?
  if (( rc == 2 )); then
    flunk "offline: probe failed (check curl or node, probe URL and timeout)"
    record_results first-run
    return 1
  elif (( rc == 0 )); then
    flunk "offline: network came back before the commit"
    record_results first-run
    return 1
  fi
  git commit -q -am "Edit $FILE offline on the tablet"
  if [[ -z "$(git status --porcelain)" ]]; then pass "commit: $(git rev-parse --short HEAD), tree clean"
  else flunk "commit: tree not clean after committing"; fi

  printf 'mode=%s\ncommit=%s\noutput=%s\n' "${fallback:-linux}" "$(git rev-parse HEAD)" "$out" > "$STATE"
  record_results first-run
  printf 'Turn Wi-Fi back on. Next: restart the tablet, log back in and run: taba8-check verify\n'
  (( ! FAILED ))
}

state_get() { grep "^$1=" "$STATE" 2>/dev/null | tail -n1 | cut -d= -f2- || true; }

verify() {
  local want got status
  if [[ ! -f "$STATE" ]]; then
    printf 'No saved workspace. Run taba8-check first-run first.\n' >&2
    return 1
  fi
  if [[ "$(state_get mode)" == fallback ]]; then set_mode fallback; else set_mode linux; fi
  if [[ ! -d "$WORKSPACE/.git" ]]; then
    flunk "repo: $WORKSPACE is missing"
    record_results verify
    return 1
  fi
  cd "$WORKSPACE"
  want=$(state_get commit)
  if got=$(git rev-parse HEAD 2>/dev/null); then
    if [[ "$got" == "$want" ]]; then pass "commit: ${got:0:7} unchanged"
    else flunk "commit: HEAD is ${got:0:7}, expected ${want:0:7}"; fi
  else
    flunk "commit: could not read HEAD"
  fi
  if status=$(git status --porcelain 2>/dev/null); then
    if [[ -z "$status" ]]; then pass "tree: clean"
    else flunk "tree: uncommitted changes"; fi
  else
    flunk "tree: could not read git status"
  fi
  want=$(state_get output); got=$("${RUN[@]}" 2>&1 || true)
  if [[ "$got" == "$want" ]]; then pass "output: $got"
  else flunk "output: [$got], expected [$want]"; fi
  record_results verify
  (( ! FAILED ))
}

ANSWER=$(mktemp)
trap 'rm -f "$ANSWER"' EXIT

case "${1:-}" in
  tools)
    (( $# == 1 )) || { usage >&2; exit 2; }
    set_mode linux
    check_tools ""
    (( ! FAILED ))
    ;;
  first-run) shift; first_run "$@" ;;
  verify)
    (( $# == 1 )) || { usage >&2; exit 2; }
    verify
    ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
