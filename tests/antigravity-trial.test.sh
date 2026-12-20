#!/usr/bin/env bash
# Tests for tablet/antigravity-trial.sh. Run: bash tests/antigravity-trial.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/tablet/antigravity-trial.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1" "expected [$3] got [$2]"; fi; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in: ${2:0:400}"; fi; }
lacks(){ if [[ "$2" != *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] leaked into output"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
HOST_PLATFORM=$(node -p 'process.platform')
HOST_ARCH=$(node -p 'process.arch')
HOST_MAJOR=$(node -p 'process.versions.node.split(".")[0]')

STUBS="$TMP/stubs"; mkdir -p "$STUBS"

# Fake curl that serves a harmless local installer script (or fails on demand).
cat > "$STUBS/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "${FAKE_CURL_FAIL:-}" == 1 ]] && { echo "curl: simulated download error" >&2; exit 22; }
out=""
while (( $# )); do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    *) shift ;;
  esac
done
cat > "$out" <<'INSTEOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "${FAKE_INSTALL_EXIT:-0}" != 0 ]] && exit "${FAKE_INSTALL_EXIT}"
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/agy" <<'AGYEOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--version" ]]; then
  [[ "${FAKE_VERSION_FAIL:-}" == 1 ]] && exit 1
  echo "antigravity-cli 1.2.3 (linux-arm64)"
  exit 0
fi
if [[ "${FAKE_AGY_MODE:-pass}" == "pass" ]]; then
  printf "console.log('Hello from Antigravity on Tab A8');\n" > hello.js
  exit 0
elif [[ "${FAKE_AGY_MODE:-}" == "nofile" ]]; then
  exit 0
elif [[ "${FAKE_AGY_MODE:-}" == "crash" ]]; then
  exit 137
fi
exit 1
AGYEOF
chmod +x "$HOME/.local/bin/agy"
INSTEOF
EOF
chmod +x "$STUBS/curl"

# Fake pager (less) that records inspection without blocking.
cat > "$STUBS/fake-pager" <<'EOF'
#!/usr/bin/env bash
[[ -f "$1" ]] && touch "$1.inspected"
EOF
chmod +x "$STUBS/fake-pager"

cat > "$STUBS/fake-editor" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == "--version" ]] && { echo "fake-editor 1.0"; exit 0; }
exit 0
EOF
chmod +x "$STUBS/fake-editor"

run_cmd() {
  local dir="$1"; shift
  env PATH="$STUBS:$PATH" HOME="$dir" \
    TABA8_EXPECT_PLATFORM="$HOST_PLATFORM" \
    TABA8_EXPECT_ARCH="$HOST_ARCH" \
    TABA8_NODE_MAJOR="$HOST_MAJOR" \
    TABA8_PAGER="$STUBS/fake-pager" \
    TABA8_EDITOR="$STUBS/fake-editor" \
    TABA8_AGY_INSTALLER_URL="https://installer.invalid/install.sh" \
    bash "$SCRIPT" "$@"
}

echo "preflight"
D1="$TMP/d1"; mkdir -p "$D1"
out=$(printf 'y\n' | run_cmd "$D1" preflight 2>&1); rc=$?
eq "preflight succeeds when safe" "$rc" "0"
has "checks platform" "$out" "PASS platform: $HOST_PLATFORM $HOST_ARCH"
has "checks node" "$out" "PASS node: v$HOST_MAJOR."
has "checks git" "$out" "PASS git:"
has "checks pager" "$out" "PASS pager: fake-pager"
has "records preflight pass" "$(cat "$D1/taba8-issue-6-results.md" 2>/dev/null)" "## preflight: PASS"

D_UNSAFE="$TMP/dunsafe"; mkdir -p "$D_UNSAFE"
out=$(printf 'n\nprivate keys present in Termux\n' | run_cmd "$D_UNSAFE" preflight 2>&1); rc=$?
eq "preflight stops cleanly when sensitive files are in reach" "$rc" "1"
has "records why trial cannot safely proceed" "$(cat "$D_UNSAFE/taba8-issue-6-results.md" 2>/dev/null)" "private keys present in Termux"
has "records safe stop as NOTE rather than FAIL" "$(cat "$D_UNSAFE/taba8-issue-6-results.md" 2>/dev/null)" "NOTE isolation: trial stopped safely"

