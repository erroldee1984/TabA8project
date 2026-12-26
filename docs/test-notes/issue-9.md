# Issue #9 test notes: Preview an Expo app on the tablet

Results for [issue #9](https://github.com/erroldee1984/TabA8project/issues/9), recorded across the home PC (WSL2) and the Galaxy Tab A8 (SM-X200) using `scripts/issue-9-expo-preview.sh` against a private Expo project (SDK `~58.1.1`) without modifying the project repository.

`preflight` confirmed the Expo dependency and flagged the WSL2 networking caveat. Default LAN mode bound Metro to WSL2's internal NAT subnet, which the tablet on home Wi-Fi could not reach directly; starting Metro with `npx expo start --tunnel` resolved the connection immediately while keeping both devices on the same trusted Wi-Fi network and keeping native builds on the PC. `check-metro` verified `packager-status:running` locally on the PC, and **Expo Go** on the Tab A8 opened the preview independently of T3 Connect, live-reloaded a temporary visible text edit made on the PC, handled touch interaction on the updated screen, and reconnected cleanly after closing and reopening Expo Go. The temporary edit on the PC was reverted immediately afterward.

## preflight: PASS

- Date: 2026-12-26 03:33
- PASS expo: ~58.1.1
- PASS client-hint: Expo Go (unless unsupported native modules require a development build)
- NOTE network: keep both PC and tablet on the same trusted Wi-Fi network and keep native builds on the PC
- NOTE wsl2: WSL2 detected; use mirrored networking/LAN forwarding or npx expo start --tunnel if the tablet cannot reach WSL2 directly

## metro: PASS

- Date: 2026-12-26 15:40
- PASS metro: local Metro responded packager-status:running

## preview: PASS

- Date: 2026-12-26 15:49
- PASS client: Expo Go (58.1.1)
- PASS network: tunnel (same trusted network; WSL2/LAN fallback)
- NOTE prerequisites: WSL2 --tunnel
- PASS metro-direct: tablet connected to Metro independently of T3 Connect (native builds kept on PC)
- PASS live-reload: PC edit appeared on the tablet
- PASS touch: touch interaction worked on the updated screen
- PASS reconnect: preview reconnected after closing and reopening
