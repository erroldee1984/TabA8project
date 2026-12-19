#!/usr/bin/env bash
# Tests for scripts/lib/tablet-notes.sh. Run: bash tests/tablet-notes.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source-path=SCRIPTDIR source=../scripts/lib/tablet-notes.sh
source "$ROOT/scripts/lib/tablet-notes.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1" "expected [$3] got [$2]"; fi; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in output"; fi; }
lacks(){ if [[ "$2" != *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] leaked into output"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export ADB="$ROOT/tests/fixtures/fake-adb"
export FAKE_ADB_DIR="$ROOT/tests/fixtures"
export FAKE_ADB_LOG="$TMP/adb.log"

echo "redact"
eq  "masks email addresses" "$(redact 'signed in as someone.name+dev@gmail.com ok')" 'signed in as [redacted-email] ok'
eq  "masks IPv4 addresses with ports" "$(redact 'host 192.168.5.14:32865 up')" 'host [redacted-ip] up'
eq  "masks adjacent IPv4 addresses with ports" "$(redact '192.168.5.14:32865 192.168.5.15:32865')" '[redacted-ip] [redacted-ip]'
eq  "masks IPv4 at sentence end" "$(redact 'failed to reach 192.168.1.9.')" 'failed to reach [redacted-ip].'
eq  "masks IPv4 with port at sentence end" "$(redact 'failed to reach 192.168.1.9:40001.')" 'failed to reach [redacted-ip].'
eq  "masks IPv4 with port before period and space" "$(redact '192.168.1.9:40001. 192.168.1.10.')" '[redacted-ip]. [redacted-ip].'
eq  "masks 6+ digit codes" "$(redact 'pairing code 482913 and 12345678')" 'pairing code [redacted-code] and [redacted-code]'
eq  "masks adjacent 6+ digit codes" "$(redact '482913 12345678')" '[redacted-code] [redacted-code]'
eq  "masks 6+ digit code at sentence end" "$(redact 'entered code 482913.')" 'entered code [redacted-code].'
eq  "masks 6+ digit codes separated by period and space" "$(redact '482913. 123456.')" '[redacted-code]. [redacted-code].'
eq  "keeps version numbers and dates" "$(redact 'Chrome 143.0.7499.40 patch 2025-08-01')" 'Chrome 143.0.7499.40 patch 2025-08-01'
eq  "keeps the build number" "$(redact 'UP1A.231005.007.X200XXS6DYG6')" 'UP1A.231005.007.X200XXS6DYG6'
eq  "masks hyphenated sign-in codes" "$(redact 'device code ABCD-EFGH and WX7-K9P-Q2M')" 'device code [redacted-code] and [redacted-code]'
eq  "masks adjacent hyphenated sign-in codes" "$(redact 'ABCD-EFGH IJKL-MNOP')" '[redacted-code] [redacted-code]'
eq  "keeps dates and version suffixes" "$(redact '2025-08-01 48.9.21-31')" '2025-08-01 48.9.21-31'
eq  "masks a Samsung-style serial" "$(redact 'serial R9TW30ABCDE')" 'serial [redacted-serial]'
eq  "masks adjacent Samsung-style serials" "$(redact 'R9TW30ABCDE R9TW30ABCDF')" '[redacted-serial] [redacted-serial]'

echo "find_tablet"
FAKE_ADB_DEVICES="192.168.5.14:32865:SM-A066B R52TABLET01:SM-X200" find_tablet > "$TMP/serial"; rc=$?
eq  "picks the SM-X200 among other devices" "$(cat "$TMP/serial"):$rc" "R52TABLET01:0"
FAKE_ADB_DEVICES="192.168.5.14:32865:SM-A066B 192.168.1.9:40001:SM-X200" find_tablet > "$TMP/serial"; rc=$?
eq  "picks a wireless IP:port SM-X200" "$(cat "$TMP/serial"):$rc" "192.168.1.9:40001:0"
FAKE_ADB_DEVICES="192.168.5.14:32865:SM-A066B" find_tablet >/dev/null 2>&1; rc=$?
eq  "returns 1 when no SM-X200 is attached" "$rc" "1"
FAKE_ADB_DEVICES="AAA1:SM-X200 BBB2:SM-X200" find_tablet >/dev/null 2>&1; rc=$?
eq  "returns 2 when several SM-X200s are attached" "$rc" "2"
FAKE_ADB_DEVICES="" find_tablet >/dev/null 2>&1; rc=$?
eq  "returns 1 with no devices" "$rc" "1"
ADB="$TMP/missing-adb" find_tablet >/dev/null 2>&1; rc=$?
eq  "returns 3 when adb is unavailable" "$rc" "3"

echo "tablet_facts"
: > "$FAKE_ADB_LOG"
facts=$(FAKE_ADB_DEVICES="R52TABLET01:SM-X200" tablet_facts R52TABLET01)
has "reports model"          "$facts" "model=SM-X200"
has "reports android"        "$facts" "android=14"
has "reports security patch" "$facts" "security_patch=2025-08-01"
has "reports build"          "$facts" "build=UP1A.231005.007.X200XXS6DYG6"
has "reports bootloader lock" "$facts" "bootloader_locked=yes"
has "reports verified boot"  "$facts" "verified_boot=green"
has "reports OEM switch off" "$facts" "oem_unlocking=off"
has "reports wireless debugging" "$facts" "wireless_debugging=off"
has "reports auto-lock in seconds" "$facts" "screen_timeout_s=30"
has "reports lock delay in seconds" "$facts" "lock_after_s=5"
has "reports private lock-screen content hidden" "$facts" "lockscreen_private_content=hidden"
has "reports Chrome version"  "$facts" "chrome_version=143.0.7499.40"
has "reports WebView version" "$facts" "webview_version=143.0.7499.40"
has "reports Play Store version without build suffix" "$facts" "play_store_version=48.9.21-31"
lacks "never emits the serial" "$facts" "R52TABLET01"
if grep -vE '^-s R52TABLET01 shell (getprop [a-z0-9._]+|settings get (global|system|secure) [a-z_]+|dumpsys package [a-z0-9.]+ \| grep -m1 versionName=)$' "$FAKE_ADB_LOG" > "$TMP/unexpected"; [[ -s "$TMP/unexpected" ]]; then
  fail "only issues read-only commands" "$(cat "$FAKE_ADB_LOG")"
else
  ok "only issues read-only commands"
fi

: > "$FAKE_ADB_LOG"
FAKE_ADB_DEVICES="192.168.5.14:32865:SM-A066B" tablet_facts 192.168.5.14:32865 >/dev/null 2>&1; rc=$?
eq  "refuses a device that is not an SM-X200" "$rc" "1"
eq  "asks the refused device only for its model" "$(cat "$FAKE_ADB_LOG")" "-s 192.168.5.14:32865 shell getprop ro.product.model"

echo "notes"
export NOTES_STATE="$TMP/state"
notes_set wizard_patch "2025-08-01"
notes_set signin_note "codes went to me@example.com from 10.0.0.2"
notes_set wizard_patch "2025-09-01"
eq  "notes_get returns the latest value" "$(notes_get wizard_patch)" "2025-09-01"
eq  "notes_set redacts on write" "$(notes_get signin_note)" "codes went to [redacted-email] from [redacted-ip]"
eq  "notes_get is empty for unknown keys" "$(notes_get nope)" ""
notes_set multi $'line one\nline two'
eq  "notes_set flattens newlines" "$(notes_get multi)" "line one / line two"
lacks "state keeps no raw email" "$(cat "$NOTES_STATE")" "me@example.com"

echo "lock_down_reasons"
NOTES_STATE="$TMP/lock"
for kv in lock_confirmed=yes oem_unlocking=off bootloader_locked=yes usb_debugging_after=off wireless_debugging=off lockscreen_private_content=hidden screen_timeout_s=30 lock_after_s=5; do notes_set "${kv%%=*}" "${kv#*=}"; done
eq  "no reasons when everything is locked down" "$(lock_down_reasons)" ""
notes_set lock_after_s 1800
has "flags a long lock delay" "$(lock_down_reasons)" "auto-lock delay is 1800s"
notes_set lock_after_s 5; notes_set wireless_debugging on
has "flags wireless debugging left on" "$(lock_down_reasons)" "debugging still on"
notes_set wireless_debugging off; notes_set oem_unlocking on
has "flags OEM unlocking" "$(lock_down_reasons)" "OEM unlocking is on"
notes_set oem_unlocking ON
has "flags uppercase OEM unlocking" "$(lock_down_reasons)" "OEM unlocking is on"
notes_set oem_unlocking " On "
has "flags padded mixed-case OEM unlocking" "$(lock_down_reasons)" "OEM unlocking is on"
notes_set oem_unlocking yes
has "flags yes for OEM unlocking" "$(lock_down_reasons)" "OEM unlocking is on"
notes_set oem_unlocking off; notes_set usb_debugging_after ""
has "flags unconfirmed debugging" "$(lock_down_reasons)" "debugging still on"

echo "notes_reset"
notes_reset
eq  "notes_reset clears saved answers" "$(notes_get oem_unlocking)" ""

echo "render_notes"
NOTES_STATE="$TMP/render"
notes_set date "2026-12-20"
notes_set security_patch "2025-08-01"
notes_set oem_unlocking "off"
notes_set crit_updates "pass"
notes_set crit_lock "pass"
notes_set crit_t3 "fail"
notes_set t3_client "browser"
notes_set t3_reason "Play listing incompatible"
md=$(render_notes)
has "has a title linking the issue" "$md" "# Issue #1 test notes: Prepare locked One UI"
has "shows security patch separately" "$md" "| Android security patch | 2025-08-01 |"
has "shows the criteria checklist" "$md" "- [x] Updates applied"
has "unchecks failed criteria" "$md" "- [ ] T3 Code reaches sign-in"
has "shows the T3 client reason" "$md" "Play listing incompatible"
has "marks unrecorded fields" "$md" "| Build number | not recorded |"
has "states the overall result" "$md" "**Result:** not yet passing"

for k in crit_updates crit_lock crit_t3 crit_input crit_baseline; do notes_set "$k" pass; done
has "passes when every criterion passes" "$(render_notes)" "**Result:** pass"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
