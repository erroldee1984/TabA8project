#!/usr/bin/env bash
# Issue #7: carry one small change from the PC to the Tab A8 and back through Git.
# https://github.com/erroldee1984/TabA8project/issues/7
#
# termux-setup.sh installs this inside the Linux guest as `taba8-handoff`.
# On the tablet (as the normal `node` user):
#
#   taba8-handoff start OWNER/REPO NAME [--package P] [--test T]
#                             clone (or update) ~/projects/REPO, create branch tablet/NAME
#                             from the default branch, install from the lockfile, run the check
#   taba8-handoff commit "MESSAGE"   run the check, review the diff, commit (works offline)
#   taba8-handoff push               push the branch and print the command for the PC
#   taba8-handoff token              replace this repository's access token
#   taba8-handoff forget             delete the saved access tokens from the tablet
#
# On the PC, inside its own clone:
#
#   bash git-handoff.sh receive BRANCH COMMIT [--package P] [--test T]
#                             fetch, compare the commit, show the diff, rerun the check
#
# --package picks one workspace package. --test limits the check to matching tests.
# Only the tablet commits to tablet/* branches. Pushes are never forced.
# Results go to ~/taba8-issue-7-results.md without repository, branch or file names.

set -euo pipefail

GIT_BASE="${TABA8_GIT_BASE:-https://github.com}"
PROJECTS="$HOME/projects"
TOKEN_DIR="$HOME/.config/taba8"
PROBE_URL="${TABA8_OFFLINE_PROBE:-https://github.com}"
PROBE_TIMEOUT="${TABA8_PROBE_TIMEOUT:-5}"
RESULTS="$HOME/taba8-issue-7-results.md"
export GIT_TERMINAL_PROMPT=0 COREPACK_ENABLE_DOWNLOAD_PROMPT=0

STEP=""
RESULT_LINES=()
pass() { RESULT_LINES+=("PASS $1"); printf '  PASS %s\n' "$1"; }
note() { RESULT_LINES+=("NOTE $1"); printf '  NOTE %s\n' "$1"; }
say()  { printf '\n▸ %s\n' "$1"; }

usage() { sed -n '2,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
bad_usage() { printf '%s\n\n' "$1" >&2; usage >&2; exit 2; }

record() {
  local line
  {
    printf '\n## %s: %s\n\n- Date: %s\n' "$STEP" "$1" "$(date '+%F %H:%M')"
    for line in "${RESULT_LINES[@]}"; do printf -- '- %s\n' "$line"; done
  } >> "$RESULTS"
  printf '\n%s: %s. Results appended to %s\n' "$STEP" "$1" "$RESULTS"
}

# die PUBLIC [DETAIL]: PUBLIC goes in the results, so it must not name the project.
# DETAIL is only shown on screen.
die() {
  RESULT_LINES+=("FAIL $1"); printf '  FAIL %s\n' "$1"
  if [[ -n "${2:-}" ]]; then printf '       %s\n' "$2"; fi
  record FAIL
  exit 1
}

# online returns 0 when the probe answers, 1 when offline, 2 when the probe can't tell.
online() {
  local rc=0
  command -v curl >/dev/null 2>&1 || return 2
  curl -sS --max-time "$PROBE_TIMEOUT" -o /dev/null "$PROBE_URL" 2>/dev/null || rc=$?
  case "$rc" in
    0) return 0 ;;
    5|6|7|28) return 1 ;;
    *) return 2 ;;
  esac
}
is_offline() { local rc=0; online || rc=$?; (( rc == 1 )); }

token_file() { printf '%s/handoff-%s.credentials' "$TOKEN_DIR" "${1//\//--}"; }

# save_token OWNER/REPO: read a fine-grained token without showing it.
save_token() {
  local token="" file
  file=$(token_file "$1")
  printf 'Paste the fine-grained token for this repository (nothing shows as you paste), then Enter: '
  read -rs token || true
  printf '\n'
  token="${token//[[:space:]]/}"
  [[ "$token" =~ ^github_pat_[A-Za-z0-9_]{20,}$ ]] ||
    die "token: not a fine-grained GitHub token" "It must start with github_pat_. Classic tokens (ghp_) reach every repository, so they are refused."
  (umask 077; mkdir -p "$TOKEN_DIR"; printf 'https://x-access-token:%s@github.com\n' "$token" > "$file")
  chmod 600 "$file"
}

