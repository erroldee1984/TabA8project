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
cd "$TMP" || exit 1  # run outside any git repository, like Termux's home
STUBS="$TMP/stubs"; mkdir -p "$STUBS"
export STUB_GUEST_HOME="$TMP/empty-guest"; mkdir -p "$STUB_GUEST_HOME"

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
    if [[ "$*" == *"cat > /usr/local/bin/taba8-nextjs"* ]]; then cat > "$STUB_NEXTJS_COPIED"; exit 0; fi
    if [[ "$*" == *"cat > /usr/local/bin/taba8-agy"* ]]; then cat > "$STUB_AGY_COPIED"; exit 0; fi
    if [[ "$*" == *"cat > /usr/local/bin/taba8-handoff"* ]]; then cat > "$STUB_HANDOFF_COPIED"; exit 0; fi
    if [[ "$*" == *"cat > /usr/local/bin/taba8-datasource"* ]]; then cat > "$STUB_DATASOURCE_COPIED"; exit 0; fi
    if [[ "$*" == *"handoff-*.credentials"* ]]; then HOME="$STUB_GUEST_HOME" exec "${@:6}"; fi
    if [[ "$*" == *"taba8-check tools"* ]]; then [[ "${STUB_FAIL:-}" == tools ]] && { echo "  FAIL node: v20.0.0"; exit 1; }; echo "  PASS node: v24.0.0"; exit 0; fi
    if [[ "$*" == *"apt-get"* ]]; then [[ "${STUB_FAIL:-}" == apt ]] && exit 100; exit 0; fi
    if [[ "$*" == *"git bundle"* ]]; then
      [[ "${STUB_BUNDLE:-good}" == missing ]] && exit 1
      [[ "${STUB_BUNDLE:-good}" == bad ]] && { echo "proot warning: banner"; exit 0; }
      r=$(mktemp -d); git -C "$r" init -q; git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x
      git -C "$r" bundle create - --all 2>/dev/null; rm -rf "$r"; exit 0
    fi
    exit 0 ;;
esac'

