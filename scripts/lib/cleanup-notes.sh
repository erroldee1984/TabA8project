#!/usr/bin/env bash
# Helpers for the issue #5 One UI cleanup wizard: compute medians of three
# timing runs, guard protected Android/One UI/Play packages, keep redacted
# state and change logs, and render comparable before/after markdown notes.
#
# Source this file; it defines functions only.

: "${NOTES_STATE:=${XDG_STATE_HOME:-$HOME/.local/state}/taba8/issue-5.state}"

_CLEANUP_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=remote-notes.sh
source "$_CLEANUP_LIB_DIR/remote-notes.sh"

# redact_cleanup TEXT reuses redact_remote so URLs, emails, IPs, UUIDs,
# hostnames, serials and codes are masked while timings and package names survive.
redact_cleanup() {
  redact_remote "$1"
}

# median3 A B C prints the numeric median of three non-negative numbers
# (optional trailing "s" is stripped). Exits 1 if any argument is invalid.
median3() {
  (( $# == 3 )) || return 1
  local vals=() v
  for v in "$1" "$2" "$3"; do
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    v="${v%s}"
    [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]] || return 1
    vals+=("$v")
  done
  printf '%s\n' "${vals[@]}" | LC_ALL=C sort -n | sed -n '2p'
}

# is_protected_package NAME returns 0 if NAME matches a protected Android,
# One UI, Google Play, WebView, input, certificate, networking or update
# service that must never be disabled or removed.
is_protected_package() {
  local p="${1#"${1%%[![:space:]]*}"}"
  p="${p%"${p##*[![:space:]]}"}"
  p="${p,,}"
  case "$p" in
    android|\
    com.android.systemui|\
    com.android.settings|\
    com.android.vending|\
    com.android.documentsui|\
    com.android.packageinstaller|\
    com.android.permissioncontroller|\
    com.android.certinstaller|\
    com.android.networkstack*|\
    com.android.providers.*|\
    com.google.android.gms|\
    com.google.android.gsf|\
    com.google.android.webview|\
    com.google.android.packageinstaller|\
    com.google.android.documentsui|\
    com.google.android.permissioncontroller|\
    com.google.android.networkstack*|\
    com.google.android.providers.*|\
    com.google.android.inputmethod.*|\
    com.sec.android.app.launcher|\
    com.sec.android.soagent|\
    com.samsung.android.honeyboard|\
    com.samsung.android.providers.*|\
    com.wssyncmldm|\
    "google play services"|\
    "google play store"|\
    "android system webview"|\
    "android system"|\
    "system ui"|\
    "one ui home"|\
    "settings"|\
    "samsung keyboard")
      return 0 ;;
    *) return 1 ;;
  esac
}

_changes_file() {
  printf '%s.changes' "$NOTES_STATE"
}

# cleanup_notes_reset clears saved answers and recorded app changes.
cleanup_notes_reset() {
  rm -f "$NOTES_STATE" "$(_changes_file)"
}

# cleanup_notes_set KEY VALUE delegates to remote_notes_set (redacted, single-line).
cleanup_notes_set() {
  remote_notes_set "$1" "$2"
}

# cleanup_notes_get KEY delegates to remote_notes_get.
cleanup_notes_get() {
  remote_notes_get "$1"
}

_sanitize_cell() {
  local v
  v=$(redact_cleanup "${1//$'\n'/ / }")
  printf '%s' "${v//|/\/}"
}

# cleanup_add_change NAME ACTION ORIGINAL_STATE UNDO_STEP [STATUS] appends one
# redacted change record to the changes file (default status: applied).
cleanup_add_change() {
  local cf
  cf=$(_changes_file)
  mkdir -p "$(dirname "$cf")"
  printf '| %s | %s | %s | %s | %s |\n' \
    "$(_sanitize_cell "${1:-unknown}")" \
    "$(_sanitize_cell "${2:-unknown}")" \
    "$(_sanitize_cell "${3:-unknown}")" \
    "$(_sanitize_cell "${4:-not recorded}")" \
    "$(_sanitize_cell "${5:-applied}")" >> "$cf"
}

# cleanup_set_final_status STATUS updates the final-status column of all
# recorded changes after retest and rollback verification.
cleanup_set_final_status() {
  local cf status tmp line prefix
  cf=$(_changes_file)
  [[ -f "$cf" ]] || return 0
  status=$(_sanitize_cell "$1")
  tmp=$(mktemp) || return 1
  if ! {
    while IFS= read -r line || [[ -n "$line" ]]; do
      if [[ "$line" == *"| "*" |" ]]; then
        prefix="${line%|*}"
        prefix="${prefix%|*}"
        printf '%s| %s |\n' "$prefix" "$status"
      else
        printf '%s\n' "$line"
      fi
    done < "$cf" > "$tmp"
  }; then
    rm -f "$tmp"
    return 1
  fi
  mv "$tmp" "$cf" || { rm -f "$tmp"; return 1; }
}

