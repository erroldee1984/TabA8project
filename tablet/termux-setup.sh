#!/usr/bin/env bash
# Issue #3: set up the Linux workspace on the Tab A8, run in Termux.
# https://github.com/erroldee1984/TabA8project/issues/3
#
#   bash termux-setup.sh preflight   check architecture, Termux source and free space
#   bash termux-setup.sh install     preflight, then install the Node 24 guest (re-runnable)
#   bash termux-setup.sh backup      archive the guest and bundle the workspace to shared storage
#
# install sets up:
#   - the Termux packages proot-distro, git, nano, curl
#   - a PRoot-Distro guest "webdev" from the official node:24-bookworm-slim image
#   - taba8-check (workspace-check.sh), taba8-nextjs (nextjs-sqlite-check.sh), taba8-agy (antigravity-trial.sh), taba8-handoff (git-handoff.sh) and taba8-datasource (data-source-check.sh) inside the guest, plus a Termux copy of taba8-check for the fallback
#   - a `webdev` command that logs in to the guest as the normal node user

set -euo pipefail

GUEST="webdev"
IMAGE="node:24-bookworm-slim"
MIN_FREE_KB=$((4 * 1024 * 1024))
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECKER="$HERE/workspace-check.sh"
NEXTJS_CHECKER="$HERE/nextjs-sqlite-check.sh"
AGY_CHECKER="$HERE/antigravity-trial.sh"
HANDOFF="$HERE/git-handoff.sh"
DATASOURCE_CHECKER="$HERE/data-source-check.sh"
RESULTS="$HOME/taba8-issue-3-results.md"

FAILED=0
pass()  { printf '  PASS %s\n' "$1"; }
flunk() { printf '  FAIL %s\n' "$1"; FAILED=1; }

usage() { sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

preflight() {
  local arch free
  printf 'Preflight\n'
  arch=$(uname -m)
  if [[ "$arch" == aarch64 ]]; then pass "architecture: $arch"
  else flunk "architecture: $arch (expected aarch64; check the device and Termux build)"; fi

  case "${TERMUX_APK_RELEASE:-}" in
    F_DROID) pass "Termux source: F_DROID" ;;
    "") flunk "Termux source: not running in Termux" ;;
    *) flunk "Termux source: $TERMUX_APK_RELEASE (install Termux and its add-ons from F-Droid)" ;;
  esac

  free=$(df -Pk "$HOME" | awk 'NR == 2 {print $4}')
  if [[ "$free" =~ ^[0-9]+$ ]] && (( free >= MIN_FREE_KB )); then
    pass "free space: $((free / 1024 / 1024)) GiB"
  else
    flunk "free space: ${free:-unknown} KiB (need at least 4 GiB)"
  fi
  (( ! FAILED ))
}

# fail_step NAME: report the failing step, keep it in the results, suggest the fallback.
fail_step() {
  printf '\nFailed step: %s\n' "$1"
  printf '\n## install: FAIL\n\n- Date: %s\n- Failed step: %s\n' "$(date '+%F %H:%M')" "$1" >> "$RESULTS"
  cat <<'EOF'
The Linux workspace isn't ready. Until it is, test offline editing with
native Termux Git and nano:

  taba8-check first-run --fallback

The fallback needs Termux's git, nano and curl: pkg install git nano curl
Keep the Linux workspace test open in issue #3 until it passes.
EOF
  if [[ "$1" == "install the Node 24 guest" ]]; then
    printf '\nIf the image name was rejected, update proot-distro (pkg upgrade proot-distro)\nand check proot-distro install --help for OCI image support.\n'
  fi
  exit 1
}

# step NAME CMD...: run one install step, stopping with its name on failure.
step() {
  local name="$1"; shift
  printf '\n▸ %s\n' "$name"
  "$@" || fail_step "$name"
}

guest_installed() {
  grep -qx "$GUEST" < <(proot-distro list -q 2>/dev/null)
}

install_guest() {
  if guest_installed; then
    printf '  %s already installed, keeping it\n' "$GUEST"
  else
    proot-distro install "$IMAGE" --name "$GUEST"
  fi
}

# Runs under `step`'s ||, where set -e is off, so each command is chained.
install_launcher() {
  install -m 755 "$CHECKER" "$PREFIX/bin/taba8-check" &&
    printf '#!%s/bin/sh\nexec proot-distro login %s --user node "$@"\n' "$PREFIX" "$GUEST" > "$PREFIX/bin/webdev" &&
    chmod 755 "$PREFIX/bin/webdev"
}

