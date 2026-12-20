#!/usr/bin/env bash
# Tests for scripts/lib/cleanup-notes.sh. Run: bash tests/cleanup-notes.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source-path=SCRIPTDIR source=../scripts/lib/cleanup-notes.sh
source "$ROOT/scripts/lib/cleanup-notes.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1" "expected [$3] got [$2]"; fi; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in output"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

echo "median3"
eq "computes median of unsorted decimals" "$(median3 2.4 1.2 1.8)" "1.8"
eq "computes median of integers" "$(median3 10 3 7)" "7"
eq "computes median with duplicates" "$(median3 1.5 1.5 2.0)" "1.5"
eq "handles trailing s suffix" "$(median3 2.4s 1.2s 1.8s)" "1.8"
median3 1.0 bad 2.0 >/dev/null 2>&1; rc=$?
eq "rejects non-numeric value" "$rc" "1"
median3 1.0 -2.0 3.0 >/dev/null 2>&1; rc=$?
eq "rejects negative timing" "$rc" "1"

echo "is_protected_package"
is_protected_package "com.google.android.gms"; eq "protects Play services" "$?" "0"
is_protected_package "com.android.vending"; eq "protects Play Store" "$?" "0"
is_protected_package "com.google.android.webview"; eq "protects WebView" "$?" "0"
is_protected_package "com.android.systemui"; eq "protects System UI" "$?" "0"
is_protected_package "com.sec.android.app.launcher"; eq "protects One UI Home" "$?" "0"
is_protected_package "com.android.settings"; eq "protects Settings" "$?" "0"
is_protected_package "com.samsung.android.honeyboard"; eq "protects Samsung keyboard" "$?" "0"
is_protected_package "com.wssyncmldm"; eq "protects Samsung software update" "$?" "0"
is_protected_package "com.google.android.permissioncontroller"; eq "protects Mainline Permission Controller" "$?" "0"
is_protected_package "com.google.android.networkstack"; eq "protects Mainline NetworkStack" "$?" "0"
is_protected_package "com.google.android.networkstack.tethering"; eq "protects Mainline NetworkStack tethering" "$?" "0"
is_protected_package "com.google.android.providers.media.module"; eq "protects Mainline MediaProvider" "$?" "0"
is_protected_package "com.netflix.mediaclient"; eq "allows optional streaming app" "$?" "1"
is_protected_package "Samsung Free"; eq "allows optional promotional app name" "$?" "1"

echo "redact_cleanup"
eq "masks URLs, emails, IPs, UUIDs and codes" \
  "$(redact_cleanup 'sent https://a.b/x to me@example.com from 192.168.1.9 and 2001:db8::1 id afc8abb8-3f25-4cb9-bbb8-ffcd2c33d329 code 482913')" \
  'sent [redacted-url] to [redacted-email] from [redacted-ip] and [redacted-ip] id [redacted-id] code [redacted-code]'
eq "preserves timings, package names, counts and model" \
  "$(redact_cleanup 'SM-X200 com.netflix.mediaclient 1.8s (runs: 2.4, 1.2, 1.8) 0/5 reloads')" \
  'SM-X200 com.netflix.mediaclient 1.8s (runs: 2.4, 1.2, 1.8) 0/5 reloads'

