#!/usr/bin/env bash
# Issue #9: verify previewing an Expo app on the Tab A8 from Metro on the home PC.
# https://github.com/erroldee1984/TabA8project/issues/9
#
# Run on the home PC:
#
#   scripts/issue-9-expo-preview.sh preflight DIR
#                     verify DIR is an Expo project, report SDK version and client
#                     hint (Expo Go vs development build), and note WSL2 networking
#   scripts/issue-9-expo-preview.sh check-metro [URL]
#                     verify Metro responds packager-status:running on a loopback URL
#                     (default http://127.0.0.1:8081/status), independent of T3 Connect
#   scripts/issue-9-expo-preview.sh record-preview
#                     record client used, network mode, live-reload + touch confirmation,
#                     and close/reopen reconnect confirmation (redacted)
#
# Results go to ~/taba8-issue-9-results.md without project names, IPs, URLs or codes.

set -euo pipefail

RESULTS="$HOME/taba8-issue-9-results.md"
DEFAULT_METRO_URL="http://127.0.0.1:8081/status"

STEP=""
RESULT_LINES=()
pass() { RESULT_LINES+=("PASS $1"); printf '  PASS %s\n' "$1"; }
note() { RESULT_LINES+=("NOTE $1"); printf '  NOTE %s\n' "$1"; }
say()  { printf '\n▸ %s\n' "$1"; }

