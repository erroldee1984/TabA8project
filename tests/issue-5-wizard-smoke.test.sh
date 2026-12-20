#!/usr/bin/env bash
# Smoke tests: drive scripts/issue-5-one-ui-cleanup.sh end to end with scripted
# answers. Run: bash tests/issue-5-wizard-smoke.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WIZARD="$ROOT/scripts/issue-5-one-ui-cleanup.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in notes"; fi; }
lacks(){ if [[ "$2" != *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] leaked into notes"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

run() {
  local name="$1"; shift
  printf '%s\n' "$@" | env \
    NOTES_STATE="$TMP/$name.state" NOTES_FILE="$TMP/$name.md" \
    bash "$WIZARD" > "$TMP/$name.out" 2>&1
}

echo "full cleanup run with one optional app disabled and rollback verified"
run pass_cleanup \
  "" \
  "TabA8project + tab-a8-check" "home Wi-Fi" "full-screen Recents" "2.4 1.9 2.1" "2.1 1.6 1.8" y \
  "2 reloads" "server alive, 1 reload" "T3 resumed, Next.js alive" y \
  y "Samsung Free" "disabled" "enabled" "Settings -> Apps -> Samsung Free -> Enable" n n y \
  y "1.9 1.6 1.7" "1.6 1.4 1.5" "0 reloads" "server alive, 0 reloads" "T3 resumed, Next.js alive" n y \
  y "kept" "All Android, One UI, Play, WebView, keyboard and update services" "Disabled Samsung Free; kept after rollback verification" y \
  n
rc=$?
if (( rc == 0 )); then ok "cleanup wizard exits 0"; else fail "cleanup wizard exits 0" "rc=$rc; $(tail -8 "$TMP/pass_cleanup.out")"; fi
md=$(cat "$TMP/pass_cleanup.md" 2>/dev/null)
has "computes baseline T3 median" "$md" "2.1s (runs: 2.4, 1.9, 2.1)"
has "computes after T3 median" "$md" "1.7s (runs: 1.9, 1.6, 1.7)"
has "computes baseline save median" "$md" "1.8s (runs: 2.1, 1.6, 1.8)"
has "computes after save median" "$md" "1.5s (runs: 1.6, 1.4, 1.5)"
has "records disabled app with undo step" "$md" "| Samsung Free | disabled | enabled | Settings -> Apps -> Samsung Free -> Enable | kept |"
has "records what remains enabled" "$md" "| What remains enabled | All Android, One UI, Play, WebView, keyboard and update services |"
has "passes overall" "$md" "**Result:** pass"

echo "no-change outcome passes cleanly"
run pass_nochange \
  "" \
  "TabA8project + tab-a8-check" "home Wi-Fi" "full-screen Recents" "1.5 1.7 1.6" "1.2 1.4 1.3" y \
  "0 reloads" "server alive, 0 reloads" "T3 resumed, Next.js alive" y \
  n n y \
  y n y \
  "All stock apps and system services remain enabled" "No-change outcome: baseline already responsive" y \
  n
rc=$?
if (( rc == 0 )); then ok "no-change run exits 0"; else fail "no-change run exits 0" "rc=$rc; $(tail -8 "$TMP/pass_nochange.out")"; fi
md=$(cat "$TMP/pass_nochange.md" 2>/dev/null)
has "documents no-change outcome" "$md" "No optional apps or settings were changed"
has "no-change outcome passes overall" "$md" "**Result:** pass"

echo "battery exception alone triggers retest and rollback (no no-change contradiction)"
run battery_only \
  "" \
  "TabA8project + tab-a8-check" "home Wi-Fi" "full-screen Recents" "2.0 2.1 2.2" "1.5 1.6 1.7" y \
  "0 reloads" "Next.js stopped once" "Next.js stopped" y \
  n y "Termux" "optimized" "Remove Termux from Never auto sleeping apps" y \
  y "1.9 2.0 2.1" "1.4 1.5 1.6" "0 reloads" "server alive" "Next.js stayed alive" n y \
  y "kept" "All stock apps and system services" "Added Termux battery exception; kept after rollback test" y \
  n
rc=$?
if (( rc == 0 )); then ok "battery-only run exits 0"; else fail "battery-only run exits 0" "rc=$rc; $(tail -8 "$TMP/battery_only.out")"; fi
md=$(cat "$TMP/battery_only.md" 2>/dev/null)
has "records battery exception as a change row" "$md" "| Termux | battery exception | optimized | Remove Termux from Never auto sleeping apps | kept |"
lacks "does not claim no-change when battery exception was tried" "$md" "No optional apps or settings were changed"
has "battery-only run passes overall" "$md" "**Result:** pass"

echo "protected package refused, ADB debugging left on, rollback unverified, secrets redacted"
run fail_guard \
  "" \
  "TabA8project" "home Wi-Fi" "landscape" "2.0 2.2 2.1" "1.5 1.7 1.6" y \
  "1 reload" "server alive" "resumed" y \
  y "com.google.android.gms" y "com.netflix.mediaclient" "disabled" "enabled" "adb shell pm enable --user 0 com.netflix.mediaclient" n n y \
  y "2.0 2.1 2.2" "1.5 1.6 1.7" "1 reload" "server alive" "resumed" y n y \
  n "restored" "All system services" "reverted after testing on 192.168.1.9 by dev@example.com code 482913 https://a.b/x" y \
  n
rc=$?
if (( rc == 0 )); then ok "guard run exits 0"; else fail "guard run exits 0" "rc=$rc; $(tail -8 "$TMP/fail_guard.out")"; fi
md=$(cat "$TMP/fail_guard.md" 2>/dev/null)
out=$(cat "$TMP/fail_guard.out" 2>/dev/null)
has "warns and refuses protected package" "$out" "protected"
lacks "does not record protected package as changed" "$md" "com.google.android.gms"
has "records optional package change" "$md" "com.netflix.mediaclient"
has "fails retest when ADB debugging not turned off" "$md" "ADB debugging"
has "fails rollback when not verified" "$md" "rollback was not verified"
has "marks overall result not yet passing" "$md" "**Result:** not yet passing"
lacks "redacts IPv4" "$md" "192.168.1.9"
lacks "redacts email" "$md" "dev@example.com"
lacks "redacts 6-digit code" "$md" "482913"
lacks "redacts URL" "$md" "https://a.b/x"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
