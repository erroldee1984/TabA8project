#!/usr/bin/env bash
# Helpers for the issue #1 tablet wizard: find the Tab A8 over ADB, read its
# state without changing anything, and keep redacted test notes.
#
# Source this file; it defines functions only. Every ADB call goes through
# $ADB (default: adb) so tests can substitute a fake.

TABLET_MODEL="SM-X200"
: "${ADB:=adb}"
: "${NOTES_STATE:=${XDG_STATE_HOME:-$HOME/.local/state}/taba8/issue-1.state}"

# redact TEXT masks emails, IPv4 addresses (with optional port), Samsung-style
# serials, hyphenated alphanumeric codes and standalone codes of 6+ digits.
# Version numbers, dates and the dotted build number survive.
redact() {
  printf '%s' "$1" | sed -E \
    -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[redacted-email]/g' \
    -e ':i' -e 's/(^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}(:[0-9]+)?([^0-9.]|\.[^A-Za-z0-9]|\.$|$)/\1[redacted-ip]\4/g' -e 'ti' \
    -e ':s' -e 's/(^|[^A-Za-z0-9])R[0-9][A-Z0-9]{9}([^A-Za-z0-9]|$)/\1[redacted-serial]\2/g' -e 'ts' \
    -e ':h' -e 's/(^|[^A-Za-z0-9])[A-Z0-9]{3,}(-[A-Z0-9]{3,})+([^A-Za-z0-9]|$)/\1[redacted-code]\3/g' -e 'th' \
    -e ':c' -e 's/(^|[^A-Za-z0-9.])[0-9]{6,}([^A-Za-z0-9.]|\.[^A-Za-z0-9]|\.$|$)/\1[redacted-code]\2/g' -e 'tc'
}

# _adb_shell SERIAL CMD runs one read-only shell command on SERIAL.
_adb_shell() {
  "$ADB" -s "$1" shell "$2" </dev/null 2>/dev/null | tr -d '\r'
}

_adb_ready() {
  [[ -x "$ADB" ]] || command -v "$ADB" >/dev/null 2>&1
}

# find_tablet prints the serial of the one attached SM-X200.
# Exit: 0 found, 1 none attached, 2 several attached, 3 adb unavailable.
# Other devices are only asked for their model.
find_tablet() {
  _adb_ready || return 3
  local serial model found=()
  while read -r serial state; do
    [[ "$state" == "device" ]] || continue
    model=$(_adb_shell "$serial" "getprop ro.product.model")
    [[ "$model" == "$TABLET_MODEL" ]] && found+=("$serial")
  done < <("$ADB" devices 2>/dev/null | tr -d '\r' | tail -n +2)
  (( ${#found[@]} == 0 )) && return 1
  (( ${#found[@]} > 1 )) && return 2
  printf '%s\n' "${found[0]}"
}

_version() {
  local raw="$1"
  raw="${raw#*versionName=}"
  printf '%s' "${raw%% *}"
}

_onoff() {
  case "$1" in 1) printf 'on' ;; 0) printf 'off' ;; *) printf 'unknown' ;; esac
}

# tablet_facts SERIAL prints key=value facts about the tablet. Refuses (exit 1)
# any device that is not an SM-X200 after asking only for its model. Never
# prints the serial.
tablet_facts() {
  local s="$1" model locked show private timeout
  model=$(_adb_shell "$s" "getprop ro.product.model")
  [[ "$model" == "$TABLET_MODEL" ]] || { echo "not an $TABLET_MODEL: refusing" >&2; return 1; }

  printf 'model=%s\n' "$model"
  printf 'android=%s\n' "$(_adb_shell "$s" "getprop ro.build.version.release")"
  printf 'security_patch=%s\n' "$(_adb_shell "$s" "getprop ro.build.version.security_patch")"
  printf 'build=%s\n' "$(_adb_shell "$s" "getprop ro.build.display.id")"

  locked=$(_adb_shell "$s" "getprop ro.boot.flash.locked")
  case "$locked" in 1) locked=yes ;; 0) locked=no ;; *) locked=unknown ;; esac
  printf 'bootloader_locked=%s\n' "$locked"
  printf 'verified_boot=%s\n' "$(_adb_shell "$s" "getprop ro.boot.verifiedbootstate")"
  printf 'oem_unlocking=%s\n' "$(_onoff "$(_adb_shell "$s" "getprop sys.oem_unlock_allowed")")"
  printf 'wireless_debugging=%s\n' "$(_onoff "$(_adb_shell "$s" "settings get global adb_wifi_enabled")")"

  timeout=$(_adb_shell "$s" "settings get system screen_off_timeout")
  [[ "$timeout" =~ ^[0-9]+$ ]] && timeout=$((timeout / 1000)) || timeout=unknown
  printf 'screen_timeout_s=%s\n' "$timeout"

  timeout=$(_adb_shell "$s" "settings get secure lock_screen_lock_after_timeout")
  [[ "$timeout" =~ ^[0-9]+$ ]] && timeout=$((timeout / 1000)) || timeout=unknown
  printf 'lock_after_s=%s\n' "$timeout"

  show=$(_adb_shell "$s" "settings get secure lock_screen_show_notifications")
  private=$(_adb_shell "$s" "settings get secure lock_screen_allow_private_notifications")
  if [[ "$show" == 0 || "$private" == 0 ]]; then private=hidden
  elif [[ "$private" == 1 ]]; then private=shown
  else private=unknown; fi
  printf 'lockscreen_private_content=%s\n' "$private"

  printf 'chrome_version=%s\n' "$(_version "$(_adb_shell "$s" "dumpsys package com.android.chrome | grep -m1 versionName=")")"
  printf 'webview_version=%s\n' "$(_version "$(_adb_shell "$s" "dumpsys package com.google.android.webview | grep -m1 versionName=")")"
  printf 'play_store_version=%s\n' "$(_version "$(_adb_shell "$s" "dumpsys package com.android.vending | grep -m1 versionName=")")"
}

