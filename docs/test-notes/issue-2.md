# Issue #2 test notes: Use T3 Code away from home

Results for [issue #2](https://github.com/erroldee1984/TabA8project/issues/2), recorded by `scripts/issue-2-t3-remote.sh`. Host addresses, pairing links, identifiers and codes are redacted.

## Session

| Item | Value |
| --- | --- |
| Date | 2026-12-21 |
| Device model | SM-X200 |
| T3 client | app |
| Reason for that client | not recorded |
| Host mode | service |
| Approval required for new devices | yes |
| Host stayed awake | yes |
| Accessible environments reviewed | yes |
| Revoke location confirmed | yes |
| Preview server check | same loopback server stayed running (uptime 678s, pings 3) |
| Public port forwarding used | no |
| Network transition | home Wi-Fi -> phone hotspot (mobile data) |
| Lock duration | 7 minutes |
| Reconnect result | same thread and preview resumed; no duplicate task |

## Acceptance criteria

- [x] T3 Connect enabled on the host with device approval required and host kept awake
- [x] Tablet signed in, approval code compared privately, environments checked and revoke path confirmed
- [x] Harmless task and dev server run on the PC; tablet interacts with thread and preview without port forwarding
- [x] Switched from home Wi-Fi to mobile hotspot, locked 5+ minutes, reopened same thread and preview with no duplicate task
- [x] Client, network transition and reconnect result recorded without host addresses, pairing links, identifiers or codes

**Result:** pass