# --- project tools -----------------------------------------------------------

PACKAGE=""; TEST=""; BRANCH=""; PUSHED=""
parse_options() {
  while (( $# )); do
    case "$1" in
      --package) PACKAGE="${2:-}"; [[ -n "$PACKAGE" ]] || bad_usage "--package needs a name"; shift 2 ;;
      --test) TEST="${2:-}"; [[ -n "$TEST" ]] || bad_usage "--test needs a name"; shift 2 ;;
      *) bad_usage "Unknown option: $1" ;;
    esac
  done
}

package_manager() {
  if [[ -f pnpm-lock.yaml ]]; then printf 'pnpm'
  elif [[ -f package-lock.json ]]; then printf 'npm'
  fi
}

# Corepack runs the exact pnpm version the project names; newer Node drops it.
# Its temporary shim lets the project's own scripts call `pnpm` too.
run_pnpm() {
  command -v corepack >/dev/null 2>&1 || { pnpm "$@"; return; }
  local shim rc=0
  shim=$(mktemp -d) || return
  { corepack enable --install-directory "$shim" pnpm && PATH="$shim:$PATH" pnpm "$@"; } || rc=$?
  rm -rf "$shim"
  return "$rc"
}

# check_node: compare this Node with .nvmrc, .node-version and engines.node.
check_node() {
  local out
  out=$(node -e '
    const fs = require("fs"), path = require("path");
    const semver = require(path.join(path.dirname(fs.realpathSync(process.execPath)), "../lib/node_modules/npm/node_modules/semver"));
    const read = f => { try { return fs.readFileSync(f, "utf8").trim() } catch { return "" } };
    const wanted = [read(".nvmrc"), read(".node-version"), (JSON.parse(read("package.json") || "{}").engines || {}).node];
    for (const w of wanted) if (w && semver.validRange(w) && !semver.satisfies(process.version, w)) { console.log(w); process.exit(3) }
  ' 2>/dev/null) || {
    [[ -n "$out" ]] && die "node: $(node --version) does not match the project" "The project asks for: $out"
    die "node: could not be compared with the project's version" "Node must be installed with its own npm."
  }
  pass "node: $(node --version) fits the project"
}

install_deps() {
  local pm failed="" filters=()
  pm=$(package_manager)
  say "Installing dependencies from the lockfile"
  case "$pm" in
    pnpm)
      [[ -n "$PACKAGE" ]] && filters=(--filter . --filter "$PACKAGE...")
      # Android blocks hard links, so copy files out of the pnpm store.
      run_pnpm install --frozen-lockfile --package-import-method=copy "${filters[@]}" || failed=pnpm ;;
    npm) npm ci || failed="npm ci" ;;
    *) die "install: no pnpm or npm lockfile in the project" ;;
  esac
  if [[ -n "$failed" ]]; then
    # The tree was clean before the install, so these changes are all its own.
    git checkout -q -- . && git clean -fdq
    die "install: $failed failed"
  fi
  pass "install: $pm, from the lockfile, on $(node -p 'process.platform + " " + process.arch')"
}

run_check() {
  local extra=()
  say "Running the check"
  # pnpm reports success when no package matches or a package has no tests.
  has_test_script || die "check: no test script to run" "${PACKAGE:-The project} was not found or has no test script."
  if [[ "$(package_manager)" == pnpm ]]; then
    [[ -n "$PACKAGE" ]] && extra=(--filter "$PACKAGE")
    # Without this, pnpm may try to reinstall first, which needs the network.
    pnpm_config_verify_deps_before_run=false run_pnpm "${extra[@]}" test ${TEST:+"$TEST"}
  else
    [[ -n "$PACKAGE" ]] && extra=(--workspace "$PACKAGE")
    [[ -n "$TEST" ]] && extra+=(-- "$TEST")
    npm test "${extra[@]}"
  fi
}

