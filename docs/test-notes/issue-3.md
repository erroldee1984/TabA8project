# Issue #3 test notes: Edit and commit locally in Termux

Results for [issue #3](https://github.com/erroldee1984/TabA8project/issues/3), copied from `~/taba8-issue-3-results.md` in the guest. Setup ran with `tablet/termux-setup.sh install`, using Termux from F-Droid and the `node:24-bookworm-slim` PRoot-Distro guest.

## Setup note

On a fresh Termux, `pkg install git` failed (`CANNOT LINK EXECUTABLE "git": library "libcrypto.so.4" not found`), because the bootstrap's OpenSSL was older than the one the current git needs. Running `pkg upgrade -y -o Dpkg::Options::=--force-confnew` before installing git fixed it.

## first-run (linux workspace): PASS

- Date: 2026-12-19 20:20
- PASS platform: linux arm64
- PASS node: v24.24.0
- PASS npm: 11.21.3
- PASS network probe: curl
- PASS git: 2.39.5
- PASS editor: nano
- PASS home: writable
- PASS user: node
- PASS workspace: inside home
- PASS repo: created with one commit
- PASS offline: no network during the edit
- PASS output: Hello offline
- PASS commit: 592b15e, tree clean

## verify (linux workspace): PASS

Run after restarting the tablet (confirmed).

- Date: 2026-12-19 20:22
- PASS commit: 592b15e unchanged
- PASS tree: clean
- PASS output: Hello offline

## Repeatable steps

- Start: open Termux, run `webdev`, then `cd ~/tab-a8-workspace`.
- Back up (ran successfully on the tablet): `exit` the guest, then run `bash ~/TabA8project/tablet/termux-setup.sh backup` (needs `termux-setup-storage` once). Backups go to `Documents/taba8-backups`.