# run NAME ARGS...: run setup in a fresh fake Termux.
run() {
  local name="$1"; shift
  D="$TMP/$name"; mkdir -p "$D/home" "$D/usr/bin"
  env PATH="$STUBS:$PATH" HOME="$D/home" PREFIX="$D/usr" \
    TERMUX_APK_RELEASE="${RELEASE-F_DROID}" STUB_LOG="$D/log" \
    STUB_COPIED="$D/copied" STUB_NEXTJS_COPIED="$D/nextjs-copied" STUB_AGY_COPIED="$D/agy-copied" \
    STUB_HANDOFF_COPIED="$D/handoff-copied" STUB_DATASOURCE_COPIED="$D/datasource-copied" \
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
eq  "copies the Next.js checker into the guest" "$(cmp -s "$D/nextjs-copied" "$ROOT/tablet/nextjs-sqlite-check.sh" && echo same)" "same"
eq  "copies the Antigravity trial checker into the guest" "$(cmp -s "$D/agy-copied" "$ROOT/tablet/antigravity-trial.sh" && echo same)" "same"
eq  "copies the Git handoff command into the guest" "$(cmp -s "$D/handoff-copied" "$ROOT/tablet/git-handoff.sh" && echo same)" "same"
eq  "copies the data-source checker into the guest" "$(cmp -s "$D/datasource-copied" "$ROOT/tablet/data-source-check.sh" && echo same)" "same"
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
has "includes curl in the fallback package hint" "$OUT" "pkg install git nano curl"
has "records the failure in results" "$(cat "$D/home/taba8-issue-3-results.md" 2>/dev/null)" "Failed step: install the Node 24 guest"
eq  "still installs the fallback checker" "$([[ -x "$D/usr/bin/taba8-check" ]] && echo yes)" "yes"

STUB_FAIL=tools run inst-tools install
eq  "fails when the guest tools check fails" "$RC" "1"
has "names the tools step" "$OUT" "Failed step: check the guest tools"

STUB_ARCH=x86_64 run inst-pre install
eq  "runs preflight before installing" "$RC" "1"
lacks "installs nothing after a failed preflight" "$LOG" "pkg install"

STUB_FAIL=pkg run inst-pkg install
eq  "fails when pkg fails" "$RC" "1"
eq  "has installed the fallback checker before pkg" "$([[ -x "$D/usr/bin/taba8-check" ]] && echo yes)" "yes"
has "names the package step" "$OUT" "Failed step: update Termux packages"
has "answers config-file prompts automatically" "$LOG" "pkg upgrade -y -o Dpkg::Options::=--force-confnew"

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
shopt -s nullglob
count() { echo "$#"; }
eq  "writes the archive" "$(count "$D"/home/storage/shared/Documents/taba8-backups/webdev-*.tar.gz)" "1"
eq  "writes a git bundle of the workspace" "$(count "$D"/home/storage/shared/Documents/taba8-backups/tab-a8-workspace-*.bundle)" "1"
has "prints the restore command" "$(cat "$D/out")" "proot-distro restore"
has "prints the repo restore command for a valid bundle" "$(cat "$D/out")" "Restore just the repo:"

mkdir -p "$TMP/bak2/home/storage/shared"; D="$TMP/bak2"
env PATH="$STUBS:$PATH" HOME="$D/home" PREFIX="$D/usr" TERMUX_APK_RELEASE=F_DROID \
  STUB_LOG="$D/log" STUB_INSTALLED=1 STUB_BUNDLE=bad bash "$SETUP" backup > "$D/out" 2>&1; RC=$?
eq  "still archives when the bundle is bad" "$RC" "0"
eq  "drops a bundle that fails verification" "$(count "$D"/home/storage/shared/Documents/taba8-backups/tab-a8-workspace-*.bundle)" "0"
has "warns about the bad bundle" "$(cat "$D/out")" "bundle failed verification"
lacks "omits repo restore command after dropping a bad bundle" "$(cat "$D/out")" "Restore just the repo:"

mkdir -p "$TMP/bak-norepo/home/storage/shared"; D="$TMP/bak-norepo"
env PATH="$STUBS:$PATH" HOME="$D/home" PREFIX="$D/usr" TERMUX_APK_RELEASE=F_DROID \
  STUB_LOG="$D/log" STUB_INSTALLED=1 STUB_BUNDLE=missing bash "$SETUP" backup > "$D/out" 2>&1; RC=$?
eq  "still archives when no workspace repo exists yet" "$RC" "0"
eq  "leaves no bundle when no workspace repo exists" "$(count "$D"/home/storage/shared/Documents/taba8-backups/tab-a8-workspace-*.bundle)" "0"
has "notes no workspace repository to bundle" "$(cat "$D/out")" "no workspace repository to bundle yet"
lacks "omits repo restore command when no bundle was written" "$(cat "$D/out")" "Restore just the repo:"

mkdir -p "$TMP/bak3/home/storage/shared"; D="$TMP/bak3"
env PATH="$STUBS:$PATH" HOME="$D/home" PREFIX="$D/usr" TERMUX_APK_RELEASE=F_DROID \
  STUB_LOG="$D/log" bash "$SETUP" backup > "$D/out" 2>&1; RC=$?
eq  "fails when no guest is installed" "$RC" "1"
has "says to run install first" "$(cat "$D/out")" "termux-setup.sh install"

mkdir -p "$TMP/bak-token/home/storage/shared" "$TMP/bak-token/guest/.config/taba8"; D="$TMP/bak-token"
echo secret > "$D/guest/.config/taba8/handoff-a--b.credentials"
STUB_GUEST_HOME="$D/guest" env PATH="$STUBS:$PATH" HOME="$D/home" PREFIX="$D/usr" TERMUX_APK_RELEASE=F_DROID \
  STUB_LOG="$D/log" STUB_INSTALLED=1 bash "$SETUP" backup > "$D/out" 2>&1; RC=$?
eq  "refuses to back up a saved access token" "$RC" "1"
has "says how to remove the token" "$(cat "$D/out")" "taba8-handoff forget"
lacks "archives nothing while a token is saved" "$(cat "$D/log")" "proot-distro backup"

echo "usage"
run use bogus
eq  "rejects unknown commands" "$RC" "2"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
