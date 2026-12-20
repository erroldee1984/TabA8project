# Issue #6 test notes: Trial the Antigravity CLI

Results for [issue #6](https://github.com/erroldee1984/TabA8project/issues/6), recorded on the Galaxy Tab A8 (SM-X200) inside the `node:24-bookworm-slim` PRoot-Distro guest (`webdev`, `node` user) using `taba8-agy` (`tablet/antigravity-trial.sh`).

The official Antigravity CLI (`1.6.1`) installed, completed official sign-in, created a reviewed `hello.js` in a throwaway directory, exited cleanly, and ran with Node 24 without patched binaries or unofficial token helpers. Normal Node, Git, and `nano` editing remain available without the CLI, and remote T3 Code remains the alternative when the home PC is online.

## preflight: PASS

- Date: 2026-12-20 18:41
- PASS platform: linux arm64
- PASS node: v24.24.0
- PASS curl: available
- PASS git: 2.39.5
- PASS editor: nano
- PASS pager: less
- PASS home: writable
- PASS user: node
- PASS throwaway dir: inside home
- PASS isolation: throwaway environment confirmed

## install: PASS

- Date: 2026-12-20 18:42
- PASS download: official installer fetched
- PASS inspect: owner reviewed install-agy.sh
- PASS installer: completed
- PASS version: 1.6.1
- NOTE A version check alone does not pass the test; run taba8-agy trial next.

## verify-baseline: PASS

- Date: 2026-12-20 18:45
- PASS node: works without CLI
- PASS git: commit works without CLI
- PASS editor: nano runs without CLI
- NOTE Remote alternative when PC is online: T3 Code (verified in docs/test-notes/issue-2.md). Antigravity CLI remains optional for real project work.

## trial: PASS

- Date: 2026-12-20 18:50
- PASS review: hello.js inspected
- PASS run: Hello, world!