has_test_script() {
  local probe='process.exit((JSON.parse(require("fs").readFileSync("package.json")).scripts || {}).test ? 0 : 1)'
  if [[ -n "$PACKAGE" && "$(package_manager)" == pnpm ]]; then
    pnpm_config_verify_deps_before_run=false run_pnpm --filter "$PACKAGE" --fail-if-no-match exec node -e "$probe"
  elif [[ -n "$PACKAGE" ]]; then
    npm exec --offline --workspace "$PACKAGE" -- node -e "$probe"
  else
    node -e "$probe"
  fi >/dev/null 2>&1
}

default_branch() {
  git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null && return
  git remote set-head origin --auto >/dev/null 2>&1 || return 1
  git symbolic-ref -q --short refs/remotes/origin/HEAD
}

# --- commands ----------------------------------------------------------------

# has_unpushed REF: it has commits that exist only here.
# A pushed branch may be gone from the remote after a merge, so push leaves a mark.
has_unpushed() {
  local pushed
  pushed=$(git config "branch.${1#refs/heads/}.taba8pushed" || true)
  [[ -n "$(git rev-list -n 1 "$1" --not --remotes ${pushed:+"$pushed"})" ]]
}

# unpushed_branch: print a branch (or HEAD) with unpushed commits.
unpushed_branch() {
  local ref
  while IFS= read -r ref; do
    if has_unpushed "$ref"; then
      printf '%s' "${ref#refs/heads/}"
      return 0
    fi
  done < <(git for-each-ref --format='%(refname)' refs/heads; git symbolic-ref -q HEAD >/dev/null || echo HEAD)
  return 1
}

