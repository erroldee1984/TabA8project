# Issue #5 test notes: One UI cleanup

Results for [issue #5](https://github.com/erroldee1984/TabA8project/issues/5), done over wireless debugging on 2026-12-25.

**Scope change:** the owner chose to skip the before/after measurements because capturing them by hand was too tedious. No performance improvement is claimed. The goal became disabling unused apps in a way that can be undone.

## What changed

SM-X200, Android user 0. The owner approved the list first. Every app below was enabled before and is now `disabled-user`. None was uninstalled.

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
| DiagMonAgent | `com.sec.android.diagmonagent` |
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
