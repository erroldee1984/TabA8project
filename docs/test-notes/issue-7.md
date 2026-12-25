# Issue #7 test notes: Hand off a real change through Git

Results for [issue #7](https://github.com/erroldee1984/TabA8project/issues/7), recorded across the Galaxy Tab A8 (SM-X200) inside the `node:24-bookworm-slim` PRoot-Distro guest (`webdev`, `node` user) and the home PC (`linux x64`) using `taba8-handoff` (`tablet/git-handoff.sh`) on a private pnpm project.

The tablet created a new `tablet/*` branch using a repository-scoped fine-grained GitHub token, installed dependencies from the lockfile on `linux arm64` with Node `v24.24.0`, verified the check before editing, made a small edit and committed with Wi-Fi turned off, and pushed once back online. The home PC fetched the branch, verified the exact commit hash and clean contents, and reran the check in a temporary worktree on `linux x64` with Node `v26.13.1` without touching its working checkout. The throwaway tablet branch was deleted from the remote after verification.

Earlier retries also exercised two safety guards before passing: `start` refused non-fine-grained token input, and `receive` refused mismatched commit hashes.

## Tablet (`webdev`, UTC)

### start: PASS

- Date: 2026-12-25 12:45
- PASS branch: a new tablet branch from the pushed commit
- PASS node: v24.24.0 fits the project
- PASS install: pnpm, from the lockfile, on linux arm64
- PASS check: passes before the edit

### commit: PASS

- Date: 2026-12-25 12:57
- PASS check: passes with the edit
- PASS review: only the intended change; no secrets, dependencies or databases
- PASS commit: saved on the tablet branch
- PASS offline: no network from check to commit

### push: PASS

- Date: 2026-12-25 12:57
- PASS push: the remote has exactly the tablet's commit

## Home PC (UTC+8)

### receive: PASS

- Date: 2026-12-25 21:06
- PASS commit: exactly the one the tablet sent
- PASS contents: no secrets, dependencies or databases
- PASS node: v26.13.1 fits the project
- PASS install: pnpm, from the lockfile, on linux x64
- PASS check: passes on the PC
