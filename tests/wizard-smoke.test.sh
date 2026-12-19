#!/usr/bin/env bash
# Smoke tests: drive scripts/issue-1-prepare-tablet.sh end to end with scripted
# answers, a fake adb and a no-op browser opener. Run: bash tests/wizard-smoke.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WIZARD="$ROOT/scripts/issue-1-prepare-tablet.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in notes"; fi; }
lacks(){ if [[ "$2" != *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] leaked into notes"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/wslview"; chmod +x "$TMP/bin/wslview"

# run NAME ANSWERS... feeds one answer per prompt and returns the notes file.
run() {
  local name="$1"; shift
  printf '%s\n' "$@" | env PATH="$TMP/bin:$PATH" \
    ADB="$ROOT/tests/fixtures/fake-adb" FAKE_ADB_DIR="$ROOT/tests/fixtures" \
    FAKE_ADB_LOG="$TMP/$name.adb.log" FAKE_ADB_DEVICES="${DEVICES:-}" \
    NOTES_STATE="$TMP/$name.state" NOTES_FILE="$TMP/$name.md" \
    bash "$WIZARD" > "$TMP/$name.out" 2>&1
}

echo "manual path, everything passes"
DEVICES="" run manual \
  "" "" y \
  "2026-11-01" y \
  y \
  n "14" "2025-08-01" "UP1A.231005.007.X200XXS6DYG6" "off" "" \
  y "" \
  "app" y \
  n y \
  y \
  n
rc=$?
if (( rc == 0 )); then ok "wizard exits 0"; else fail "wizard exits 0" "rc=$rc; $(tail -5 "$TMP/manual.out")"; fi
md=$(cat "$TMP/manual.md" 2>/dev/null)
has "writes the security patch" "$md" "| Android security patch | 2025-08-01 |"
has "records the T3 client" "$md" "| T3 client | app |"
has "records no ADB use" "$md" "| Facts read over ADB | no |"
has "passes overall" "$md" "**Result:** pass"
if [[ ! -s "$TMP/manual.adb.log" ]] || ! grep -q shell "$TMP/manual.adb.log"; then ok "never touches ADB devices when skipped"; else fail "never touches ADB devices when skipped"; fi

echo "ADB path, old apps restored, a failure with no reason, debugging left on"
DEVICES="192.168.5.14:32865:SM-A066B R52TABLET01:SM-X200" run adb \
  "" "" n \
  "" n "" \
  y \
  y "192.168.1.9:40000" "192.168.1.9:40001" "" \
  "" "" \
  "browser" "Play listing incompatible" y \
  n y \
  y \
  n
rc=$?
if (( rc == 0 )); then ok "wizard survives a failure with an empty reason"; else fail "wizard survives a failure with an empty reason" "rc=$rc; $(tail -5 "$TMP/adb.out")"; fi
md=$(cat "$TMP/adb.md" 2>/dev/null)
has "reads the build over ADB" "$md" "| Build number | UP1A.231005.007.X200XXS6DYG6 |"
has "reads bootloader state over ADB" "$md" "| Bootloader locked | yes |"
has "marks updates as failed" "$md" "- [ ] Updates applied (Samsung, Google Play system, Chrome, WebView, Play apps) (fail)"
has "flags debugging still on" "$md" "debugging still on"
has "fails updates when old apps were restored" "$md" "old apps were restored"
has "records the auto-lock delay" "$md" "| Auto-lock delay (seconds) | 5 |"
has "prints auto-lock delay in Stage 4 summary" "$(cat "$TMP/adb.out")" "lock_after_s = 5"
last_devices=$(grep -n '^devices$' "$TMP/adb.adb.log" | tail -n1 | cut -d: -f1)
disconnect=$(grep -n '^disconnect ' "$TMP/adb.adb.log" | cut -d: -f1)
if [[ -n "$disconnect" && -n "$last_devices" ]] && (( last_devices < disconnect )); then
  ok "checks debugging before disconnecting"
else
  fail "checks debugging before disconnecting" "$(cat "$TMP/adb.adb.log")"
fi
has "records the browser reason" "$md" "Play listing incompatible"
has "is not passing" "$md" "**Result:** not yet passing"
lacks "keeps the tablet serial out" "$md" "R52TABLET01"
lacks "keeps addresses out" "$md" "192.168."
if phone_lines=$(grep -E '^-s 192\.168\.5\.14:32865 ' "$TMP/adb.adb.log") && ! grep -vq 'shell getprop ro.product.model$' <<< "$phone_lines"; then
  ok "asks the phone only for its model"
else
  fail "asks the phone only for its model" "$(grep -E '^-s 192' "$TMP/adb.adb.log" || true)"
fi
if grep -qE '^disconnect$' "$TMP/adb.adb.log"; then fail "never disconnects every device"; else ok "never disconnects every device"; fi

echo "wireless ADB missed in Stage 4, manual fallback, forced failures preserve notes"
DEVICES="192.168.5.14:32865:SM-A066B" run adb_miss \
  "" "" n \
  "" n "Google Play system update failed" \
  y \
  y "192.168.1.9:40000" "192.168.1.9:40001" "14" "2025-08-01" "UP1A.231005.007.X200XXS6DYG6" "ON" "" \
  n "" \
  "" n "sign-in page returned 500" \
  n y \
  y \
  n
rc=$?
if (( rc == 0 )); then ok "adb_miss exits 0"; else fail "adb_miss exits 0" "rc=$rc; $(tail -5 "$TMP/adb_miss.out")"; fi
md=$(cat "$TMP/adb_miss.md" 2>/dev/null)
has "preserves Stage 2 failure note with forced reason" "$md" "Google Play system update failed; old apps were restored"
has "flags uppercase OEM unlocking" "$md" "OEM unlocking is on"
has "asks manually for debugging when no SM-X200 was seen" "$md" "| USB debugging after the test | on |"
has "flags debugging still on on manual fallback" "$md" "debugging still on"
has "preserves Stage 6 failure note with missing client reason" "$md" "sign-in page returned 500; client used was not recorded"
lacks "does not print empty tablet summary on failure" "$(cat "$TMP/adb_miss.out")" "Read from the tablet:"
if grep -qx 'disconnect 192.168.1.9:40001' "$TMP/adb_miss.adb.log"; then ok "still disconnects entered address"; else fail "still disconnects entered address" "$(cat "$TMP/adb_miss.adb.log")"; fi
if grep -qE '^disconnect$' "$TMP/adb_miss.adb.log"; then fail "never disconnects every device on fallback"; else ok "never disconnects every device on fallback"; fi

echo "wireless SM-X200 still answering in Stage 5"
DEVICES="192.168.5.14:32865:SM-A066B 192.168.1.9:40001:SM-X200" run adb_wireless \
  "" "" y \
  "2026-11-01" y \
  y \
  y "192.168.1.9:40000" "192.168.1.9:40001" "" \
  "" "" \
  "app" y \
  n y \
  y \
  n
rc=$?
if (( rc == 0 )); then ok "adb_wireless exits 0"; else fail "adb_wireless exits 0" "rc=$rc; $(tail -5 "$TMP/adb_wireless.out")"; fi
md=$(cat "$TMP/adb_wireless.md" 2>/dev/null)
has "marks wireless debugging on when wireless SM-X200 answers" "$md" "| Wireless debugging | on |"
has "flags debugging still on for wireless SM-X200" "$md" "debugging still on"
lacks "leaves unverified USB debugging unrecorded" "$md" "| USB debugging after the test | on |"

echo "mDNS TLS wireless SM-X200 still answering in Stage 5"
DEVICES="adb-R52TABLET-abc123._adb-tls-connect._tcp:SM-X200" run adb_mdns \
  "" "" y \
  "2026-11-01" y \
  y \
  y "192.168.1.9:40000" "192.168.1.9:40001" "" \
  "" "" \
  "app" y \
  n y \
  y \
  n
rc=$?
if (( rc == 0 )); then ok "adb_mdns exits 0"; else fail "adb_mdns exits 0" "rc=$rc; $(tail -5 "$TMP/adb_mdns.out")"; fi
md=$(cat "$TMP/adb_mdns.md" 2>/dev/null)
has "marks wireless debugging on for mDNS TLS SM-X200" "$md" "| Wireless debugging | on |"
has "flags debugging still on for mDNS TLS SM-X200" "$md" "debugging still on"
lacks "does not mislabel mDNS TLS serial as USB debugging" "$md" "| USB debugging after the test | on |"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