# unsent BRANCH: a tablet branch that has not been handed to the PC yet.
unsent() { [[ "$1" == tablet/* ]] && ! git config "branch.$1.taba8pushed" >/dev/null; }

repo_name() {
  local url
  url=$(git remote get-url origin); url="${url#"$GIT_BASE"/}"
  printf '%s' "${url%.git}"
}

handoff_options() {
  if [[ -n "$PACKAGE" ]]; then printf ' --package %q' "$PACKAGE"; fi
  if [[ -n "$TEST" ]]; then printf ' --test %q' "$TEST"; fi
}

# way_out BRANCH|HEAD [OTHERWISE]: print the commands that move its work to a new
# tablet branch without losing it, or OTHERWISE when there is nothing to move.
way_out() {
  local ref="$1" current unpushed=0
  if has_unpushed "$ref"; then unpushed=1; fi
  if (( ! unpushed )) && [[ -z "$(git status --porcelain)" ]]; then printf '%s' "${2:-}"; return; fi
  current=$(git branch --show-current)
  printf 'To keep your work on a new tablet branch, turn Wi-Fi on and run these one at a time:\n'
  printf '         cd %q\n' "$PWD"
  [[ "$ref" == "${current:-HEAD}" ]] || printf '         git switch %q\n' "$ref"
  if (( unpushed )); then
    printf '         git reset --soft %s\n' "$(git config "branch.$ref.taba8pushed" || git merge-base "$(default_branch)" "$ref")"
  fi
  printf '         git stash -u\n'
  printf '         taba8-handoff start %s NEW-NAME%s\n' "$(repo_name)" "$(handoff_options)"
  printf '         git stash pop\n'
  printf '       NEW-NAME is a name you have not used. If start fails, run it again before the pop.\n'
  printf '       If the pop reports a conflict, edit the marked lines before you commit.'
}

cmd_start() {
  STEP=start
  local repo="${1:-}" name="${2:-}" dir branch file helper base other current
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || bad_usage "Give the repository as OWNER/REPO"
  [[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]] || bad_usage "Give a short name for the change: lowercase letters, numbers and dashes"
  shift 2; parse_options "$@"
  dir="$PROJECTS/${repo##*/}"; branch="tablet/$name"; file=$(token_file "$repo")
  [[ "$(id -u)" != 0 ]] || die "user: root" "Log in with webdev, as the node user."
  [[ -f "$file" ]] || save_token "$repo"

  if [[ ! -d "$dir/.git" ]]; then
    say "Cloning a separate working copy"
    mkdir -p "$PROJECTS"
    helper="store --file='$file'"
    git clone -c credential.helper= -c credential.helper="$helper" "$GIT_BASE/$repo.git" "$dir" ||
      die "clone: failed" "Check the network, the repository name and the token. Run taba8-handoff forget to enter a new token."
  fi
  cd "$dir"
  [[ "$(git remote get-url origin)" == "$GIT_BASE/$repo.git" ]] ||
    die "clone: the folder holds a different repository" "$dir belongs to $(git remote get-url origin). Move it away first."
  if [[ -n "$(git status --porcelain)" ]]; then
    current=$(git branch --show-current)
    ! unsent "$current" || die "branch: uncommitted edits from another change" "Commit and push them first: $dir"
    die "branch: uncommitted edits from another change" "$(way_out "${current:-HEAD}")"
  fi
  if other=$(unpushed_branch); then
    ! unsent "$other" || die "branch: commits that were never pushed" "Switch to $other and run taba8-handoff push first."
    die "branch: commits that were never pushed" "$(way_out "$other")"
  fi
  git fetch -q --prune origin || die "fetch: failed" "Check the network and the token. Run taba8-handoff token to replace it."
  base=$(default_branch) || die "branch: the remote has no default branch"
  if git show-ref -q --verify "refs/remotes/origin/$branch"; then
    die "branch: name already used on the remote" "Pick a new name for this change."
  fi
  # -B is safe: unpushed_branch found nothing that only this clone has.
  git checkout -q --no-track -B "$branch" "$base"
  git config --unset "branch.$branch.taba8pushed" || true
  # A local identity, so no personal details are needed on the tablet.
  git config user.name >/dev/null || git config user.name "Tab A8"
  git config user.email >/dev/null || git config user.email "tablet@tab-a8.invalid"
  git config "branch.$branch.taba8package" "$PACKAGE"
  git config "branch.$branch.taba8test" "$TEST"
  pass "branch: a new tablet branch from the pushed commit"
  check_node
  install_deps
  run_check || die "check: fails before any edit" "Fix this on the PC first."
  pass "check: passes before the edit"
  record PASS
  cat <<EOM

Ready on $branch. Now turn off Wi-Fi, then:

  cd $dir
  nano FILE
  taba8-handoff commit "what changed"
EOM
}

# Paths and added lines that must not travel. Matching lines are never printed.
BAD_PATHS='(^|/)(node_modules|\.pnpm-store)/|(^|/)\.env(\.[^/]*)?$|\.env$|\.(sqlite|sqlite3|db|db3)(-(wal|shm|journal))?$|\.(pem|p12|pfx|key|jks|keystore)$|(^|/)id_(rsa|dsa|ecdsa|ed25519)$'
BAD_LINES='gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sb_secret_[A-Za-z0-9_-]+|npm_[A-Za-z0-9]{36}|_authToken[[:space:]]*=[[:space:]]*[^$[:space:]]|-----BEGIN [A-Z ]*PRIVATE KEY|(mongodb(\+srv)?|postgres(ql)?|mysql)://[^/[:space:]:]+:[^@[:space:]]+@|AKIA[0-9A-Z]{16}|eyJ[A-Za-z0-9_-]{15,}\.eyJ[A-Za-z0-9_-]{15,}'

GOOD_PATHS='(^|/)\.env\.(example|sample|template)$'

# screen DIFF-ARGS...: fail if the diff carries secrets, dependencies or databases,
# or can't be read. Callers use || or if, where set -e is off, so check each step.
screen() {
  local tmp file hits=()
  tmp=$(mktemp -d) || return 1
  git diff --name-only -z --no-renames --diff-filter=d "$@" > "$tmp/paths" || { rm -rf "$tmp"; return 1; }
  while IFS= read -r -d '' file; do
    if [[ "$file" =~ $BAD_PATHS && ! "$file" =~ $GOOD_PATHS ]]; then hits+=("$file"); continue; fi
    git diff --no-color --no-ext-diff --no-textconv --no-renames --text "$@" -- ":(top,literal)$file" > "$tmp/diff" ||
      { rm -rf "$tmp"; return 1; }
    if LC_ALL=C grep -aEq -e "^\\+.*($BAD_LINES)" "$tmp/diff"; then hits+=("$file (looks like a secret)"); fi
  done < "$tmp/paths"
  rm -rf "$tmp"
  (( ${#hits[@]} == 0 )) && return 0
  printf '\nThese must not leave this machine through Git:\n'
  printf '  %s\n' "${hits[@]}"
  return 1
}

# enter_tablet_branch: move to the repository root, on a branch made by start.
enter_tablet_branch() {
  local root
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "branch: not inside a project" "cd into the project under $PROJECTS first."
  cd "$root"
  BRANCH=$(git branch --show-current)
  [[ "$BRANCH" == tablet/* ]] ||
    die "branch: not a tablet branch" "The tablet only commits to tablet/* branches. $(way_out "${BRANCH:-HEAD}" "Run taba8-handoff start first.")"
  PACKAGE=$(git config "branch.$BRANCH.taba8package" || true)
  TEST=$(git config "branch.$BRANCH.taba8test" || true)
  PUSHED=$(git config "branch.$BRANCH.taba8pushed" || true)
}

cmd_commit() {
  STEP=commit
  local reply="" offline=0
  [[ -n "${1:-}" && $# == 1 ]] || bad_usage 'Give one commit message in quotes, such as: taba8-handoff commit "Fix the total"'
  enter_tablet_branch
  [[ -z "$PUSHED" ]] ||
    die "branch: already handed to the PC" "$(way_out "$BRANCH" "Continue it there, or use taba8-handoff start for a new change.")"
  [[ -n "$(git status --porcelain)" ]] || die "change: nothing was edited"
  is_offline && offline=1
  run_check || die "check: failed" "Nothing was committed. Your edit is still there."
  pass "check: passes with the edit"

  git add -A
  if ! screen --cached; then git reset -q; die "contents: secrets, dependencies or database files" "Nothing was committed. Remove them or add them to .gitignore."; fi
  say "Everything this commit will contain"
  git --no-pager diff --cached --stat
  git --no-pager diff --cached
  printf '\nIs this only the change you meant to make? [y/N] '
  read -r reply || true
  if ! [[ "$reply" =~ ^[Yy] ]]; then git reset -q; die "review: declined" "Nothing was committed. Your edit is still there."; fi
  git commit -q -m "$1" || { git reset -q; die "commit: Git refused it, perhaps because of a hook" "Nothing was committed. Your edit is still there."; }
  pass "review: only the intended change; no secrets, dependencies or databases"
  [[ -z "$(git status --porcelain)" ]] || die "tree: not clean after the commit"
  pass "commit: saved on the tablet branch"
  if (( offline )) && is_offline; then pass "offline: no network from check to commit"
  else note "network: not offline, so this doesn't count as the offline test"; fi
  record PASS
  printf '\nTurn Wi-Fi back on, then: taba8-handoff push\n'
}

# screen_commits BASE TIP: screen each commit, so a secret removed later is still found.
screen_commits() {
  local c commits bad=0
  commits=$(git rev-list --no-merges "$1..$2") || return 1
  for c in $commits; do screen "$c^" "$c" || bad=1; done
  screen "$1" "$2" || bad=1  # also covers what a merge commit adds itself
  return "$bad"
}

cmd_push() {
  STEP=push
  (( $# == 0 )) || bad_usage "push takes no arguments"
  local head remote base
  enter_tablet_branch
  if [[ -n "$(git status --porcelain)" ]]; then
    [[ -z "$PUSHED" ]] || die "branch: already handed to the PC" "$(way_out "$BRANCH")"
    die "tree: uncommitted edits" "Run taba8-handoff commit first."
  fi
  git fetch -q --prune origin || die "fetch: failed" "Check Wi-Fi and the token. Run taba8-handoff token to replace it."
  head=$(git rev-parse HEAD)
  [[ -z "$PUSHED" || "$PUSHED" == "$head" ]] ||
    die "branch: already handed to the PC" "These extra commits were not pushed. $(way_out "$BRANCH" "Use taba8-handoff start for a new change.")"
  base=$(git merge-base "$(default_branch)" HEAD) || die "commit: no shared history with the default branch"
  [[ "$base" != "$head" ]] || die "commit: nothing to push"
  screen_commits "$base" HEAD || die "contents: secrets, dependencies or database files" "Nothing was pushed. Undo the commits (your files stay), take out what is listed above, then commit again:
         cd $(printf '%q' "$PWD")
         git reset $base
         taba8-handoff commit \"what changed\"
         taba8-handoff push"
  if git show-ref -q --verify "refs/remotes/origin/$BRANCH" && ! git merge-base --is-ancestor "origin/$BRANCH" HEAD; then
    die "branch: it was changed somewhere else" "Nothing was pushed or overwritten. $(way_out "$BRANCH")"
  fi
  git push -q origin "HEAD:refs/heads/$BRANCH" ||
    die "push: refused" "The token needs Contents: Read and write on this repository. Run taba8-handoff token to replace it."
  remote=$(git ls-remote origin "refs/heads/$BRANCH" | cut -f1) ||
    die "push: could not confirm that it arrived" "Run taba8-handoff push again to finish."
  [[ "$remote" == "$head" ]] || die "push: the remote has a different commit"
  git config "branch.$BRANCH.taba8pushed" "$head"
  pass "push: the remote has exactly the tablet's commit"
  record PASS
  cat <<EOM

On the PC, inside its own clone, run:

  bash ~/TabA8project/tablet/git-handoff.sh receive $BRANCH ${head:0:12}$(handoff_options)

The PC owns this branch now. Don't edit it on the tablet again; use start for the next change.
EOM
}

cmd_receive() {
  STEP=receive
  local branch="${1:-}" want="${2:-}" tip base root
  [[ "$branch" =~ ^tablet/[a-z0-9][a-z0-9-]*$ ]] || bad_usage "Give the tablet branch, such as tablet/fix-total"
  [[ "$want" =~ ^[0-9a-f]{7,40}$ ]] || bad_usage "Give the commit that taba8-handoff push printed"
  shift 2; parse_options "$@"
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "branch: not inside a project"
  cd "$root"
  git fetch -q origin "refs/heads/$branch" || die "fetch: failed" "Is $branch pushed, and is this the right project?"
  tip=$(git rev-parse FETCH_HEAD)
  git fetch -q origin || die "fetch: failed"
  [[ "$tip" == "$want"* ]] || die "commit: not the one the tablet sent" "Expected $want, but the remote has ${tip:0:12}."
  pass "commit: exactly the one the tablet sent"
  base=$(git merge-base "$(default_branch)" "$tip") || die "commit: no shared history with the default branch"
  screen_commits "$base" "$tip" || die "contents: secrets, dependencies or database files" "Don't merge this branch. Replace any secret it contains."
  say "What arrived"
  git --no-pager log --oneline "$base..$tip"
  git --no-pager diff --stat "$base" "$tip"
  git --no-pager diff "$base" "$tip"
  pass "contents: no secrets, dependencies or databases"

  # A temporary worktree leaves the PC's own checkout and edits alone.
  WORKTREE=$(mktemp -d)
  trap 'cd /; git -C "$PC_ROOT" worktree remove --force "$WORKTREE/tree" >/dev/null 2>&1; rm -rf "$WORKTREE"' EXIT
  PC_ROOT="$root"
  git worktree add -q --detach "$WORKTREE/tree" "$tip" || die "worktree: could not be created"
  cd "$WORKTREE/tree"
  check_node
  install_deps
  run_check || die "check: fails on the PC"
  pass "check: passes on the PC"
  record PASS
  printf '\nReview the diff above. To continue on the PC: git switch %s\n' "$branch"
}

cmd_token() {
  STEP=token
  (( $# == 0 )) || bad_usage "token takes no arguments"
  enter_tablet_branch
  save_token "$(repo_name)"
  printf 'Token replaced. Revoke the old one: https://github.com/settings/personal-access-tokens\n'
}

cmd_forget() {
  (( $# == 0 )) || bad_usage "forget takes no arguments"
  rm -f "$TOKEN_DIR"/handoff-*.credentials
  printf 'Saved tokens deleted from the tablet. They still work until you revoke them:\n  https://github.com/settings/personal-access-tokens\n'
}

main() {
  local cmd="${1:-}"
  (( $# )) && shift
  case "$cmd" in
    start) cmd_start "$@" ;;
    commit) cmd_commit "$@" ;;
    push) cmd_push "$@" ;;
    receive) cmd_receive "$@" ;;
    token) cmd_token "$@" ;;
    forget) cmd_forget "$@" ;;
    -h|--help) usage ;;
    *) usage >&2; exit 2 ;;
  esac
}
main "$@"