echo "state and changes"
export NOTES_STATE="$TMP/issue-5.state"
cleanup_notes_reset
cleanup_notes_set date "2026-12-21"
cleanup_notes_set model "SM-X200"
cleanup_notes_set projects_used "TabA8project + tab-a8-check"
cleanup_notes_set network_used "home Wi-Fi"
cleanup_notes_set screen_layout "full-screen | split"
cleanup_notes_set remains_enabled "Android, One UI, Play, WebView, keyboard and updates"
cleanup_notes_set before_t3_reopen "2.1s (runs: 2.4, 1.9, 2.1)"
cleanup_notes_set after_t3_reopen "1.7s (runs: 1.9, 1.6, 1.7)"
cleanup_notes_set before_t3_switches "2 reloads in 5 switches"
cleanup_notes_set after_t3_switches "0 reloads in 5 switches"
cleanup_notes_set before_termux_switches "server stayed alive, 1 Chrome reload"
cleanup_notes_set after_termux_switches "server stayed alive, 0 reloads"
cleanup_notes_set before_local_save "1.8s (runs: 2.1, 1.6, 1.8)"
cleanup_notes_set after_local_save "1.5s (runs: 1.6, 1.4, 1.5)"
cleanup_notes_set before_lock_5m "T3 resumed, Next.js stayed alive"
cleanup_notes_set after_lock_5m "T3 resumed, Next.js stayed alive"
cleanup_notes_set adb_used "no"
cleanup_notes_set rollback_verified "yes"
cleanup_notes_set outcome_summary "Disabled 1 optional app; kept change after rollback test"
cleanup_add_change "Samsung Free" "disabled" "enabled" "Settings -> Apps -> Samsung Free -> Enable" "kept"

for k in crit_baseline_timings crit_baseline_switches crit_changes crit_retest crit_rollback; do
  cleanup_notes_set "$k" pass
done

md=$(render_cleanup_notes)
has "has issue #5 title" "$md" "# Issue #5 test notes: Measure and reverse One UI cleanup"
has "links to issue #5" "$md" "https://github.com/erroldee1984/TabA8project/issues/5"
has "escapes pipe in test conditions table" "$md" "| Screen layout | full-screen / split |"
has "reports what remains enabled" "$md" "| What remains enabled | Android, One UI, Play, WebView, keyboard and updates |"
has "shows comparable before/after T3 reopen" "$md" "| Time to reopen T3 and interact | 2.1s (runs: 2.4, 1.9, 2.1) | 1.7s (runs: 1.9, 1.6, 1.7) |"
has "shows comparable before/after local save" "$md" "| Save a local change and reload | 1.8s (runs: 2.1, 1.6, 1.8) | 1.5s (runs: 1.6, 1.4, 1.5) |"
has "lists app change and undo step" "$md" "| Samsung Free | disabled | enabled | Settings -> Apps -> Samsung Free -> Enable | kept |"
has "passes overall" "$md" "**Result:** pass"

echo "cleanup_set_final_status escaping"
NOTES_STATE="$TMP/status.state"
cleanup_notes_reset
cleanup_add_change "Samsung Free" "disabled" "enabled" "Settings -> Apps -> Samsung Free -> Enable" "applied"
cleanup_add_change "App Two" "disabled" "enabled" "Settings -> Apps -> App Two -> Enable" "applied"
cleanup_set_final_status 'mixed (1 kept & 1 restored \ \1 / 50%)'
status_rc=$?
eq "handles &, backslash, backreference, slash and percent without error" "$status_rc" "0"
md_st=$(render_cleanup_notes)
has "preserves literal &, backslash, backreference, slash and percent on first row" "$md_st" '| Samsung Free | disabled | enabled | Settings -> Apps -> Samsung Free -> Enable | mixed (1 kept & 1 restored \ \1 / 50%) |'
has "preserves literal &, backslash, backreference, slash and percent on second row" "$md_st" '| App Two | disabled | enabled | Settings -> Apps -> App Two -> Enable | mixed (1 kept & 1 restored \ \1 / 50%) |'
cleanup_set_final_status 'kept|restored'
md_st_pipe=$(render_cleanup_notes)
has "escapes pipe in final status" "$md_st_pipe" '| Samsung Free | disabled | enabled | Settings -> Apps -> Samsung Free -> Enable | kept/restored |'

echo "no-change outcome"
NOTES_STATE="$TMP/nochange.state"
cleanup_notes_reset
cleanup_notes_set date "2026-12-21"
cleanup_notes_set outcome_summary "No optional apps disabled (baseline acceptable)"
for k in crit_baseline_timings crit_baseline_switches crit_changes crit_retest crit_rollback; do
  cleanup_notes_set "$k" pass
done
md_nc=$(render_cleanup_notes)
has "documents no-change outcome cleanly" "$md_nc" "No optional apps or settings were changed"
has "no-change outcome can pass" "$md_nc" "**Result:** pass"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
