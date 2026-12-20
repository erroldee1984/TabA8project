#!/usr/bin/env bash
# Tests for scripts/lib/remote-notes.sh. Run: bash tests/remote-notes.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source-path=SCRIPTDIR source=../scripts/lib/remote-notes.sh
source "$ROOT/scripts/lib/remote-notes.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1" "expected [$3] got [$2]"; fi; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in output"; fi; }
lacks(){ if [[ "$2" != *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] leaked into output"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

echo "redact_remote"
eq "masks https pairing links" "$(redact_remote 'opened https://app.t3.codes/pair?code=ABCD-EFGH&token=secret123 ok')" 'opened [redacted-url] ok'
eq "masks uppercase HTTPS pairing links" "$(redact_remote 'opened HTTPS://app.t3.codes/pair?code=123456 ok')" 'opened [redacted-url] ok'
eq "masks http preview URLs at sentence end" "$(redact_remote 'preview at http://127.0.0.1:41234/health.')" 'preview at [redacted-url].'
eq "masks wss URLs" "$(redact_remote 'socket wss://relay.t3.codes/v1/abc123')" 'socket [redacted-url]'
eq "masks email addresses" "$(redact_remote 'signed in as dev+test@example.com')" 'signed in as [redacted-email]'
eq "masks lowercase UUIDs" "$(redact_remote 'thread afc8abb8-3f25-4cb9-bbb8-ffcd2c33d329 resumed')" 'thread [redacted-id] resumed'
eq "masks adjacent UUIDs" "$(redact_remote 'afc8abb8-3f25-4cb9-bbb8-ffcd2c33d329 11111111-2222-3333-4444-555555555555')" '[redacted-id] [redacted-id]'
eq "masks IPv4 addresses with ports" "$(redact_remote 'host 192.168.1.42:3000 and 10.0.0.5.')" 'host [redacted-ip] and [redacted-ip].'
eq "masks bracketed IPv6 with port" "$(redact_remote 'bound [::1]:3000 ok')" 'bound [redacted-ip] ok'
eq "keeps non-IPv6 bracketed text" "$(redact_remote 'step [1] and [dead] ok')" 'step [1] and [dead] ok'
eq "masks bare IPv6 addresses" "$(redact_remote 'addr fe80::1a2b:3c4d and 2001:db8::1.')" 'addr [redacted-ip] and [redacted-ip].'
eq "masks IPv4-mapped IPv6 addresses" "$(redact_remote 'addr ::ffff:192.168.1.42 and 0:0:0:0:0:ffff:192.168.1.42.')" 'addr [redacted-ip] and [redacted-ip].'
eq "masks IPv4-mapped IPv6 with port and zone" "$(redact_remote 'addr ::ffff:192.168.1.42:3000 and ::ffff:192.168.1.42%eth0')" 'addr [redacted-ip] and [redacted-ip]'
eq "masks IPv4-embedded IPv6 addresses" "$(redact_remote 'addr 2001:db8::192.168.1.42 and ::192.168.1.42')" 'addr [redacted-ip] and [redacted-ip]'
eq "masks bracketed IPv4-mapped IPv6 with port" "$(redact_remote 'bound [::ffff:192.168.1.42]:3000 and [2001:db8::192.168.1.42] ok')" 'bound [redacted-ip] and [redacted-ip] ok'
eq "masks .local and .ts.net hostnames" "$(redact_remote 'pc my-desktop.local and home-box.tail1234.ts.net:443')" 'pc [redacted-host] and [redacted-host]'
eq "masks uppercase .LOCAL and .TS.NET hostnames" "$(redact_remote 'pc MY-PC.LOCAL and BOX.TS.NET')" 'pc [redacted-host] and [redacted-host]'
eq "masks .lan and .home.arpa hostnames" "$(redact_remote 'router pc.lan and box.home.arpa.')" 'router [redacted-host] and [redacted-host].'
eq "masks Samsung-style serials" "$(redact_remote 'tablet R9TW30ABCDE ready')" 'tablet [redacted-serial] ready'
eq "masks hyphenated approval codes" "$(redact_remote 'code ABCD-EFGH and WX7-K9P-Q2M')" 'code [redacted-code] and [redacted-code]'
eq "masks 6+ digit codes" "$(redact_remote 'entered 482913.')" 'entered [redacted-code].'
eq "keeps dates, versions, durations and model" "$(redact_remote 'SM-X200 on 2026-12-20 Chrome 159.0.8154.112 locked 5m 12s')" 'SM-X200 on 2026-12-20 Chrome 159.0.8154.112 locked 5m 12s'

echo "state helpers"
export NOTES_STATE="$TMP/issue-2.state"
remote_notes_reset
remote_notes_set t3_client "app"
remote_notes_set crit_approval_note "link https://app.t3.codes/pair?t=abc uuid afc8abb8-3f25-4cb9-bbb8-ffcd2c33d329"
eq "remote_notes_get reads saved value" "$(remote_notes_get t3_client)" "app"
eq "remote_notes_set redacts on write" "$(remote_notes_get crit_approval_note)" "link [redacted-url] uuid [redacted-id]"
lacks "state file holds no raw pairing URL" "$(cat "$NOTES_STATE")" "app.t3.codes"
lacks "state file holds no raw UUID" "$(cat "$NOTES_STATE")" "afc8abb8"

remote_notes_set multiline $'first\nsecond'
eq "remote_notes_set flattens newlines" "$(remote_notes_get multiline)" "first / second"

remote_notes_reset
eq "remote_notes_reset clears saved values" "$(remote_notes_get t3_client)" ""

echo "remote_record_reasons"
NOTES_STATE="$TMP/reasons.state"
remote_notes_reset
reasons=$(remote_record_reasons)
has "flags missing client" "$reasons" "T3 client"
has "flags missing network transition" "$reasons" "network transition"
has "flags missing reconnect result" "$reasons" "reconnect result"

remote_notes_set t3_client "browser"
remote_notes_set network_transition "home Wi-Fi -> phone hotspot (mobile data)"
remote_notes_set reconnect_result "same thread and preview resumed; no duplicate task"
eq "passes for browser client without optional reason" "$(remote_record_reasons)" ""

remote_notes_set t3_client "app"
eq "passes for app client without reason" "$(remote_record_reasons)" ""

echo "render_remote_notes"
NOTES_STATE="$TMP/render.state"
remote_notes_reset
remote_notes_set date "2026-12-20"
remote_notes_set model "SM-X200"
remote_notes_set t3_client "app"
remote_notes_set host_mode "desktop window"
remote_notes_set approval_required "yes"
remote_notes_set host_awake "yes"
remote_notes_set environments_checked "yes"
remote_notes_set revoke_confirmed "yes"
remote_notes_set preview_server_check "same server stayed running (uptime 320s)"
remote_notes_set port_forwarding_used "no"
remote_notes_set network_transition "home Wi-Fi -> phone hotspot (mobile data)"
remote_notes_set lock_duration "5 minutes"
remote_notes_set reconnect_result "same thread and preview resumed; no duplicate task"
remote_notes_set crit_host "pass"
remote_notes_set crit_approval "pass"
remote_notes_set crit_home_preview "pass"
remote_notes_set crit_reconnect "fail"
remote_notes_set crit_reconnect_note "preview needed manual refresh"
remote_notes_set crit_notes "pass"

md=$(render_remote_notes)
has "title matches issue #2" "$md" "# Issue #2 test notes: Use T3 Code away from home"
has "links to issue #2" "$md" "https://github.com/erroldee1984/TabA8project/issues/2"
has "records client" "$md" "| T3 client | app |"
has "records network transition" "$md" "| Network transition | home Wi-Fi -> phone hotspot (mobile data) |"
has "records reconnect result" "$md" "| Reconnect result | same thread and preview resumed; no duplicate task |"
has "checks passing criteria" "$md" "- [x] T3 Connect enabled on the host"
has "unchecks failing criterion" "$md" "- [ ] Switched from home Wi-Fi to mobile hotspot"
has "includes failure note" "$md" "  - preview needed manual refresh"
has "reports not yet passing when any criterion fails" "$md" "**Result:** not yet passing"

remote_notes_set crit_reconnect "pass"
remote_notes_set crit_reconnect_note ""
has "reports pass when all criteria pass" "$(render_remote_notes)" "**Result:** pass"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
