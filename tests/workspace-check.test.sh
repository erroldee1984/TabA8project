#!/usr/bin/env bash
# Tests for tablet/workspace-check.sh. Run: bash tests/workspace-check.test.sh
# Uses real git and node with overrides for the expected platform, so it runs
# on the PC as well as the tablet.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECK="$ROOT/tablet/workspace-check.sh"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1" "expected [$3] got [$2]"; fi; }
has()  { if [[ "$2" == *"$3"* ]]; then ok "$1"; else fail "$1" "[$3] not in: ${2:0:300}"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
NODE_ARCH=$(node -p process.arch)
NODE_MAJOR=$(node -p 'process.versions.node.split(".")[0]')

# Editor stub: replaces the quoted text in hello.js (or the whole notes file)
# with $STUB_MSG, the way the owner would in nano.
cat > "$TMP/editor" <<'EOF'
#!/usr/bin/env bash
f="$1"
if [[ "$f" == *.js ]]; then sed -i "s/'.*'/'${STUB_MSG}'/" "$f"; else printf '%s\n' "$STUB_MSG" > "$f"; fi
EOF
chmod +x "$TMP/editor"

# fresh NAME: a clean fake home for one scenario.
fresh() {
  H="$TMP/$1"; mkdir -p "$H"
  export HOME="$H" GIT_CONFIG_NOSYSTEM=1
  export TABA8_EXPECT_ARCH="$NODE_ARCH" TABA8_NODE_MAJOR="$NODE_MAJOR" TABA8_EDITOR="$TMP/editor"
  export TABA8_OFFLINE_PROBE="http://127.0.0.1:9/" TABA8_PROBE_TIMEOUT=2
  export STUB_MSG="Hello offline edit"
}
ws() { printf '%s/tab-a8-workspace' "$HOME"; }

echo "tools"
fresh tools
out=$(bash "$CHECK" tools 2>&1); rc=$?
eq  "passes on a matching platform" "$rc" "0"
has "reports platform and arch" "$out" "PASS platform: linux $NODE_ARCH"
has "reports node major" "$out" "PASS node: v$NODE_MAJOR"
has "reports git" "$out" "PASS git:"
has "reports a writable home" "$out" "PASS home: writable"
out=$(TABA8_EXPECT_ARCH=arm64 bash "$CHECK" tools 2>&1); rc=$?
if [[ "$NODE_ARCH" != arm64 ]]; then
  eq  "fails on the wrong arch" "$rc" "1"
  has "names the arch failure" "$out" "FAIL platform: linux $NODE_ARCH (expected linux arm64)"
fi
out=$(TABA8_NODE_MAJOR=99 bash "$CHECK" tools 2>&1); rc=$?
eq  "fails on the wrong node major" "$rc" "1"
has "names the node failure" "$out" "FAIL node:"
out=$(TABA8_EDITOR=/nonexistent/nano bash "$CHECK" tools 2>&1); rc=$?
eq  "fails without an editor" "$rc" "1"

echo "first-run"
fresh first
out=$(printf '\n%s\n' "$STUB_MSG" | bash "$CHECK" first-run 2>&1); rc=$?
eq  "succeeds offline with a matching edit" "$rc" "0"
eq  "makes two commits" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "2"
eq  "leaves a clean tree" "$(git -C "$(ws)" status --porcelain 2>/dev/null)" ""
eq  "script prints the edit" "$(node "$(ws)/hello.js" 2>/dev/null)" "$STUB_MSG"
has "saves the commit for verify" "$(cat "$HOME/.taba8-workspace-state" 2>/dev/null)" "commit=$(git -C "$(ws)" rev-parse HEAD 2>/dev/null)"
results=$(cat "$HOME/taba8-issue-3-results.md" 2>/dev/null)
has "writes results" "$results" "first-run (linux workspace): PASS"
has "records offline commit" "$results" "PASS offline: no network during the edit"
eq  "uses a local-only git identity" "$(git -C "$(ws)" log -1 --format=%ae 2>/dev/null)" "workspace@tab-a8.invalid"

out=$(printf '\n%s\n' "$STUB_MSG" | bash "$CHECK" first-run 2>&1); rc=$?
eq  "refuses an existing workspace" "$rc" "1"
eq  "keeps the existing commits" "$(git -C "$(ws)" rev-list --count HEAD)" "2"

fresh online
out=$(printf '\n\n\n\n' | TABA8_OFFLINE_PROBE="file:///etc/hostname" bash "$CHECK" first-run 2>&1); rc=$?
eq  "fails while still online" "$rc" "1"
has "says the network is still up" "$out" "still online"
eq  "makes no offline commit while online" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"

fresh mismatch
out=$(printf '\n%s\n\n\n' "Something else" | bash "$CHECK" first-run 2>&1); rc=$?
eq  "fails when the output doesn't match the edit" "$rc" "1"
has "explains the mismatch" "$out" "didn't match"

fresh same
out=$(printf '\n%s\n%s\n' "Hello from the Tab A8" "$STUB_MSG" | bash "$CHECK" first-run 2>&1); rc=$?
eq  "asks again when the message equals the starting text" "$rc" "0"
eq  "still makes the offline commit" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "2"

fresh quote
out=$(printf '\n%s\n%s\n' "it's here" "$STUB_MSG" | bash "$CHECK" first-run 2>&1); rc=$?
eq  "asks again when the message has a single quote" "$rc" "0"
has "explains the single-quote rule" "$out" "without single quotes or backslashes"

fresh dquote
STUB_MSG='say "hi"'
out=$(printf '\n%s\n' "$STUB_MSG" | bash "$CHECK" first-run 2>&1); rc=$?
eq  "accepts double quotes in the message" "$rc" "0"
eq  "script prints the double-quoted edit" "$(node "$(ws)/hello.js" 2>/dev/null)" "$STUB_MSG"

fresh editor-fail
printf '#!/usr/bin/env bash\n"%s" "$@"\nexit 1\n' "$TMP/editor" > "$TMP/editor-exit1"; chmod +x "$TMP/editor-exit1"
out=$(printf '\n%s\n' "$STUB_MSG" | TABA8_EDITOR="$TMP/editor-exit1" bash "$CHECK" first-run 2>&1); rc=$?
eq  "survives an editor that exits non-zero" "$rc" "0"

fresh back-online
BACKBIN="$TMP/backonline-bin"; mkdir -p "$BACKBIN"
printf '#!/bin/sh\n[ -f "%s/probe" ] && exit 0\nexit 7\n' "$TMP" > "$BACKBIN/curl"; chmod +x "$BACKBIN/curl"
printf '#!/usr/bin/env bash\n"%s" "$@"\necho up > "%s/probe"\n' "$TMP/editor" "$TMP" > "$TMP/editor-net"; chmod +x "$TMP/editor-net"
rm -f "$TMP/probe"
out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$BACKBIN:$PATH" TABA8_EDITOR="$TMP/editor-net" bash "$CHECK" first-run 2>&1); rc=$?
eq  "fails if the network returns before the commit" "$rc" "1"
has "says the network came back" "$out" "network came back"
eq  "makes no commit once back online" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"
has "records the failure" "$(cat "$HOME/taba8-issue-3-results.md" 2>/dev/null)" "first-run (linux workspace): FAIL"

echo "verify"
fresh verify
printf '\n%s\n' "$STUB_MSG" | bash "$CHECK" first-run >/dev/null 2>&1
out=$(bash "$CHECK" verify 2>&1); rc=$?
eq  "passes after first-run" "$rc" "0"
has "checks the same commit" "$out" "PASS commit:"
has "checks a clean tree" "$out" "PASS tree: clean"
has "checks the output" "$out" "PASS output: $STUB_MSG"
has "appends verify results" "$(cat "$HOME/taba8-issue-3-results.md")" "verify (linux workspace): PASS"

echo "stray" > "$(ws)/stray.txt"
out=$(bash "$CHECK" verify 2>&1); rc=$?
eq  "fails on a dirty tree" "$rc" "1"
has "names the dirty tree" "$out" "FAIL tree:"
rm "$(ws)/stray.txt"
git -C "$(ws)" commit -q --allow-empty -m extra
out=$(bash "$CHECK" verify 2>&1); rc=$?
eq  "fails when HEAD moved" "$rc" "1"
has "names the commit change" "$out" "FAIL commit:"

fresh badstate
printf '\n%s\n' "$STUB_MSG" | bash "$CHECK" first-run >/dev/null 2>&1
printf 'mode=linux\n' > "$HOME/.taba8-workspace-state"
out=$(bash "$CHECK" verify 2>&1); rc=$?
eq  "fails cleanly on an incomplete state file" "$rc" "1"
has "records verify results anyway" "$(cat "$HOME/taba8-issue-3-results.md")" "verify (linux workspace): FAIL"

fresh noverify
out=$(bash "$CHECK" verify 2>&1); rc=$?
eq  "fails before any first-run" "$rc" "1"
has "says to run first-run" "$out" "first-run"

fresh badtools
BADBIN="$TMP/badbin"; mkdir -p "$BADBIN"
printf '#!/usr/bin/env bash\nexit 126\n' > "$BADBIN/node"; chmod +x "$BADBIN/node"
out=$(PATH="$BADBIN:$PATH" bash "$CHECK" tools 2>&1); rc=$?
eq  "fails cleanly when node cannot execute" "$rc" "1"
has "records node platform failure" "$out" "FAIL platform: node failed to run"
has "records node version failure" "$out" "FAIL node: failed to run"
printf '#!/usr/bin/env bash\nexit 126\n' > "$BADBIN/npm"; chmod +x "$BADBIN/npm"
printf '#!/usr/bin/env bash\nexit 126\n' > "$BADBIN/git"; chmod +x "$BADBIN/git"
out=$(PATH="$BADBIN:$PATH" bash "$CHECK" tools 2>&1); rc=$?
eq  "fails cleanly when npm and git cannot execute" "$rc" "1"
has "records npm exec failure" "$out" "FAIL npm: failed to run"
has "records git exec failure" "$out" "FAIL git: failed to run"

fresh unborn
mkdir -p "$(ws)"
git -C "$(ws)" init -q -b main
printf 'mode=linux\ncommit=deadbeef\noutput=%s\n' "$STUB_MSG" > "$HOME/.taba8-workspace-state"
out=$(bash "$CHECK" verify 2>&1); rc=$?
eq  "fails cleanly on an unborn HEAD" "$rc" "1"
has "names the unreadable HEAD" "$out" "FAIL commit: could not read HEAD"
has "records unborn HEAD failure" "$(cat "$HOME/taba8-issue-3-results.md" 2>/dev/null)" "verify (linux workspace): FAIL"

echo "fallback"
fresh fallback
out=$(printf '\n%s\n' "$STUB_MSG" | TABA8_NODE_MAJOR=99 bash "$CHECK" first-run --fallback 2>&1); rc=$?
eq  "works without the node requirement" "$rc" "0"
eq  "commits the notes file" "$(git -C "$(ws)" show HEAD:notes.txt 2>/dev/null)" "$STUB_MSG"
has "records fallback mode" "$(cat "$HOME/taba8-issue-3-results.md")" "first-run (native Termux fallback): PASS"
out=$(TABA8_NODE_MAJOR=99 bash "$CHECK" verify 2>&1); rc=$?
eq  "verifies the fallback workspace" "$rc" "0"

mk_noprobe_bin() {
  local dir="$1" tool
  mkdir -p "$dir"
  for tool in awk basename bash cat chmod cut date git grep id mkdir mktemp rm sed tail; do
    ln -sf "$(command -v "$tool")" "$dir/$tool"
  done
}

NOPROBE="$TMP/noprobe"; mk_noprobe_bin "$NOPROBE"
if [[ ! -x /usr/local/bin/curl && ! -x /usr/local/bin/node ]]; then
  fresh fallback-noprobe
  out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$NOPROBE" bash "$CHECK" first-run --fallback 2>&1); rc=$?
  eq  "fails without curl or node in fallback" "$rc" "1"
  has "names the missing probe tool" "$out" "FAIL network probe: need curl or node"
  has "records missing probe failure" "$(cat "$HOME/taba8-issue-3-results.md" 2>/dev/null)" "first-run (native Termux fallback): FAIL"
else
  printf '  skip fallback-noprobe (/usr/local/bin provides curl or node)\n'
fi

fresh fallback-brokencurl
BROKEN="$TMP/brokencurl"; mk_noprobe_bin "$BROKEN"
printf '#!/bin/sh\nexit 127\n' > "$BROKEN/curl"; chmod +x "$BROKEN/curl"
out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$BROKEN" bash "$CHECK" first-run --fallback 2>&1); rc=$?
eq  "fails when curl cannot execute and node is absent" "$rc" "1"
has "reports probe failure for broken curl" "$out" "FAIL offline: probe failed"
eq  "makes no offline commit with broken probe" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"

for code in 1 3 4 18 35 43 52 55 56 97; do
  fresh "fallback-curl-err-$code"
  CURLERR="$TMP/curlerr-$code"; mk_noprobe_bin "$CURLERR"
  printf '#!/bin/sh\nexit %s\n' "$code" > "$CURLERR/curl"; chmod +x "$CURLERR/curl"
  out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$CURLERR" bash "$CHECK" first-run --fallback 2>&1); rc=$?
  eq  "fails when curl exits $code" "$rc" "1"
  has "reports probe failure for curl exit $code" "$out" "FAIL offline: probe failed"
  eq  "makes no commit when curl exits $code" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"
done

fresh fallback-realcurl-badurl
CURLREAL="$TMP/curlreal"; mk_noprobe_bin "$CURLREAL"
ln -sf "$(command -v curl)" "$CURLREAL/curl"
out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$CURLREAL" TABA8_OFFLINE_PROBE="http://[::1" bash "$CHECK" first-run --fallback 2>&1); rc=$?
eq  "fails when real curl rejects a malformed URL" "$rc" "1"
has "reports probe failure for malformed curl URL" "$out" "FAIL offline: probe failed"
eq  "makes no commit for malformed curl URL" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"

fresh fallback-curl-offline
CURLOFF="$TMP/curloff"; mk_noprobe_bin "$CURLOFF"
printf '#!/bin/sh\nexit 7\n' > "$CURLOFF/curl"; chmod +x "$CURLOFF/curl"
out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$CURLOFF" bash "$CHECK" first-run --fallback 2>&1); rc=$?
eq  "treats curl exit 7 as offline" "$rc" "0"
eq  "commits when curl reports network unreachable" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "2"

if [[ ! -x /usr/local/bin/curl ]]; then
  fresh fallback-node-err
  NODEERR="$TMP/nodeerr"; mk_noprobe_bin "$NODEERR"
  printf '#!/bin/sh\nexit 1\n' > "$NODEERR/node"; chmod +x "$NODEERR/node"
  out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$NODEERR" bash "$CHECK" first-run --fallback 2>&1); rc=$?
  eq  "fails when node probe exits 1" "$rc" "1"
  has "reports probe failure for node exit 1" "$out" "FAIL offline: probe failed"
  eq  "makes no commit when node probe exits 1" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"

  NODEBIN="$TMP/nodebin"; mk_noprobe_bin "$NODEBIN"
  ln -sf "$(command -v node)" "$NODEBIN/node"
  fresh fallback-node-badtimeout
  out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$NODEBIN" TABA8_PROBE_TIMEOUT=abc bash "$CHECK" first-run --fallback 2>&1); rc=$?
  eq  "fails when node probe timeout is non-numeric" "$rc" "1"
  has "reports probe failure for bad node timeout" "$out" "FAIL offline: probe failed"
  eq  "makes no commit for bad node timeout" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"

  fresh fallback-node-badurl
  out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$NODEBIN" TABA8_OFFLINE_PROBE="file:///etc/hostname" bash "$CHECK" first-run --fallback 2>&1); rc=$?
  eq  "fails when node probe URL scheme is unsupported" "$rc" "1"
  has "reports probe failure for unsupported node URL" "$out" "FAIL offline: probe failed"
  eq  "makes no commit for unsupported node URL" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"

  fresh fallback-node-creds
  out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$NODEBIN" TABA8_OFFLINE_PROBE="http://user:pass@127.0.0.1:9/" bash "$CHECK" first-run --fallback 2>&1); rc=$?
  eq  "fails when node probe URL has credentials" "$rc" "1"
  has "reports probe failure for credentialed node URL" "$out" "FAIL offline: probe failed"
  eq  "makes no commit for credentialed node URL" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"

  fresh fallback-node-redirect
  node -e 'require("http").createServer((_,r)=>{r.writeHead(302,{Location:"http://127.0.0.1:9/"});r.end()}).listen(0,"127.0.0.1",function(){require("fs").writeFileSync(process.argv[1],String(this.address().port))})' "$TMP/redir-port" &
  redir_pid=$!
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [[ -s "$TMP/redir-port" ]] && break; sleep 0.05; done
  redir_port=$(cat "$TMP/redir-port" 2>/dev/null || true)
  out=$(printf '\n\n\n\n' | PATH="$NODEBIN" TABA8_OFFLINE_PROBE="http://127.0.0.1:$redir_port/" bash "$CHECK" first-run --fallback 2>&1); rc=$?
  kill "$redir_pid" 2>/dev/null || true
  wait "$redir_pid" 2>/dev/null || true
  eq  "treats a redirect to a dead target as online in node" "$rc" "1"
  has "says the network is still up on redirect" "$out" "still online"
  eq  "makes no commit on redirect while online" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"

  fresh fallback-node-offline
  out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$NODEBIN" bash "$CHECK" first-run --fallback 2>&1); rc=$?
  eq  "treats real node fetch rejection as offline" "$rc" "0"
  eq  "commits when node probe reports offline" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "2"
else
  printf '  skip fallback-node-* (/usr/local/bin provides curl)\n'
fi

fresh fallback-lostcurl
LOST="$TMP/lostcurl"; mk_noprobe_bin "$LOST"
printf '#!/bin/sh\nexit 7\n' > "$LOST/curl"; chmod +x "$LOST/curl"
printf '#!/bin/sh\nprintf "%%s\\n" "$STUB_MSG" > "$1"\nprintf "#!/bin/sh\\nexit 127\\n" > "%s/curl"\nchmod +x "%s/curl"\n' "$LOST" "$LOST" > "$TMP/editor-break-curl"
chmod +x "$TMP/editor-break-curl"
out=$(printf '\n%s\n' "$STUB_MSG" | PATH="$LOST" TABA8_EDITOR="$TMP/editor-break-curl" bash "$CHECK" first-run --fallback 2>&1); rc=$?
eq  "fails if the probe breaks before commit" "$rc" "1"
has "reports probe failure before commit" "$out" "FAIL offline: probe failed"
eq  "makes no commit after probe breaks" "$(git -C "$(ws)" rev-list --count HEAD 2>/dev/null)" "1"

echo "usage"
out=$(bash "$CHECK" bogus 2>&1); rc=$?
eq  "rejects unknown commands" "$rc" "2"
has "prints usage" "$out" "Usage:"
out=$(bash "$CHECK" first-run --falback 2>&1); rc=$?
eq  "rejects unknown first-run flags" "$rc" "2"
has "prints usage for bad first-run flag" "$out" "Usage:"
out=$(bash "$CHECK" first-run --fallback extra 2>&1); rc=$?
eq  "rejects extra first-run arguments" "$rc" "2"
out=$(bash "$CHECK" tools --bogus 2>&1); rc=$?
eq  "rejects extra tools arguments" "$rc" "2"
out=$(bash "$CHECK" verify --bogus 2>&1); rc=$?
eq  "rejects extra verify arguments" "$rc" "2"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