echo "install"
out=$(env PATH="$STUBS:$PATH" HOME="$D1" TABA8_PAGER="no-such-pager-bin" TABA8_AGY_INSTALLER_URL="https://installer.invalid/install.sh" bash "$SCRIPT" install </dev/null 2>&1); rc=$?
eq "install fails cleanly when pager is missing" "$rc" "1"
has "names missing pager" "$out" "no-such-pager-bin"
eq "does not create throwaway dir when pager is missing" "$([[ ! -e "$D1/agy-check" ]] && echo clean)" "clean"
out=$(printf 'n\n' | run_cmd "$D1" install 2>&1); rc=$?
eq "install stops when user declines after inspection" "$rc" "1"
eq "inspected installer before prompting" "$([[ -f "$D1/agy-check/install-agy.sh.inspected" ]] && echo yes)" "yes"
has "records stopped install" "$(cat "$D1/taba8-issue-6-results.md")" "declined"
rm -rf "$D1/agy-check"

out=$(FAKE_CURL_FAIL=1 run_cmd "$D1" install 2>&1); rc=$?
eq "install fails cleanly on download error" "$rc" "1"
has "records download failing stage" "$(cat "$D1/taba8-issue-6-results.md")" "download official installer"
rm -rf "$D1/agy-check"

out=$(printf 'y\n' | FAKE_INSTALL_EXIT=137 run_cmd "$D1" install 2>&1); rc=$?
eq "install records signal 9 on installer exit 137" "$rc" "1"
has "records SIGKILL on install failure" "$(cat "$D1/taba8-issue-6-results.md")" "exited 137"
rm -rf "$D1/agy-check"

out=$(printf 'y\n' | run_cmd "$D1" install 2>&1); rc=$?
eq "install succeeds after inspection" "$rc" "0"
has "records installed version" "$out" "PASS version: antigravity-cli 1.2.3"
has "warns version check alone does not pass" "$out" "version check alone"
has "records install pass" "$(cat "$D1/taba8-issue-6-results.md")" "## install: PASS"

out=$(printf 'y\n' | run_cmd "$D1" install 2>&1); rc=$?
eq "install refuses existing throwaway directory" "$rc" "1"
has "explains existing directory" "$out" "already exists"

echo "trial (success path)"
out=$(printf 'y\ny\n' | FAKE_AGY_MODE=pass run_cmd "$D1" trial 2>&1); rc=$?
eq "trial passes when hello.js is created and runs" "$rc" "0"
has "verifies node output" "$out" "PASS run: Hello from Antigravity on Tab A8"
has "records trial pass" "$(cat "$D1/taba8-issue-6-results.md")" "## trial: PASS"

echo "trial (missing hello.js fails even if user answers yes)"
D_NOFILE="$TMP/dnofile"; mkdir -p "$D_NOFILE"
printf 'y\n' | run_cmd "$D_NOFILE" install >/dev/null 2>&1
out=$(printf 'y\n' | FAKE_AGY_MODE=nofile run_cmd "$D_NOFILE" trial 2>&1); rc=$?
eq "trial fails when hello.js was not created" "$rc" "1"
has "explains missing hello.js" "$out" "hello.js"

echo "trial (compatibility failure path is valid and redacted)"
D_COMPAT="$TMP/dcompat"; mkdir -p "$D_COMPAT"
printf 'y\n' | run_cmd "$D_COMPAT" install >/dev/null 2>&1
out=$(printf 'n\nsign-in\nOAuth callback https://accounts.google.com/o/oauth2?token=abc failed with code 482913 for dev@example.com on 192.168.1.9 and 2001:db8::1 ok\n' | FAKE_AGY_MODE=crash run_cmd "$D_COMPAT" trial 2>&1); rc=$?
eq "documented compatibility failure exits 0" "$rc" "0"
md=$(cat "$D_COMPAT/taba8-issue-6-results.md")
has "records compatibility failure heading" "$md" "## trial: COMPATIBILITY_FAILURE"
has "records failing stage" "$md" "sign-in"
has "records crash exit code" "$md" "exited 137"
lacks "redacts OAuth URL" "$md" "accounts.google.com"
lacks "redacts email" "$md" "dev@example.com"
lacks "redacts IPv4" "$md" "192.168.1.9"
lacks "redacts standalone 6-digit code" "$md" "482913"
lacks "redacts IPv6" "$md" "2001:db8::1"
has "does not corrupt text after IPv6" "$md" "[redacted-ip] ok"

echo "verify-baseline"
out=$(run_cmd "$D1" verify-baseline 2>&1); rc=$?
eq "verify-baseline passes" "$rc" "0"
has "verifies node works independently" "$out" "PASS node: works without CLI"
has "verifies git works independently" "$out" "PASS git: commit works without CLI"
has "verifies editor works independently" "$out" "PASS editor: fake-editor"
has "notes remote T3 alternative" "$out" "T3 Code"
has "records verify-baseline pass" "$(cat "$D1/taba8-issue-6-results.md")" "## verify-baseline: PASS"

echo "usage"
out=$(run_cmd "$D1" bogus 2>&1); rc=$?
eq "rejects unknown subcommand" "$rc" "2"
has "prints usage" "$out" "Usage: taba8-agy"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
