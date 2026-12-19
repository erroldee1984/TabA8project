#!/usr/bin/env bash
# shellcheck disable=SC2016 # stub bodies are single-quoted on purpose: they expand when the stub runs
# Tests for tablet/termux-setup.sh, using stub pkg, proot-distro, uname and df.
# Run: bash tests/termux-setup.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETUP="$ROOT/tablet/termux-setup.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1" "expected [$3] got [$2]"; fi; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in: ${2:0:400}"; fi; }
lacks(){ if [[ "$2" != *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] unexpectedly present"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
STUBS="$TMP/stubs"; mkdir -p "$STUBS"

stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$STUBS/$1"; chmod +x "$STUBS/$1"; }
stub uname 'echo "${STUB_ARCH:-aarch64}"'
stub df 'printf "Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/block/dm-5 50000000 10000000 %s 20%% /data\n" "${STUB_FREE_KB:-20000000}"'
stub pkg 'echo "pkg $*" >> "$STUB_LOG"; [[ "${STUB_FAIL:-}" == pkg ]] && exit 1; exit 0'
stub proot-distro '
echo "proot-distro $*" >> "$STUB_LOG"
case "$1" in
  list) [[ -n "${STUB_INSTALLED:-}" ]] && echo webdev; exit 0 ;;
  install) [[ "${STUB_FAIL:-}" == install ]] && { echo "Error: pull failed" >&2; exit 1; }; exit 0 ;;
  backup) out=""; while (( $# )); do [[ "$1" == -o ]] && out="$2"; shift; done; echo backup > "$out"; exit 0 ;;
  login)
    if [[ "$*" == *"cat > /usr/local/bin/taba8-check"* ]]; then cat > "$STUB_COPIED"; exit 0; fi
    if [[ "$*" == *"taba8-check tools"* ]]; then [[ "${STUB_FAIL:-}" == tools ]] && { echo "  FAIL node: v20.0.0"; exit 1; }; echo "  PASS node: v24.0.0"; exit 0; fi
    if [[ "$*" == *"apt-get"* ]]; then [[ "${STUB_FAIL:-}" == apt ]] && exit 100; exit 0; fi
    if [[ "$*" == *"git bundle"* ]]; then echo bundle; exit 0; fi
    exit 0 ;;
esac'

# run NAME ARGS...: run setup in a fresh fake Termux.
run() {
  local name="$1"; shift
  D="$TMP/$name"; mkdir -p "$D/home" "$D/usr/bin"
  env PATH="$STUBS:$PATH" HOME="$D/home" PREFIX="$D/usr" \
    TERMUX_APK_RELEASE="${RELEASE-F_DROID}" STUB_LOG="$D/log" STUB_COPIED="$D/copied" \
    bash "$SETUP" "$@" > "$D/out" 2>&1
  RC=$?; OUT=$(cat "$D/out"); LOG=$(cat "$D/log" 2>/dev/null || true)
}

echo "preflight"
run pre-ok preflight
eq  "passes on aarch64 F-Droid Termux with space" "$RC" "0"
has "reports the architecture" "$OUT" "PASS architecture: aarch64"
has "reports the source" "$OUT" "PASS Termux source: F_DROID"
has "reports free space" "$OUT" "PASS free space:"
lacks "installs nothing" "$LOG" "install"

STUB_ARCH=armv8l run pre-arch preflight
eq  "fails on another architecture" "$RC" "1"
has "names the architecture" "$OUT" "FAIL architecture: armv8l"

RELEASE=GOOGLE_PLAY run pre-play preflight
eq  "fails on a non-F-Droid Termux" "$RC" "1"
has "names the source" "$OUT" "FAIL Termux source: GOOGLE_PLAY"

RELEASE="" run pre-none preflight
eq  "fails outside Termux" "$RC" "1"

STUB_FREE_KB=1000000 run pre-space preflight
eq  "fails with under 4 GiB free" "$RC" "1"
has "names the space problem" "$OUT" "FAIL free space:"

echo "install"
run inst install
eq  "installs successfully" "$RC" "0"
has "installs Termux packages" "$LOG" "pkg install -y proot-distro git nano curl"
has "installs the Node 24 slim image" "$LOG" "proot-distro install node:24-bookworm-slim --name webdev"
has "prepares the guest as root" "$LOG" "apt-get install -y --no-install-recommends ca-certificates curl git nano less"
eq  "copies the checker into the guest" "$(cmp -s "$D/copied" "$ROOT/tablet/workspace-check.sh" && echo same)" "same"
eq  "installs the checker in Termux for fallback" "$(cmp -s "$D/usr/bin/taba8-check" "$ROOT/tablet/workspace-check.sh" && echo same)" "same"
has "writes a webdev launcher" "$(cat "$D/usr/bin/webdev" 2>/dev/null)" "proot-distro login webdev --user node"
eq  "makes the launcher executable" "$([[ -x "$D/usr/bin/webdev" ]] && echo yes)" "yes"
has "runs the tools check as the node user" "$LOG" "proot-distro login webdev --user node -- taba8-check tools"
has "prints the next step" "$OUT" "taba8-check first-run"

STUB_INSTALLED=1 run inst-again install
eq  "re-runs cleanly" "$RC" "0"
lacks "doesn't reinstall an existing guest" "$LOG" "proot-distro install"

STUB_FAIL=install run inst-fail install
eq  "fails when the image can't install" "$RC" "1"
has "names the failing step" "$OUT" "Failed step: install the Node 24 guest"
has "points to the fallback" "$OUT" "taba8-check first-run --fallback"
has "records the failure in results" "$(cat "$D/home/taba8-issue-3-results.md" 2>/dev/null)" "Failed step: install the Node 24 guest"
eq  "still installs the fallback checker" "$([[ -x "$D/usr/bin/taba8-check" ]] && echo yes)" "yes"

STUB_FAIL=tools run inst-tools install
eq  "fails when the guest tools check fails" "$RC" "1"
has "names the tools step" "$OUT" "Failed step: check the guest tools"

STUB_ARCH=x86_64 run inst-pre install
eq  "runs preflight before installing" "$RC" "1"
lacks "installs nothing after a failed preflight" "$LOG" "pkg install"

echo "backup"
run bak-nostorage backup
eq  "fails without shared storage" "$RC" "1"
has "says to run termux-setup-storage" "$OUT" "termux-setup-storage"

mkdir -p "$TMP/bak/home/storage/shared"
D="$TMP/bak"
env PATH="$STUBS:$PATH" HOME="$D/home" PREFIX="$D/usr" TERMUX_APK_RELEASE=F_DROID \
  STUB_LOG="$D/log" STUB_INSTALLED=1 bash "$SETUP" backup > "$D/out" 2>&1; RC=$?
eq  "backs up with shared storage" "$RC" "0"
has "archives the guest" "$(cat "$D/log")" "proot-distro backup webdev -o $D/home/storage/shared/Documents/taba8-backups/webdev-"
count() { shopt -s nullglob; local f=("$@"); echo "${#f[@]}"; }
eq  "writes the archive" "$(count "$D"/home/storage/shared/Documents/taba8-backups/webdev-*.tar.gz)" "1"
eq  "writes a git bundle of the workspace" "$(count "$D"/home/storage/shared/Documents/taba8-backups/tab-a8-workspace-*.bundle)" "1"
has "prints the restore command" "$(cat "$D/out")" "proot-distro restore"

echo "usage"
run use bogus
eq  "rejects unknown commands" "$RC" "2"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