install_all() {
  preflight || { printf '\nFix the preflight failures before installing.\n'; exit 1; }
  # The fallback checker goes first so it exists even if pkg fails.
  step "install the fallback checker and webdev launcher" install_launcher
  step "update Termux packages" pkg upgrade -y -o Dpkg::Options::=--force-confnew
  step "install Termux packages" pkg install -y proot-distro git nano curl
  step "install the Node 24 guest" install_guest
  step "prepare the guest tools" proot-distro login "$GUEST" -- \
    bash -c 'apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git nano less'
  step "copy the checker into the guest" proot-distro login "$GUEST" -- \
    bash -c 'cat > /usr/local/bin/taba8-check && chmod 755 /usr/local/bin/taba8-check' < "$CHECKER"
  step "copy the Next.js checker into the guest" proot-distro login "$GUEST" -- \
    bash -c 'cat > /usr/local/bin/taba8-nextjs && chmod 755 /usr/local/bin/taba8-nextjs' < "$NEXTJS_CHECKER"
  step "copy the Antigravity trial checker into the guest" proot-distro login "$GUEST" -- \
    bash -c 'cat > /usr/local/bin/taba8-agy && chmod 755 /usr/local/bin/taba8-agy' < "$AGY_CHECKER"
  step "copy the Git handoff command into the guest" proot-distro login "$GUEST" -- \
    bash -c 'cat > /usr/local/bin/taba8-handoff && chmod 755 /usr/local/bin/taba8-handoff' < "$HANDOFF"
  step "copy the data-source checker into the guest" proot-distro login "$GUEST" -- \
    bash -c 'cat > /usr/local/bin/taba8-datasource && chmod 755 /usr/local/bin/taba8-datasource' < "$DATASOURCE_CHECKER"
  step "check the guest tools" proot-distro login "$GUEST" --user node -- taba8-check tools
  cat <<'EOF'

The workspace is ready. Next:

  webdev                  log in to the guest as the node user
  taba8-check first-run   inside the guest: offline edit and commit test

After restarting the tablet, run `webdev` and then `taba8-check verify`.
EOF
}

# bundle_ok FILE: git needs a repository to verify a bundle, so use a throwaway bare one.
bundle_ok() {
  local scratch ok=1
  scratch=$(mktemp -d)
  git init -q --bare "$scratch" && git -C "$scratch" bundle verify -q "$1" >/dev/null 2>&1 && ok=0
  rm -rf "$scratch"
  return "$ok"
}

# guest_has_no_token: fails closed, so a guest that can't answer also stops the backup.
guest_has_no_token() {
  [[ "$(proot-distro login "$GUEST" --user node -- \
    bash -c 'compgen -G "$HOME/.config/taba8/handoff-*.credentials" >/dev/null || echo none')" == *none* ]]
}

backup() {
  local shared="$HOME/storage/shared" dir stamp bundle_saved=0
  if [[ ! -d "$shared" ]]; then
    printf 'Shared storage is not set up. Run termux-setup-storage, allow access, then try again.\n' >&2
    exit 1
  fi
  if ! guest_installed; then
    printf 'No %s guest to back up. Run termux-setup.sh install first.\n' "$GUEST" >&2
    exit 1
  fi
  if ! guest_has_no_token; then
    cat >&2 <<'EOM'
The guest has a saved access token, or could not be checked. The backup goes to
shared storage, where other apps may read it. Delete the token first:

  webdev
  taba8-handoff forget

Then exit and run the backup again. taba8-handoff token saves a new one later.
EOM
    exit 1
  fi
  dir="$shared/Documents/taba8-backups"
  stamp=$(date +%Y%m%d-%H%M%S)
  mkdir -p "$dir"
  printf 'Bundling the workspace repository\n'
  if proot-distro login "$GUEST" --user node -- \
      bash -c 'cd "$HOME/tab-a8-workspace" && git bundle create - --all' > "$dir/tab-a8-workspace-$stamp.bundle"; then
    # The bundle streams through proot-distro's stdout, so check nothing else got mixed in.
    if bundle_ok "$dir/tab-a8-workspace-$stamp.bundle"; then
      bundle_saved=1
      printf '  wrote %s\n' "$dir/tab-a8-workspace-$stamp.bundle"
    else
      rm -f "$dir/tab-a8-workspace-$stamp.bundle"
      printf '  the bundle failed verification, so it was removed; the full guest archive below still has the repo\n'
    fi
  else
    rm -f "$dir/tab-a8-workspace-$stamp.bundle"
    printf '  no workspace repository to bundle yet\n'
  fi
  printf 'Archiving the %s guest (close other guest sessions for an exact copy)\n' "$GUEST"
  proot-distro backup "$GUEST" -o "$dir/$GUEST-$stamp.tar.gz"
  cat <<EOF

Backups are in Documents/taba8-backups on the tablet's shared storage.
Copy them off the tablet before clearing Termux data or uninstalling it.

Restore the whole guest:   proot-distro restore $dir/$GUEST-$stamp.tar.gz
EOF
  if (( bundle_saved )); then
    printf 'Restore just the repo:     git clone %s/tab-a8-workspace-%s.bundle tab-a8-workspace\n' "$dir" "$stamp"
  fi
}

case "${1:-}" in
  preflight) preflight ;;
  install) install_all ;;
  backup) backup ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
