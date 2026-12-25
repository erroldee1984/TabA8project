# Issue #8 test notes: Switch between hosted data and offline fixtures

Results for [issue #8](https://github.com/erroldee1984/TabA8project/issues/8), recorded on the Galaxy Tab A8 (SM-X200) inside the `node:24-bookworm-slim` PRoot-Distro guest (`webdev`, `node` user, UTC clock) using `taba8-datasource` (`tablet/data-source-check.sh`) against a dev-only data-source switcher on one read screen of a private Supabase web project.

`preflight` verified that SQLite databases and their journal/WAL/SHM files are excluded from Git and that no privileged credentials exist in tracked files or local `.env` files (development publishable key with row-level security only). Online, the screen displayed hosted development data with a visible active-source indicator. With Wi-Fi turned off, selecting SQLite served a distinguishable synthetic fixture from the local loopback `node:sqlite` endpoint while keeping Git clean of database files. After reconnecting Wi-Fi, the local SQLite selection persisted with no upload until switched back explicitly to Hosted, which restored the original hosted development data. Synchronization of real offline writes and conflict resolution remain out of scope, and the temporary test branch on the private repository was closed and deleted without merging after verification.

## preflight: PASS

- Date: 2026-12-25 17:12
- PASS gitignore: SQLite database and journal files ignored
- PASS credentials: no privileged keys in repo or local env
- PASS git-clean: no untracked SQLite or journal files

## hosted-online: PASS

- Date: 2026-12-25 17:32
- PASS online: network connected
- PASS credentials: no privileged keys in repo or local env
- PASS hosted: screen displayed hosted development data with active-source indicator

## sqlite-offline: PASS

- Date: 2026-12-25 17:33
- PASS sqlite: local endpoint returned non-empty JSON fixture
- PASS sqlite-ui: screen displayed distinguishable synthetic fixture with active-source indicator
- PASS offline: no network before or after fixture read
- PASS git-clean: no untracked SQLite or journal files

## reconnect: PASS

- Date: 2026-12-25 17:34
- PASS online: network reconnected
- PASS sqlite: local endpoint returned non-empty JSON fixture
- PASS persist: SQLite selection persisted on reconnect with no upload
- PASS switch-back: explicit switch to Hosted restored original dev data
- PASS git-clean: no untracked SQLite or journal files