# cleanup_change_count prints how many change rows were recorded.
cleanup_change_count() {
  local cf
  cf=$(_changes_file)
  if [[ -f "$cf" ]]; then
    wc -l < "$cf" | tr -d ' '
  else
    printf '0'
  fi
}

CLEANUP_CRITERIA=(crit_baseline_timings crit_baseline_switches crit_changes crit_retest crit_rollback)
declare -A CLEANUP_CRITERION_LABEL=(
  [crit_baseline_timings]="Baseline timings recorded before disabling apps (median of 3 runs for T3 reopen and local save)"
  [crit_baseline_switches]="Baseline app-switching (5x T3/preview, 5x Termux/Chrome) and 5-minute lock recorded"
  [crit_changes]="Optional apps reviewed in small reversible groups with original state and undo step; protected services preserved"
  [crit_retest]="Restarted and repeated the same checks after changes (ADB verified and turned off if used)"
  [crit_rollback]="Rollback verified, regressions or non-improvements restored, and comparable before/after results reported"
)

_cleanup_field() {
  local v; v=$(cleanup_notes_get "$2")
  v="${v//|/\/}"
  printf '| %s | %s |\n' "$1" "${v:-not recorded}"
}

_compare_row() {
  local label="$1" before_key="$2" after_key="$3" b a
  b=$(cleanup_notes_get "$before_key")
  a=$(cleanup_notes_get "$after_key")
  b="${b//|/\/}"
  a="${a//|/\/}"
  printf '| %s | %s | %s |\n' "$label" "${b:-not recorded}" "${a:-not recorded}"
}

# render_cleanup_notes prints the markdown test notes from $NOTES_STATE.
render_cleanup_notes() {
  local all_pass=1 k v cf
  cf=$(_changes_file)
  printf '# Issue #5 test notes: Measure and reverse One UI cleanup\n\n'
  # shellcheck disable=SC2016 # backticks are markdown, not expansion
  printf 'Results for [issue #5](https://github.com/erroldee1984/TabA8project/issues/5), recorded by `scripts/issue-5-one-ui-cleanup.sh`. Identifiers, addresses and codes are redacted.\n\n'

  printf '## Test conditions\n\n| Item | Value |\n| --- | --- |\n'
  _cleanup_field "Date" date
  _cleanup_field "Device model" model
  _cleanup_field "Projects used" projects_used
  _cleanup_field "Network" network_used
  _cleanup_field "Screen layout" screen_layout
  _cleanup_field "Battery exception tried" battery_exception
  _cleanup_field "ADB used" adb_used
  _cleanup_field "Debugging off after test" debugging_off_after
  _cleanup_field "Rollback verified" rollback_verified
  _cleanup_field "What remains enabled" remains_enabled
  _cleanup_field "Outcome summary" outcome_summary

  printf '\n## Before and after\n\n| Check | Before | After |\n| --- | --- | --- |\n'
  _compare_row "Time to reopen T3 and interact" before_t3_reopen after_t3_reopen
  _compare_row "Switch T3 -> preview -> T3 five times" before_t3_switches after_t3_switches
  _compare_row "Switch Termux -> Chrome -> Termux five times" before_termux_switches after_termux_switches
  _compare_row "Save a local change and reload" before_local_save after_local_save
  _compare_row "Reopen after five minutes locked" before_lock_5m after_lock_5m

  printf '\n## Changes and undo steps\n\n'
  if [[ -s "$cf" ]]; then
    printf '| App or setting | Action | Original state | Undo step | Final status |\n'
    printf '| --- | --- | --- | --- | --- |\n'
    cat "$cf"
  else
    printf 'No optional apps or settings were changed (no-change outcome).\n'
  fi

  printf '\n## Acceptance criteria\n\n'
  for k in "${CLEANUP_CRITERIA[@]}"; do
    v=$(cleanup_notes_get "$k")
    if [[ "$v" == pass ]]; then printf -- '- [x] %s\n' "${CLEANUP_CRITERION_LABEL[$k]}"
    else all_pass=0; printf -- '- [ ] %s%s\n' "${CLEANUP_CRITERION_LABEL[$k]}" "${v:+ ($v)}"; fi
    v=$(cleanup_notes_get "${k}_note")
    [[ -n "$v" ]] && printf '  - %s\n' "$v"
  done

  printf '\n'
  if (( all_pass )); then printf '**Result:** pass\n'
  else printf '**Result:** not yet passing\n'; fi
}
