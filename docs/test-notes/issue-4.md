# Issue #4 test notes: Run Next.js and SQLite offline

Results for [issue #4](https://github.com/erroldee1984/TabA8project/issues/4), recorded on the Galaxy Tab A8 (SM-X200) inside the `node:24-bookworm-slim` PRoot-Distro guest (`webdev`, `node` user) using `taba8-nextjs` (`tablet/nextjs-sqlite-check.sh`), kept separate from the earlier home PC test.

No compiler failures or signal 9 process terminations occurred during setup, warming, offline editing, Chrome reload, or server restart.

## setup: PASS

- Date: 2026-12-20 17:57
- PASS platform: linux arm64
- PASS node: v24.24.0
- PASS sqlite: node:sqlite
- PASS npm: 11.21.3
- PASS curl: available
- PASS editor: nano
- PASS home: writable
- PASS user: node
- PASS project: inside home
- PASS lockfile: package-lock.json
- PASS next: 16.5.3
- PASS react: 19.3.1
- PASS react-dom: 19.3.1
- PASS seed: offline OK

## warm (online): PASS

- Date: 2026-12-20 18:05
- PASS online: network up for warm
- PASS page: HTTP 200 with greeting and /api/check link
- PASS api: offline OK

## offline-check: PASS

- Date: 2026-12-20 18:08
- PASS offline: no network during the edit
- PASS offline page: HTTP 200
- PASS api (offline): offline OK
- PASS reload: Hello offline Next
- PASS chrome: reloaded offline
- PASS api (after edit): offline OK

## verify-restart: PASS

- Date: 2026-12-20 18:08
- PASS restart: fresh server session
- PASS page: Hello offline Next
- PASS api: offline OK
