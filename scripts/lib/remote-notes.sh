#!/usr/bin/env bash
# Helpers for the issue #2 remote access wizard: redact host addresses,
# pairing links, identifiers and codes, keep test state and render notes.
#
# Source this file; it defines functions only.

: "${NOTES_STATE:=${XDG_STATE_HOME:-$HOME/.local/state}/taba8/issue-2.state}"

# redact_remote TEXT masks URLs (including pairing links), emails, UUIDs,
# IPv4/IPv6 addresses, private/local/tailnet hostnames, Samsung-style serials,
# hyphenated alphanumeric codes and standalone codes of 6+ digits.
# Dates, version numbers, durations and the SM-X200 model survive.
redact_remote() {
  printf '%s' "$1" | sed -E \
    -e 's#([Hh][Tt][Tt][Pp][Ss]?|[Ww][Ss][Ss]?)://[^[:space:]]*[^[:space:].,;)]#[redacted-url]#g' \
    -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[redacted-email]/g' \
    -e ':u' -e 's/(^|[^0-9A-Fa-f-])[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}([^0-9A-Fa-f-]|$)/\1[redacted-id]\2/g' -e 'tu' \
    -e 's/\[([0-9A-Fa-f]*:)+(([0-9]{1,3}\.){3}[0-9]{1,3}|[0-9A-Fa-f]+|:)\](:[0-9]+)?/[redacted-ip]/g' \
    -e ':m' -e 's/(^|[^0-9A-Fa-f:])(([0-9A-Fa-f]{1,4}:){1,7}:[0-9A-Fa-f:]*|::([0-9A-Fa-f:]*:)?|([0-9A-Fa-f]{1,4}:){3,7})([0-9]{1,3}\.){3}[0-9]{1,3}(:[0-9]+)?(%[A-Za-z0-9._-]+)?([^0-9A-Fa-f:]|$)/\1[redacted-ip]\9/g' -e 'tm' \
    -e ':v' -e 's/(^|[^0-9A-Fa-f:])(([0-9A-Fa-f]{1,4}:){1,7}:[0-9A-Fa-f:]*|::[0-9A-Fa-f:]+|([0-9A-Fa-f]{1,4}:){3,7}[0-9A-Fa-f]{1,4})(%[A-Za-z0-9._-]+)?([^0-9A-Fa-f:]|$)/\1[redacted-ip]\6/g' -e 'tv' \
    -e ':i' -e 's/(^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}(:[0-9]+)?([^0-9.]|\.[^A-Za-z0-9]|\.$|$)/\1[redacted-ip]\4/g' -e 'ti' \
    -e ':n' -e 's/(^|[^A-Za-z0-9.-])[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.([Ll][Oo][Cc][Aa][Ll]|[Ll][Aa][Nn]|[Hh][Oo][Mm][Ee]\.[Aa][Rr][Pp][Aa]|[Tt][Ss]\.[Nn][Ee][Tt]|[Ii][Nn][Tt][Ee][Rr][Nn][Aa][Ll])(:[0-9]+)?([^A-Za-z0-9.]|\.[^A-Za-z0-9]|\.$|$)/\1[redacted-host]\5/g' -e 'tn' \
    -e ':s' -e 's/(^|[^A-Za-z0-9])R[0-9][A-Z0-9]{9}([^A-Za-z0-9]|$)/\1[redacted-serial]\2/g' -e 'ts' \
    -e ':h' -e 's/(^|[^A-Za-z0-9])[A-Z0-9]{3,}(-[A-Z0-9]{3,})+([^A-Za-z0-9]|$)/\1[redacted-code]\3/g' -e 'th' \
    -e ':c' -e 's/(^|[^A-Za-z0-9.])[0-9]{6,}([^A-Za-z0-9.]|\.[^A-Za-z0-9]|\.$|$)/\1[redacted-code]\2/g' -e 'tc'
}

# remote_notes_set KEY VALUE stores a redacted, single-line value in $NOTES_STATE.
remote_notes_set() {
  local key="$1" value tmp
  value=$(redact_remote "${2//$'\n'/ / }")
  mkdir -p "$(dirname "$NOTES_STATE")"
  touch "$NOTES_STATE"
  tmp=$(mktemp)
  grep -v "^${key}=" "$NOTES_STATE" > "$tmp" || true
  printf '%s=%s\n' "$key" "$value" >> "$tmp"
  mv "$tmp" "$NOTES_STATE"
}

# remote_notes_reset forgets every saved answer, so each run records a fresh test.
remote_notes_reset() {
  rm -f "$NOTES_STATE"
}

# remote_notes_get KEY prints the stored value, or nothing.
remote_notes_get() {
  [[ -f "$NOTES_STATE" ]] || return 0
  local line
  line=$(grep "^${1}=" "$NOTES_STATE" | tail -n1) || return 0
  printf '%s' "${line#*=}"
}

_trim_lower() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "${s,,}"
}