usage() { sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
bad_usage() { printf '%s\n\n' "$1" >&2; usage >&2; exit 2; }

record() {
  local line
  {
    printf '\n## %s: %s\n\n- Date: %s\n' "$STEP" "$1" "$(date '+%F %H:%M')"
    for line in "${RESULT_LINES[@]}"; do printf -- '- %s\n' "$line"; done
  } >> "$RESULTS"
  printf '\n%s: %s. Results appended to %s\n' "$STEP" "$1" "$RESULTS"
}

die() {
  RESULT_LINES+=("FAIL $1"); printf '  FAIL %s\n' "$1"
  if [[ -n "${2:-}" ]]; then printf '       %s\n' "$2"; fi
  record FAIL
  exit 1
}

redact_line() {
  node -e '
    let s = process.argv[1] || "";
    s = s.replace(/\b(?:exp|https?):\/\/[^\s]+/gi, "[redacted-url]");
    s = s.replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, "[redacted-email]");
    s = s.replace(/\b(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?\b/g, "[redacted-ip]");
    s = s.replace(/\b(?:[0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4}\b/g, "[redacted-ip]");
    s = s.replace(/\b\d{6}\b/g, "[redacted-code]");
    s = s.replace(/\s+/g, " ").trim();
    process.stdout.write(s);
  ' "$1"
}

require_loopback_url() {
  local url="${1:-}"
  [[ "$url" =~ ^http://(127\.0\.0\.1|localhost)(:[0-9]+)?(/.*)?$ ]] ||
    bad_usage "Metro URL must be a local loopback URL (http://127.0.0.1:8081/status or http://localhost:8081/status)"
}

cmd_preflight() {
  STEP=preflight
  (( $# == 1 )) || bad_usage "Usage: scripts/issue-9-expo-preview.sh preflight DIR"
  local dir="$1" pkg="$1/package.json" parsed="" expo_ver="" has_dev_client=""
  [[ -d "$dir" && -f "$pkg" ]] ||
    die "expo: package.json not found in project directory" "Point to an Expo project directory containing package.json."

  say "Checking Expo project metadata"
  if ! parsed=$(node -e '
    const fs = require("node:fs");
    const p = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    const deps = Object.assign({}, p.dependencies, p.devDependencies);
    const expo = typeof deps.expo === "string" ? deps.expo.trim() : "";
    const devClient = typeof deps["expo-dev-client"] === "string" ? "yes" : "no";
    if (!expo) process.exit(2);
    process.stdout.write(expo + "\t" + devClient);
  ' "$pkg" 2>/dev/null); then
    die "expo: no expo dependency found in package.json" "Choose an Expo project (with expo in dependencies) before starting Metro."
  fi

  IFS=$'\t' read -r expo_ver has_dev_client <<< "$parsed"
  pass "expo: $expo_ver"
  if [[ "$has_dev_client" == "yes" ]]; then
    pass "client-hint: development build (expo-dev-client present)"
  else
    pass "client-hint: Expo Go"
  fi

  if [[ -r /proc/version ]] && grep -qi microsoft /proc/version 2>/dev/null; then
    note "network: WSL2 detected; use mirrored networking/LAN forwarding or npx expo start --tunnel if the tablet cannot reach WSL2 directly"
  else
    note "network: keep both PC and tablet on the same trusted Wi-Fi network; keep native builds on the PC"
  fi

  record PASS
}

cmd_check_metro() {
  STEP=metro
  (( $# <= 1 )) || bad_usage "Usage: scripts/issue-9-expo-preview.sh check-metro [URL]"
  local url="${1:-$DEFAULT_METRO_URL}" body=""
  require_loopback_url "$url"
  say "Checking local Metro packager status"
  command -v curl >/dev/null 2>&1 || die "metro: curl is not installed"
  body=$(curl -fsS --max-time 5 "$url" 2>/dev/null) ||
    die "metro: local Metro status endpoint did not respond with HTTP 200" "Start Metro on the PC first (for example: npx expo start)."
  body="${body//$'\r'/}"
  body="${body//$'\n'/}"
  [[ "$body" == "packager-status:running" ]] ||
    die "metro: unexpected status response (expected packager-status:running)" "Confirm Metro is running on this port and not another dev server."
  pass "metro: packager-status:running (verified independently of T3 Connect)"
  record PASS
}

cmd_record_preview() {
  STEP=preview
  (( $# == 0 )) || bad_usage "Usage: scripts/issue-9-expo-preview.sh record-preview"
  local client_raw="" client_label="" version_raw="" version_clean="" net_raw="" net_label="" live_ok="" recon_ok=""
  say "Recording on-tablet Expo preview verification"

  printf 'Which client opened the preview? [expo-go / dev-build]: '
  read -r client_raw || true
  case "${client_raw,,}" in
    expo-go|expogo|"expo go") client_label="Expo Go" ;;
    dev-build|devbuild|"dev build"|"development build") client_label="development build" ;;
    *) die "client: unrecognized client choice" "Enter expo-go or dev-build." ;;
  esac

  printf 'Client version or build label (optional, e.g. 2.32.19): '
  read -r version_raw || true
  version_clean=$(redact_line "$version_raw")
  if [[ -n "$version_clean" ]]; then
    pass "client: $client_label ($version_clean)"
  else
    pass "client: $client_label"
  fi

  printf 'Network connection mode? [lan / tunnel]: '
  read -r net_raw || true
  case "${net_raw,,}" in
    lan) net_label="LAN (same trusted network)" ;;
    tunnel) net_label="tunnel (same trusted network; WSL2/LAN fallback)" ;;
    *) die "network: unrecognized network mode" "Enter lan or tunnel." ;;
  esac
  pass "network: $net_label"

  printf 'Did a visible edit on the PC appear on the tablet and did touch interaction work? [y/N] '
  read -r live_ok || true
  [[ "$live_ok" =~ ^[Yy] ]] || die "live-reload: PC edit or touch interaction was not confirmed on the tablet"
  pass "live-reload: PC edit appeared on tablet and touch interaction worked"

  printf 'After closing and reopening the preview on the tablet, did it reconnect cleanly? [y/N] '
  read -r recon_ok || true
  [[ "$recon_ok" =~ ^[Yy] ]] || die "reconnect: preview did not reconnect cleanly after closing and reopening"
  pass "reconnect: preview reconnected after closing and reopening"

  record PASS
}

main() {
  local cmd="${1:-}"
  (( $# )) && shift
  case "$cmd" in
    preflight) cmd_preflight "$@" ;;
    check-metro) cmd_check_metro "$@" ;;
    record-preview) cmd_record_preview "$@" ;;
    -h|--help) usage ;;
    *) usage >&2; exit 2 ;;
  esac
}
main "$@"
