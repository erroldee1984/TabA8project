#!/usr/bin/env bash
# Tests for tablet/git-handoff.sh against real local Git repositories, with stub
# package managers and network probe. Run: bash tests/git-handoff.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/tablet/git-handoff.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1" "expected [$3] got [$2]"; fi; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in: ${2:0:600}"; fi; }
lacks(){ if [[ "$2" != *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] unexpectedly present"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_NOSYSTEM=1
TOKEN="github_pat_11FAKEFAKEFAKE_notarealtoken0123456789"
STUBS="$TMP/stubs"; mkdir -p "$STUBS"

# Package managers log their arguments; `test` runs the project's own check.sh.
cat > "$STUBS/corepack" <<'STUB'
#!/usr/bin/env bash
# Like real corepack, only `enable` gives scripts a `pnpm` command.
if [[ "$1" == enable ]]; then
  printf '#!/usr/bin/env bash\nexec corepack pnpm "$@"\n' > "$3/pnpm"; chmod +x "$3/pnpm"; exit 0
fi
echo "$* [verify=${pnpm_config_verify_deps_before_run:-}]" >> "$STUB_LOG"
if [[ " $* " == *" install "* ]]; then
  # A failing pnpm can write into the project, as with unapproved build scripts.
  [[ "${STUB_INSTALL_FAIL:-}" == 1 ]] && { echo placeholder >> greeting.txt; echo placeholder > new-settings.yaml; exit 1; }
  mkdir -p node_modules; echo x > node_modules/x; exit 0
fi
if [[ " $* " == *" --filter "* && " $* " != *"acme/core"* ]]; then
  [[ " $* " == *" --fail-if-no-match "* ]] && exit 1; echo "No projects matched the filters"; exit 0
fi
[[ " $* " == *" exec "* ]] && { while [[ "$1" != exec ]]; do shift; done; shift; exec "$@"; }
[[ " $* " == *" test"* ]] && exec bash ./check.sh
exit 0
STUB
# The tablet has no pnpm of its own; this hides any on the test machine.
printf '#!/bin/sh\necho "pnpm: not found" >&2\nexit 127\n' > "$STUBS/pnpm"
cat > "$STUBS/npm" <<'STUB'
#!/usr/bin/env bash
echo "npm $*" >> "$STUB_LOG"
[[ "$1" == test ]] && exec bash ./check.sh
exit 0
STUB
cat > "$STUBS/curl" <<'STUB'
#!/usr/bin/env bash
exit "${STUB_CURL_RC:-0}"
STUB
cat > "$STUBS/git" <<STUB
#!/usr/bin/env bash
[[ "\$1" == ls-remote && "\${STUB_LS_REMOTE_FAIL:-}" == 1 ]] && exit 128
exec "$(command -v git)" "\$@"
STUB
cat > "$STUBS/taba8-handoff" <<STUB
#!/usr/bin/env bash
exec bash "$SCRIPT" "\$@"
STUB
chmod +x "$STUBS"/*

g() { git -c user.name=pc -c user.email=pc@example.invalid -c init.defaultBranch=main "$@"; }

# new_world NAME [LOCKFILE] [NODE_RANGE]: a remote "acme/shop" plus tablet and PC homes.
new_world() {
  W="$TMP/$1"; REMOTE="$W/remotes/acme/shop.git"; TAB="$W/tablet"; PC="$W/pc"; LOGF="$W/log"
  CLONE="$TAB/projects/shop"
  mkdir -p "$TAB" "$PC" "$W/remotes/acme"; : > "$LOGF"
  g init -q --bare "$REMOTE"; g clone -q "$REMOTE" "$PC/shop" 2>/dev/null
  printf '{"name":"shop","scripts":{"test":"bash check.sh"},"engines":{"node":"%s"}}\n' "${3:->=20}" > "$PC/shop/package.json"
  echo lock > "$PC/shop/${2:-pnpm-lock.yaml}"
  echo 'node_modules/' > "$PC/shop/.gitignore"
  echo hello > "$PC/shop/greeting.txt"
  echo 'grep -q "hello" greeting.txt && echo checked' > "$PC/shop/check.sh"
  g -C "$PC/shop" add -A; g -C "$PC/shop" commit -qm base; g -C "$PC/shop" push -q origin HEAD:main
  g -C "$PC/shop" fetch -q; g -C "$PC/shop" remote set-head origin main
}
# in_dir DIR HOME INPUT ARGS...: run the command, capturing OUT and RC.
in_dir() {
  local dir="$1" home="$2" input="$3"; shift 3
  OUT=$(cd "$dir" && printf '%b' "$input" | env PATH="$STUBS:$PATH" HOME="$home" STUB_LOG="$LOGF" \
    TABA8_GIT_BASE="file://$W/remotes" bash "$SCRIPT" "$@" 2>&1); RC=$?
}
start() { in_dir "$TAB" "$TAB" "$TOKEN\n" start acme/shop "$@"; }
results() { cat "$TAB/taba8-issue-7-results.md" 2>/dev/null; }

echo "start"
new_world start
start greeting --package @acme/core --test money
eq  "starts a handoff" "$RC" "0"
eq  "checks out a dedicated tablet branch" "$(git -C "$CLONE" branch --show-current)" "tablet/greeting"
eq  "starts from the pushed commit" "$(git -C "$CLONE" rev-parse HEAD)" "$(git -C "$REMOTE" rev-parse main)"
has "installs from the lockfile, copying files" "$(cat "$LOGF")" "pnpm install --frozen-lockfile --package-import-method=copy"
has "installs only the chosen package and what it needs" "$(cat "$LOGF")" "--filter @acme/core..."
has "runs the focused check, without a reinstall that needs the network" "$(cat "$LOGF")" "test money [verify=false]"
lacks "never prints the token" "$OUT" "$TOKEN"
eq  "keeps the token out of the clone" "$(grep -rl "$TOKEN" "$CLONE" | wc -l)" "0"
CRED=$(find "$TAB/.config/taba8" -type f)
eq  "keeps the token in a file only its owner can read" "$(stat -c %a "$CRED")" "600"
has "gives git the token for this repository's host" "$(printf 'protocol=https\nhost=github.com\n\n' | HOME="$TAB" git -C "$CLONE" credential fill 2>&1)" "password=$TOKEN"
has "records a pass" "$(results)" "## start: PASS"
lacks "keeps the repository name out of the results" "$(results)" "shop"
lacks "keeps the branch name out of the results" "$(results)" "greeting"

echo "commit"
on_tab() { in_dir "$CLONE" "$TAB" "$@"; }
export STUB_CURL_RC=6  # offline
new_world commit; start greeting >/dev/null
before=$(git -C "$CLONE" rev-parse HEAD)
on_tab 'y\n' commit "nothing"
eq  "refuses when nothing changed" "$RC" "1"

echo 'broken' > "$CLONE/greeting.txt"
on_tab 'y\n' commit "Break it"
eq  "refuses when the check fails" "$RC" "1"
eq  "commits nothing when the check fails" "$(git -C "$CLONE" rev-parse HEAD)" "$before"

echo 'hello tablet' > "$CLONE/greeting.txt"
on_tab 'n\n' commit "Greet"
eq  "commits nothing when the owner declines the diff" "$(git -C "$CLONE" rev-parse HEAD)" "$before"
eq  "keeps the edit when the owner declines" "$(cat "$CLONE/greeting.txt")" "hello tablet"

on_tab 'y\n' commit "Greet from the tablet"
eq  "commits a reviewed change" "$RC" "0"
has "shows the diff before asking" "$OUT" "+hello tablet"
eq  "commits only the edited file" "$(git -C "$CLONE" show --format=%s --name-only HEAD | tr '\n' ' ')" "Greet from the tablet  greeting.txt "
eq  "leaves a clean tree" "$(git -C "$CLONE" status --porcelain)" ""
has "records that it was offline" "$(results)" "PASS offline"
lacks "keeps the message and files out of the results" "$(results)" "reet"

echo 'hello again' > "$CLONE/greeting.txt"
STUB_CURL_RC=0 on_tab 'y\n' commit "Online edit"
eq  "still commits while online" "$RC" "0"
has "says the offline test doesn't count" "$(results)" "NOTE network: not offline"

# refuses FILE CONTENT LABEL
refuses() {
  local head; head=$(git -C "$CLONE" rev-parse HEAD)
  mkdir -p "$(dirname "$CLONE/$1")"; printf '%s\n' "$2" > "$CLONE/$1"
  on_tab 'y\n' commit "Sneaky"
  has "names the reason for $3" "$OUT" "FAIL contents:"
  eq "refuses $3" "$RC $(git -C "$CLONE" rev-parse HEAD)" "1 $head"
  lacks "doesn't print $3" "$OUT" "s3cretvalue"
  rm -f "$CLONE/$1"
}
refuses apps/web/.env "KEY=s3cretvalue" "an env file"
refuses .env.local "KEY=s3cretvalue" "a local env file"
refuses data/app.sqlite-wal "s3cretvalue" "a SQLite journal"
refuses .pnpm-store/a.js "s3cretvalue" "installed dependencies that .gitignore misses"
refuses keys/id_ed25519 "s3cretvalue" "a private key file"
refuses src/a.js "const k = 'sb_secret_s3cretvalue'" "a Supabase secret key in code"
refuses src/b.js "const k = 'ghp_s3cretvalue0123456789abcdefghijkl'" "a GitHub token in code"
refuses src/c.js "mongodb+srv://me:s3cretvalue@db.example.net" "a database password in code"
refuses 'a"b.pem' "s3cretvalue" "a key file with a quote in its name"
refuses 'we"ird.txt' "ghp_s3cretvalue0123456789abcdefghijkl" "a token in a file with a quote in its name"
refuses .npmrc "//registry.npmjs.org/:_authToken=s3cretvalue" "an npm login"
refuses prod.env "KEY=s3cretvalue" "a named env file"
head=$(git -C "$CLONE" rev-parse HEAD); printf 'ghp_s3cretvalue0123456789abcdefghijkl\0\n' > "$CLONE/blob.dat"
on_tab 'y\n' commit "Binary"; eq "refuses a token in a binary file" "$RC $(git -C "$CLONE" rev-parse HEAD)" "1 $head"; rm "$CLONE/blob.dat"
git -C "$CLONE" config color.ui always
refuses src/d.js "ghp_s3cretvalue0123456789abcdefghijkl" "a token when Git colours are forced on"
git -C "$CLONE" config --unset color.ui
printf '#!/bin/sh\nexit 1\n' > "$CLONE/.git/hooks/pre-commit"; chmod +x "$CLONE/.git/hooks/pre-commit"
echo 'hello hook' > "$CLONE/greeting.txt"; on_tab 'y\n' commit "Hooked"
has "says so when a Git hook blocks the commit" "$OUT" "FAIL commit:"
rm "$CLONE/.git/hooks/pre-commit"; git -C "$CLONE" checkout -q greeting.txt
mkdir -p "$CLONE/apps"; echo 'KEY=' > "$CLONE/apps/.env.sample"; echo 'KEY=' > "$CLONE/apps/.env.example"
on_tab 'y\n' commit "Document settings"
eq  "allows an example env file" "$RC" "0"

git -C "$CLONE" checkout -q main 2>/dev/null || git -C "$CLONE" checkout -q -b main origin/main
echo 'hello main' > "$CLONE/greeting.txt"
on_tab 'y\n' commit "On main"
eq  "refuses to commit outside a tablet branch" "$RC" "1"

echo "push and receive"
on_pc() { in_dir "$PC/shop" "$PC" "" "$@"; }
new_world trip; start greeting >/dev/null
echo 'hello tablet' > "$CLONE/greeting.txt"
on_tab '' push
eq  "refuses to push uncommitted edits" "$RC" "1"
on_tab 'y\n' commit "Greet" >/dev/null
on_tab '' push
eq  "pushes the tablet branch" "$RC" "0"
sent=$(git -C "$CLONE" rev-parse HEAD)
eq  "the remote has exactly the tablet's commit" "$(git -C "$REMOTE" rev-parse tablet/greeting)" "$sent"
has "prints what to run on the PC" "$OUT" "receive tablet/greeting ${sent:0:12}"
eq  "leaves the default branch alone" "$(git -C "$REMOTE" log --format=%s main)" "base"

echo 'work in progress' > "$PC/shop/greeting.txt"
on_pc receive tablet/greeting "${sent:0:12}" --test money
eq  "accepts the tablet's commit on the PC" "$RC" "0"
has "shows the change" "$OUT" "+hello tablet"
eq  "leaves the PC's own work untouched" "$(cat "$PC/shop/greeting.txt") $(git -C "$PC/shop" branch --show-current)" "work in progress main"
eq  "removes its temporary worktree" "$(git -C "$PC/shop" worktree list | wc -l)" "1"
has "records the match" "$(cat "$PC/taba8-issue-7-results.md")" "## receive: PASS"
lacks "keeps the branch out of the PC results" "$(cat "$PC/taba8-issue-7-results.md")" "greeting"

on_pc receive tablet/greeting 0123456789ab
eq  "rejects a commit that isn't the one the tablet sent" "$RC" "1"
on_pc receive main "$sent"
eq  "only receives tablet branches" "$RC" "2"

echo 'hello tablet two' > "$CLONE/greeting.txt"
on_tab 'y\n' commit "Greet twice"
eq  "won't edit a branch the PC now owns" "$RC $(git -C "$CLONE" rev-parse HEAD)" "1 $sent"
has "says who owns it" "$OUT" "handed to the PC"
g -C "$CLONE" commit -qam "Plain commit after the handoff"
on_tab '' push
eq  "won't push more to a branch the PC now owns" "$RC $(git -C "$REMOTE" rev-parse tablet/greeting)" "1 $sent"

new_world race; start greeting >/dev/null
g clone -q "$REMOTE" "$W/other"; g -C "$W/other" checkout -q -b tablet/greeting
echo 'hello from elsewhere' > "$W/other/greeting.txt"; g -C "$W/other" commit -qam "Edited elsewhere"; g -C "$W/other" push -q origin tablet/greeting
theirs=$(git -C "$REMOTE" rev-parse tablet/greeting)
echo 'hello tablet' > "$CLONE/greeting.txt"; on_tab 'y\n' commit "Greet" >/dev/null
on_tab '' push
eq  "refuses to push over commits made elsewhere" "$RC $(git -C "$REMOTE" rev-parse tablet/greeting)" "1 $theirs"
has "says the branch was edited in two places" "$OUT" "changed somewhere else"

echo broken > "$W/other/greeting.txt"; g -C "$W/other" checkout -q -b tablet/broken; g -C "$W/other" commit -qam "Break"; g -C "$W/other" push -q origin tablet/broken
on_pc receive tablet/broken "$(git -C "$REMOTE" rev-parse tablet/broken)"
eq  "fails when the check fails on the PC" "$RC" "1"
has "names the failing check" "$OUT" "FAIL check:"
eq  "removes the worktree after a failure" "$(git -C "$PC/shop" worktree list | wc -l)" "1"

g -C "$W/other" checkout -q -b tablet/leak origin/main; echo 'K=s3cretvalue' > "$W/other/.env"; g -C "$W/other" add -A; g -C "$W/other" commit -qm leak
g -C "$W/other" rm -q .env; g -C "$W/other" commit -qm unleak; g -C "$W/other" push -q origin tablet/leak
on_pc receive tablet/leak "$(git -C "$REMOTE" rev-parse tablet/leak)"
eq  "finds a secret that a later commit removed" "$RC" "1"
has "names the contents problem" "$OUT" "FAIL contents:"

g -C "$W/other" checkout -q -b side origin/main
echo side > "$W/other/side.txt"; g -C "$W/other" add -A; g -C "$W/other" commit -qm side
g -C "$W/other" checkout -q -b tablet/merge origin/main; g -C "$W/other" merge -q --no-ff --no-commit side >/dev/null 2>&1
echo "ghp_s3cretvalue0123456789abcdefghijkl" > "$W/other/m.txt"; g -C "$W/other" add -A; g -C "$W/other" commit -qm merge
g -C "$W/other" push -q origin tablet/merge
on_pc receive tablet/merge "$(git -C "$REMOTE" rev-parse tablet/merge)"
has "finds a secret added in a merge commit" "$OUT" "FAIL contents:"

new_world plain; start x >/dev/null
echo 'K=s3cretvalue' > "$CLONE/.env"; g -C "$CLONE" add -A; g -C "$CLONE" commit -qm "Plain git commit"
on_tab '' push
eq  "won't push a secret committed with plain git" "$RC $(git -C "$REMOTE" branch --list 'tablet/*')" "1 "

echo "starting again"
new_world again; start one >/dev/null
echo 'hello one' > "$CLONE/greeting.txt"
in_dir "$TAB" "$TAB" "" start acme/shop two
eq  "won't start another change over uncommitted edits" "$RC $(git -C "$CLONE" branch --show-current)" "1 tablet/one"
on_tab 'y\n' commit "One" >/dev/null
in_dir "$TAB" "$TAB" "" start acme/shop two
eq  "won't start another change before the last one is pushed" "$RC $(git -C "$CLONE" branch --show-current)" "1 tablet/one"
on_tab '' push >/dev/null
echo 'hello newer' > "$PC/shop/greeting.txt"; g -C "$PC/shop" commit -qam newer; g -C "$PC/shop" push -q origin HEAD:main
in_dir "$TAB" "$TAB" "" start acme/shop two
eq  "starts the next change without asking for the token again" "$RC" "0"
eq  "starts from the latest pushed commit" "$(git -C "$CLONE" rev-parse HEAD)" "$(git -C "$REMOTE" rev-parse main)"
in_dir "$TAB" "$TAB" "" start acme/shop one
eq  "won't reuse a branch name" "$RC" "1"


new_world lost; start one >/dev/null
echo 'hello one' > "$CLONE/greeting.txt"; on_tab 'y\n' commit "One" >/dev/null; mine=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q -b elsewhere origin/main
in_dir "$TAB" "$TAB" "" start acme/shop one
eq  "never discards unpushed commits on another branch" "$RC $(git -C "$CLONE" rev-parse tablet/one)" "1 $mine"
git -C "$CLONE" checkout -q tablet/one; on_tab '' push >/dev/null
g -C "$REMOTE" branch -D tablet/one >/dev/null; git -C "$CLONE" fetch -q --prune
in_dir "$TAB" "$TAB" "" start acme/shop two
eq  "starts the next change after the last branch was merged and deleted" "$RC $(git -C "$CLONE" branch --show-current)" "0 tablet/two"
mkdir -p "$W/remotes/other"; g clone -q --bare "$REMOTE" "$W/remotes/other/shop.git"
in_dir "$TAB" "$TAB" "$TOKEN\n" start other/shop three
eq  "won't use another owner's clone with the same name" "$RC $(git -C "$CLONE" branch --show-current)" "1 tablet/two"

new_world nomatch; start x --package @acme/typo
eq  "stops when no package matches" "$RC" "1"
new_world notest; echo '{"name":"shop"}' > "$PC/shop/package.json"; g -C "$PC/shop" commit -qam "No tests"; g -C "$PC/shop" push -q origin HEAD:main
start x --package @acme/core
eq  "stops when the package has no tests to run" "$RC" "1"
has "says there is no test script" "$OUT" "no test script"

new_world node pnpm-lock.yaml "<1"; start x
eq  "stops when Node doesn't match the project" "$RC" "1"
has "says which version the project wants" "$OUT" "<1"
new_world npm package-lock.json; start x --test money
eq  "supports npm projects" "$RC" "0"
has "uses npm ci" "$(cat "$LOGF")" "npm ci"
has "passes the focused test through npm" "$(cat "$LOGF")" "npm test -- money"
new_world nolock README; start x
eq  "stops without a lockfile" "$RC" "1"
new_world inst; STUB_INSTALL_FAIL=1 start x
eq  "stops when the install fails" "$RC" "1"
eq  "leaves nothing a failed install wrote" "$(git -C "$CLONE" status --porcelain)" ""
start x
eq  "can retry the same name after a failed start" "$RC" "0"
new_world calls; echo 'pnpm --version && echo checked' > "$PC/shop/check.sh"
g -C "$PC/shop" commit -qam "Test script calls pnpm"; g -C "$PC/shop" push -q origin HEAD:main
start x
eq  "runs a test script that itself calls pnpm" "$RC" "0"

echo "ways out of a refusal"
# follow NAME: run the commands the last refusal printed, as the owner would.
follow() {
  local cmds
  cmds=$(sed -n 's/^         \(\(cd\|git\|taba8-handoff\) .*\)$/\1/p' <<<"$OUT")
  OUT=$(cd "$TAB" && printf 'y\n' | env PATH="$STUBS:$PATH" HOME="$TAB" STUB_LOG="$LOGF" \
    TABA8_GIT_BASE="file://$W/remotes" bash -e -c "${cmds//NEW-NAME/$1}" 2>&1); RC=$?
}
# carried LABEL FILE TEXT: following the advice puts the edit on a new tablet branch.
carried() {
  follow fresh
  eq "$1: the commands work" "$RC $(git -C "$CLONE" branch --show-current)" "0 tablet/fresh"
  eq "$1: the edit is on the new branch" "$(cat "$CLONE/$2" 2>/dev/null)" "$3"
}
# handed NAME: a world whose tablet/one has been pushed to the PC.
handed() {
  new_world "$1"; start one >/dev/null
  echo 'hello one' > "$CLONE/greeting.txt"; on_tab 'y\n' commit "One" >/dev/null; on_tab '' push >/dev/null
}
again() { in_dir "$TAB" "$TAB" "" start acme/shop two; }

for cmd in commit push start; do
  handed "stray-$cmd"; echo stray > "$CLONE/stray.txt"
  case "$cmd" in commit) on_tab '' commit "Stray" ;; push) on_tab '' push ;; start) again ;; esac
  eq "$cmd refuses a stray edit after the handoff" "$RC" "1"
  carried "stray edit, $cmd" stray.txt stray
done

for cmd in commit push start; do
  handed "extra-$cmd"; echo extra > "$CLONE/extra.txt"; g -C "$CLONE" add -A; g -C "$CLONE" commit -qm Extra
  case "$cmd" in commit) on_tab '' commit "Extra" ;; push) on_tab '' push ;; start) again ;; esac
  eq "$cmd refuses an extra commit after the handoff" "$RC" "1"
  carried "extra commit, $cmd" extra.txt extra
done

handed overlap; echo 'hello two' > "$CLONE/greeting.txt"; on_tab '' commit "Two"
follow fresh
has "keeps an edit that conflicts with the default branch" "$(cat "$CLONE/greeting.txt")" "hello two"

for where in main detached; do
  for cmd in commit push start; do
    new_world "$where-$cmd"; start one >/dev/null
    if [[ "$where" == main ]]; then git -C "$CLONE" checkout -q main; else git -C "$CLONE" checkout -q --detach; fi
    echo local > "$CLONE/local.txt"; g -C "$CLONE" add -A; g -C "$CLONE" commit -qm Local
    case "$cmd" in commit) on_tab '' commit "Local" ;; push) on_tab '' push ;; start) again ;; esac
    lacks "$cmd on $where does not say to push" "$OUT" "taba8-handoff push"
    carried "local commit on $where, $cmd" local.txt local
  done
  for cmd in commit start; do
    new_world "dirty-$where-$cmd"; start one >/dev/null
    if [[ "$where" == main ]]; then git -C "$CLONE" checkout -q main; else git -C "$CLONE" checkout -q --detach; fi
    echo loose > "$CLONE/loose.txt"
    case "$cmd" in commit) on_tab '' commit "Loose" ;; start) again ;; esac
    carried "edit on $where, $cmd" loose.txt loose
  done
done

new_world diverged; start one >/dev/null
g clone -q "$REMOTE" "$W/other"; g -C "$W/other" checkout -q -b tablet/one
echo theirs > "$W/other/theirs.txt"; g -C "$W/other" add -A; g -C "$W/other" commit -qm Theirs; g -C "$W/other" push -q origin tablet/one
echo mine > "$CLONE/mine.txt"; on_tab 'y\n' commit "Mine" >/dev/null
on_tab '' push
carried "branch changed elsewhere" mine.txt mine

new_world leaked; start one >/dev/null
echo 'K=s3cretvalue' > "$CLONE/.env"; echo 'hello kept' > "$CLONE/greeting.txt"
g -C "$CLONE" add -A; g -C "$CLONE" commit -qm "Plain git commit"
on_tab '' push
rm "$CLONE/.env"
follow unused
eq "a secret committed with plain git can be taken out and pushed" "$RC $(git -C "$REMOTE" show tablet/one:greeting.txt)" "0 hello kept"
lacks "keeps names out of the results after a refusal" "$(results)" "shop"
lacks "keeps file names out of the results after a refusal" "$(results)" "greeting"

echo "unconfirmed push"
new_world unconfirmed; start one >/dev/null
echo 'hello one' > "$CLONE/greeting.txt"; on_tab 'y\n' commit "One" >/dev/null
STUB_LS_REMOTE_FAIL=1 on_tab '' push
eq  "fails when the remote can't be checked" "$RC" "1"
has "says to push again" "$OUT" "taba8-handoff push again"
has "records the failure" "$(results)" "## push: FAIL"
on_tab '' push
eq  "the second push completes" "$RC" "0"
echo 'hello two' > "$CLONE/greeting.txt"; on_tab 'y\n' commit "Two"
has "and marks the branch as handed over" "$OUT" "handed to the PC"

echo "token"
new_world tok
in_dir "$TAB" "$TAB" "ghp_0123456789abcdefghijklmnopqrstuvwxyz\n" start acme/shop x
eq  "refuses a classic token" "$RC" "1"
eq  "saves nothing for a refused token" "$(find "$TAB/.config" -type f 2>/dev/null | wc -l)" "0"
start x >/dev/null
NEW="github_pat_22NEWNEWNEW_replacement0123456789"
on_tab "$NEW\n" token
has "replaces the token" "$(printf 'protocol=https\nhost=github.com\n\n' | HOME="$TAB" git -C "$CLONE" credential fill 2>&1)" "password=$NEW"
in_dir "$TAB" "$TAB" "" forget
eq  "forgets every saved token" "$RC $(find "$TAB/.config/taba8" -type f | wc -l)" "0 0"
has "reminds the owner to revoke it" "$OUT" "https://github.com/settings/personal-access-tokens"

echo "usage"
in_dir "$TAB" "$TAB" "" start shop x;              eq "needs OWNER/REPO" "$RC" "2"
in_dir "$TAB" "$TAB" "" start acme/shop 'Bad Name'; eq "needs a simple change name" "$RC" "2"
in_dir "$TAB" "$TAB" "" bogus;                      eq "rejects unknown commands" "$RC" "2"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
