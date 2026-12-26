# Issue #5 test notes: One UI cleanup

Results for [issue #5](https://github.com/erroldee1984/TabA8project/issues/5), done over wireless debugging on 2026-12-25.

**Scope change:** the owner chose to skip the before/after measurements because capturing them by hand was too tedious. No performance improvement is claimed. The goal became disabling unused apps in a way that can be undone.

## What changed

SM-X200, Android user 0. The owner approved the list first. Every app below was enabled before and is now `disabled-user`. None was uninstalled. DiagMonAgent was also disabled that day, but this caused a crash loop and it was re-enabled on 2026-12-26 (see below).

| App | Package |
| --- | --- |
| AppCloud | `com.aura.oobe.samsung.gl` |
| Application recommendations | `com.samsung.android.mapsagent` |
| Samsung Free | `com.samsung.android.app.spage` |
| Customization Service | `com.samsung.android.rubin.app` |
| Google Messages | `com.google.android.apps.messaging` |
| Samsung Messages | `com.samsung.android.messaging` |
| Hiya Service | `com.hiya.star` |
| Call & text on other devices | `com.samsung.android.mdecservice` |
| Game Launcher | `com.samsung.android.game.gamehome` |
| OneDrive | `com.microsoft.skydrive` |
| Google Meet | `com.google.android.apps.tachyon` |
| Samsung Flow | `com.samsung.android.galaxycontinuity` |
| Samsung Kids Installer | `com.samsung.android.kidsinstaller` |
| Sticker Center | `com.samsung.android.stickercenter` |
| User Guide | `com.sec.android.widgetapp.webmanual` |
| People edge | `com.samsung.android.service.peoplestripe` |
| StoryService | `com.samsung.storyservice` |
| Google app (also removes Assistant and its search widget) | `com.google.android.googlequicksearchbox` |
| Smart Switch | `com.sec.android.easyMover` |
| Smart Switch Agent | `com.sec.android.easyMover.Agent` |
| Nearby device scanning | `com.samsung.android.beaconmanager` |

Gmail, YouTube and Google Maps stay enabled at the owner's choice. Android, One UI, Play, WebView, Chrome, keyboard, network and update components were left alone.

## Undo

On the tablet: **Settings → Apps → the app → Enable**. If an app is hidden there, turn on **Show system apps** in the filter.

From a computer with one authorized tablet, using the package name from the table:

```sh
adb shell pm enable --user 0 PACKAGE
```

Tested on User Guide: it was re-enabled, confirmed enabled, then disabled again.

## After the change (confirmed by the owner)

- [x] After a restart, T3 Code, Termux, Chrome, the keyboard and the home screen work
- [x] Wireless debugging and developer options turned off, and debugging authorizations revoked

## Follow-up on 2026-12-26

Done over USB debugging. The owner approved the changes first.

### DiagMonAgent must stay enabled

Disabling `com.sec.android.diagmonagent` made the tablet slower. Android keeps this app running at all times (it is flagged `PERSISTENT`), but while disabled it crashed on start, so Android restarted it about 9 times a second. Re-enabling it stopped the loop.

| 20-second sample, screen on | Before the fix | After the fix | After disabling 25 more |
| --- | --- | --- | --- |
| DiagMonAgent restarts | 181 | 0 | 0 |
| Total CPU use (100% = one of eight cores) | 131% | 20% | 24% |
| `system_server` CPU use | 33% | 9% | 11% |

These are single samples. They show the crash loop's cost, not app launch or reload times. Disabling the 25 packages gave no measurable CPU or memory gain.

Before disabling a system package, check that `adb shell dumpsys package PACKAGE` does not list `PERSISTENT` in its flags. Afterwards, check for repeated `am_proc_start` lines in `adb shell logcat -b events -d`.

### 25 more packages disabled

- **Samsung text-to-speech:** `com.samsung.SMT` and its nine `com.samsung.SMT.lang_*` voices. Google text-to-speech stays.
- **Edge panels:** `com.samsung.android.app.appsedge`, `com.samsung.android.app.taskedge`, `com.samsung.android.app.clipboardedge`
- **Printing:** `com.android.bips`, `com.google.android.printservice.recommendation`
- **Screensavers and Easter egg:** `com.android.dreams.basic`, `com.android.dreams.phototable`, `com.android.egg`
- **Extras:** `com.sec.android.autodoodle.service`, `com.sec.android.app.ve.vebgm`, `com.samsung.android.widget.pictureframe`
- **Transfer and sharing:** `com.samsung.android.smartswitchassistant`, `com.samsung.android.allshare.service.mediashare`
- **Feedback and analytics:** `com.google.android.feedback`, `com.samsung.android.knox.analytics.uploader`

To undo all 25, or only the packages you name:

```sh
scripts/restore-debloat-2026-12-26.sh [PACKAGE...]
```

Tested on `com.android.egg`: it was re-enabled, confirmed enabled, then disabled again.

- [x] After a restart, T3 Code, Termux and Chrome work (confirmed by the owner), the keyboard and home screen are running, and there is no crash loop
- [x] USB debugging turned off (over ADB; the PC then lost access)
- [x] USB debugging authorizations revoked on the tablet (confirmed by the owner)