# remote_record_reasons prints one line per missing required summary field.
# No output means the recorded-notes criterion passes.
remote_record_reasons() {
  local client transition reconnect
  client=$(_trim_lower "$(remote_notes_get t3_client)")
  transition=$(remote_notes_get network_transition)
  reconnect=$(remote_notes_get reconnect_result)

  [[ -n "$client" ]] || echo "T3 client used was not recorded"
  [[ -n "$transition" ]] || echo "network transition was not recorded"
  [[ -n "$reconnect" ]] || echo "reconnect result was not recorded"
  return 0
}

REMOTE_CRITERIA=(crit_host crit_approval crit_home_preview crit_reconnect crit_notes)
declare -A REMOTE_CRITERION_LABEL=(
  [crit_host]="T3 Connect enabled on the host with device approval required and host kept awake"
  [crit_approval]="Tablet signed in, approval code compared privately, environments checked and revoke path confirmed"
  [crit_home_preview]="Harmless task and dev server run on the PC; tablet interacts with thread and preview without port forwarding"
  [crit_reconnect]="Switched from home Wi-Fi to mobile hotspot, locked 5+ minutes, reopened same thread and preview with no duplicate task"
  [crit_notes]="Client, network transition and reconnect result recorded without host addresses, pairing links, identifiers or codes"
)

_remote_field() {
  local v; v=$(remote_notes_get "$2")
  printf '| %s | %s |\n' "$1" "${v:-not recorded}"
}

# render_remote_notes prints the markdown test notes from $NOTES_STATE.
render_remote_notes() {
  local all_pass=1 k v
  printf '# Issue #2 test notes: Use T3 Code away from home\n\n'
  # shellcheck disable=SC2016 # backticks are markdown, not expansion
  printf 'Results for [issue #2](https://github.com/erroldee1984/TabA8project/issues/2), recorded by `scripts/issue-2-t3-remote.sh`. Host addresses, pairing links, identifiers and codes are redacted.\n\n'

  printf '## Session\n\n| Item | Value |\n| --- | --- |\n'
  _remote_field "Date" date
  _remote_field "Device model" model
  _remote_field "T3 client" t3_client
  _remote_field "Reason for that client" t3_reason
  _remote_field "Host mode" host_mode
  _remote_field "Approval required for new devices" approval_required
  _remote_field "Host stayed awake" host_awake
  _remote_field "Accessible environments reviewed" environments_checked
  _remote_field "Revoke location confirmed" revoke_confirmed
  _remote_field "Preview server check" preview_server_check
  _remote_field "Public port forwarding used" port_forwarding_used
  _remote_field "Network transition" network_transition
  _remote_field "Lock duration" lock_duration
  _remote_field "Reconnect result" reconnect_result

  printf '\n## Acceptance criteria\n\n'
  for k in "${REMOTE_CRITERIA[@]}"; do
    v=$(remote_notes_get "$k")
    if [[ "$v" == pass ]]; then printf -- '- [x] %s\n' "${REMOTE_CRITERION_LABEL[$k]}"
    else all_pass=0; printf -- '- [ ] %s%s\n' "${REMOTE_CRITERION_LABEL[$k]}" "${v:+ ($v)}"; fi
    v=$(remote_notes_get "${k}_note")
    [[ -n "$v" ]] && printf '  - %s\n' "$v"
  done

  printf '\n'
  if (( all_pass )); then printf '**Result:** pass\n'
  else printf '**Result:** not yet passing\n'; fi
}
