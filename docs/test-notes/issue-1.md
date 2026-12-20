# Issue #1 test notes: Prepare locked One UI

Results for [issue #1](https://github.com/erroldee1984/TabA8project/issues/1), recorded by `scripts/issue-1-prepare-tablet.sh`. Identifiers, account details and codes are redacted.

## Device

| Item | Value |
| --- | --- |
| Date | 2026-12-20 |
| Device model | SM-X200 |
| Android version | 14 |
| Android security patch | 2025-08-01 |
| Build number | UP1A.231005.007.X200XXS6DYG6 |
| Google Play system update | 2026-11-01 |
| Bootloader locked | yes |
| Verified boot | green |
| OEM unlocking | off |
| Wireless debugging | off |
| USB debugging after the test | off |
| Old apps restored | no |
| Screen timeout (seconds) | 60 |
| Auto-lock delay (seconds) | 5 |
| Lock-screen private content | hidden |
| Chrome | 159.0.8154.112 |
| Android System WebView | 159.0.8154.107 (updated from 120.0.6099.193 through its Play Store page, which search did not show) |
| Play Store | 55.1.11-34 |
| T3 client | app |
| Reason for that client | not recorded |
| Physical keyboard | tested |
| Facts read over ADB | yes |

## Acceptance criteria

- [x] Updates applied (Samsung, Google Play system, Chrome, WebView, Play apps)
- [x] Lock screen, OEM unlocking and debugging locked down
- [x] T3 Code reaches sign-in
- [x] Touch and keyboard input verified
- [x] Optional apps left unchanged for the performance baseline

**Result:** pass