# notes_set KEY VALUE stores a redacted, single-line value in $NOTES_STATE.
notes_set() {
  local key="$1" value tmp
  value=$(redact "${2//$'\n'/ / }")
  mkdir -p "$(dirname "$NOTES_STATE")"
  touch "$NOTES_STATE"
  tmp=$(mktemp)
  grep -v "^${key}=" "$NOTES_STATE" > "$tmp" || true
  printf '%s=%s\n' "$key" "$value" >> "$tmp"
  mv "$tmp" "$NOTES_STATE"
}

# notes_reset forgets every saved answer, so each run records a fresh test.
notes_reset() {
  rm -f "$NOTES_STATE"
}

# notes_get KEY prints the stored value, or nothing.
notes_get() {
  [[ -f "$NOTES_STATE" ]] || return 0
  local line
  line=$(grep "^${1}=" "$NOTES_STATE" | tail -n1) || return 0
  printf '%s' "${line#*=}"
}

# lock_down_reasons prints one line per reason the lock-down criterion fails,
# judged from the saved notes. No output means it passes.
lock_down_reasons() {
  local t oem
  [[ "$(notes_get lock_confirmed)" == yes ]] || echo "screen lock, auto-lock or notification privacy not confirmed"
  oem=$(notes_get oem_unlocking)
  oem="${oem#"${oem%%[![:space:]]*}"}"
  oem="${oem%"${oem##*[![:space:]]}"}"
  [[ "${oem,,}" == on || "${oem,,}" == yes ]] && echo "OEM unlocking is on"
  [[ "$(notes_get bootloader_locked)" == no ]] && echo "bootloader is unlocked"
  if [[ "$(notes_get usb_debugging_after)" != off || "$(notes_get wireless_debugging)" == on ]]; then
    echo "debugging still on"
  fi
  [[ "$(notes_get lockscreen_private_content)" == shown ]] && echo "lock screen shows notification content"
  t=$(notes_get screen_timeout_s)
  [[ "$t" =~ ^[0-9]+$ ]] && (( t > 60 )) && echo "screen timeout is ${t}s"
  t=$(notes_get lock_after_s)
  [[ "$t" =~ ^[0-9]+$ ]] && (( t > 30 )) && echo "auto-lock delay is ${t}s"
  return 0
}

CRITERIA=(crit_updates crit_lock crit_t3 crit_input crit_baseline)
declare -A CRITERION_LABEL=(
  [crit_updates]="Updates applied (Samsung, Google Play system, Chrome, WebView, Play apps)"
  [crit_lock]="Lock screen, OEM unlocking and debugging locked down"
  [crit_t3]="T3 Code reaches sign-in"
  [crit_input]="Touch and keyboard input verified"
  [crit_baseline]="Optional apps left unchanged for the performance baseline"
)

_field() {
  local v; v=$(notes_get "$2")
  printf '| %s | %s |\n' "$1" "${v:-not recorded}"
}

# render_notes prints the markdown test notes from $NOTES_STATE.
render_notes() {
  local all_pass=1 k v
  printf '# Issue #1 test notes: Prepare locked One UI\n\n'
  # shellcheck disable=SC2016 # backticks are markdown, not expansion
  printf 'Results for [issue #1](https://github.com/erroldee1984/TabA8project/issues/1), recorded by `scripts/issue-1-prepare-tablet.sh`. Identifiers, account details and codes are redacted.\n\n'

  printf '## Device\n\n| Item | Value |\n| --- | --- |\n'
  _field "Date" date
  _field "Device model" model
  _field "Android version" android
  _field "Android security patch" security_patch
  _field "Build number" build
  _field "Google Play system update" play_system_update
  _field "Bootloader locked" bootloader_locked
  _field "Verified boot" verified_boot
  _field "OEM unlocking" oem_unlocking
  _field "Wireless debugging" wireless_debugging
  _field "USB debugging after the test" usb_debugging_after
  _field "Old apps restored" apps_restored
  _field "Screen timeout (seconds)" screen_timeout_s
  _field "Auto-lock delay (seconds)" lock_after_s
  _field "Lock-screen private content" lockscreen_private_content
  _field "Chrome" chrome_version
  _field "Android System WebView" webview_version
  _field "Play Store" play_store_version
  _field "T3 client" t3_client
  _field "Reason for that client" t3_reason
  _field "Physical keyboard" keyboard
  _field "Facts read over ADB" adb_checked

  printf '\n## Acceptance criteria\n\n'
  for k in "${CRITERIA[@]}"; do
    v=$(notes_get "$k")
    if [[ "$v" == pass ]]; then printf -- '- [x] %s\n' "${CRITERION_LABEL[$k]}"
    else all_pass=0; printf -- '- [ ] %s%s\n' "${CRITERION_LABEL[$k]}" "${v:+ ($v)}"; fi
    v=$(notes_get "${k}_note")
    [[ -n "$v" ]] && printf '  - %s\n' "$v"
  done

  printf '\n'
  if (( all_pass )); then printf '**Result:** pass\n'
  else printf '**Result:** not yet passing\n'; fi
}
