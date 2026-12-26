# Galaxy Tab A8 development setup

Keep the **SM-X200 on locked Samsung One UI**. Start with the T3 Code Android app and T3 Connect for daily work. Add a small Termux workspace for local Next.js, React, Node and SQLite, then test the Antigravity CLI in a disposable project. The local editor and preview must work even if the CLI fails. This guide records the decisions made on 20 December 2026 in Manila. It does not change the tablet or the host.

## Terms

| Term | Meaning | Avoid |
| --- | --- | --- |
| Local development | Source, commands and the preview run on the tablet. AI may need the internet. | Offline AI, remote desktop |
| T3 Code host | Home computer running agents and holding the remote working copy | Tablet client |
| Stock One UI | Samsung firmware for the SM-X200 with the bootloader locked | Unmodified app list |
| Debloating | Disabling or removing specific unused apps while preserving needed services | Blanket package removal |
| `gta8wifi` | The maintainer’s code for the Wi-Fi SM-X200 | `gta8`, `gta8tur` |
| PRoot-Distro | A Termux utility for running a Linux user environment on Android without root | Virtual machine, security sandbox |

## Why

“I want to convert this to a Development Machine primarily doing remote work via T3 Code on my home machine.” The second requirement is occasional full-stack web development when the PC is unavailable. The tablet is freshly reset, so this is a good time to investigate firmware before adding accounts. The useful measures of speed are how often apps reload, whether a remote preview reconnects, and how long a local edit takes to appear.

## Locked decisions

### Keep the bootloader locked for daily use

**Leave OEM unlocking off.** Preserve Play Store access, remove unnecessary background work in reversible steps and require approval for new T3 devices. Keep production credentials on the home machine or a managed backend. These ratings express the interview decision. They are qualitative judgments, with no on-device benchmark yet.

| System plan | Workflow fit | Tablet performance | Reliability | Independence from home PC |
| --- | --- | --- | --- | --- |
| **A. Locked One UI with reversible cleanup** | **good** | **mixed** | **good** | **good** |
| B. Credential-free LineageOS 24 trial first | mixed | mixed | mixed | good |
| C. Target LineageOS 24 for daily use after checks | mixed | mixed | poor | good |

Option A fits daily T3 work best and preserves Samsung's boot chain. Its disadvantages are the old security patch and the memory shared with Samsung services. All three options can attempt a Linux workspace, and no measured speed advantage separated them.

- **B lost** because a trial can erase the setup and permanently affect Knox even if the tablet returns to stock. It also delays the first useful test of T3 and Next.js.
- **C lost** because reliable credential storage, Google Play compatibility and recovery matter for a device with access to the home PC. The specific builds investigated leave these questions unresolved. A newer Android framework alone gives no guarantee that Linux packages will run directly in Android.

## Routine choices

- **Hardware.** Wi-Fi SM-X200 with 4 GB RAM and 64 GB storage.
- **Local minimum.** Keep Git, an editor, the development server and browser preview useful independently of the Antigravity experiment.
- **Remote access.** Use T3 Connect with the same account on both devices.
- **ROM investigation.** Evaluate model-specific alternatives before setup. This investigation informed the locked decision above.
- **Workload.** Test a full-stack project with a server route and database access.
- **Input.** Support touch now and a physical keyboard later. A pointer is optional.
- **Firmware.** The owner reports Android 14, `UP1A.231005.007.X200XXS6DYG6`, region `XTC`, and an OEM unlocking switch that appeared and remains off.
- **Stack.** Next.js, Node.js and React with online Supabase or MongoDB, supplementary SQLite when offline and occasional Expo.
- **Google services.** Keep Play Store, Google sign-in and the native T3 app available.
- **Work split.** Run one local Next.js development server with SQLite. Keep production builds, large test suites and Expo builds on the home PC.

### 1. Prepare the tablet

Run `scripts/issue-1-prepare-tablet.sh` from this repository on the home PC. It walks through these steps, can read the patch date and lock state over wireless debugging without changing anything, and writes redacted results to `docs/test-notes/issue-1.md`. Run the tests with `bash tests/run.sh`.

1. Skip restoring the old app collection. Set a strong screen lock, a short auto-lock interval and private notification previews. Leave OEM unlocking off. Turn off USB and wireless debugging when unused.
2. Check **Settings → Software update → Download and install**. Search Settings for **Google Play system update** and apply any available update. Restart and update Play Store apps, Chrome and Android System WebView. On Android 10 and later the standalone WebView is the only provider, so update it even if Chrome is current. Play search may list only the Dev and Beta builds; open [its Play page](https://play.google.com/store/apps/details?id=com.google.android.webview) directly instead. Record the Android security patch date separately.
3. Install [T3 Code from the official download page](https://t3.codes/download) using its Android link. Use [the browser client](https://app.t3.codes) if the Play listing is incompatible. Keep one browser and one T3 client active during the first test.
4. For touch, use full-screen T3 and switch to the preview with Recents. With a keyboard, work in landscape and try split screen with the editor beside Chrome. A Bluetooth keyboard with Esc, Ctrl, Alt, Tab and arrows leaves the USB-C port available for charging. Test typing, selection, copy and paste, wake and reconnection before buying a case keyboard.

### 2. Connect the home computer

Run `scripts/issue-2-t3-remote.sh` from this repository on the home PC. It walks through these steps, can start the harmless loopback preview server (`scripts/t3-preview-server.mjs`) on `127.0.0.1` to verify the same host process stays alive across the five-minute lock, and writes redacted results to `docs/test-notes/issue-2.md`. Run the tests with `bash tests/run.sh`.

1. On the **existing T3 host**, open **Settings → Sharing & access**, sign in, enable **T3 Connect** and turn on **Require approval for new devices**. Keep the computer awake while away. Use T3’s background service for unattended access or leave the desktop window open. Closing the last desktop window can stop its server.
2. Sign in on the tablet. Compare the displayed approval code on the trusted device and approve only your tablet. Keep codes out of chat. Review the environments that appear. Avoid pairing a host with unnecessary privileges.
3. Open a harmless project and run a development server on the PC. In the tablet’s T3 client open the host preview, then use **Open on this device** if you want native scrolling. Directly typing `127.0.0.1` in tablet Chrome reaches the tablet. Use T3’s preview tunnel for a server on the PC.
4. Test over home Wi-Fi, then a phone hotspot with the phone disconnected from home Wi-Fi. Lock the tablet for five minutes and reopen the same thread. Confirm the host task continued, the preview reconnects and no duplicate task starts. Avoid public router port forwarding. If the tablet is lost, revoke its access from the host immediately.

See [T3’s remote access, service and device approval instructions](https://t3.codes/docs/remote-access). An approved session can act on the PC even when no database password is stored on the tablet.

### 3. Measure and clean up

**Quick path:** only the baseline and before/after measurements are optional. If you just want unused apps gone, you can skip them, but the protected-components and ADB safety bullets below still apply. [The issue #5 notes](test-notes/issue-5.md) list the apps the cleanups disabled on this tablet, with their package names and how to undo each one. They also explain why DiagMonAgent must stay enabled.

To measure, run this from this repository on the home PC:

```sh
NOTES_FILE="$HOME/issue-5-measurements.md" scripts/issue-5-one-ui-cleanup.sh
```

The script walks through the baseline measurements (computing the median of three runs for timings), guards protected Android/One UI/Play/WebView packages, records each optional change and undo step, verifies rollback, and writes redacted before/after results to `NOTES_FILE`. Keep `NOTES_FILE` set: without it, the script overwrites the hand-written `docs/test-notes/issue-5.md`. Run the tests with `bash tests/run.sh`.

Take a baseline **before disabling anything**. After the local test in step 4 works, repeat the same measurements with the same project, network and screen layout. Use three runs for timings and compare the middle result. These are suggested tests, not measured results.

| Check | Before | After | What counts as useful |
| --- | --- | --- | --- |
| Time to reopen T3 and interact | — | — | Same thread and working input |
| Switch T3 → preview → T3 five times | — | — | Fewer reloads, no lost input |
| Switch Termux → Chrome → Termux five times | — | — | Server still alive, no restart |
| Save a local change and reload | — | — | Correct page, repeatable timing |
| Reopen after five minutes locked | — | — | Remote session resumes and local server state is known |

- In **Settings → Apps**, review unused games, promotions, streaming apps, office suites and duplicate cloud sync clients. Use **Disable** first where available. Uninstall only replaceable apps you do not need. Change one small group, restart, retest and record the exact names. Undo with **Enable** or reinstall from the original store. [Samsung’s app controls](https://www.samsung.com/ca/support/mobile-devices/manage-apps-on-your-samsung-galaxy/) vary by package.
- Leave Play services, Play Store, WebView, Android System, System UI, One UI Home, Settings, keyboard, file picker, Package Installer, network, account, certificate and update components alone. Skip bulk debloat lists, RAM cleaners, forced background process limits and **Don’t keep activities**.
- If an idle app repeatedly fails to resume, first remove it from **Deep sleeping apps**. Try adding only that app to **Never auto sleeping apps** under **Battery → Background usage limits** if available. Prefer doing this for Termux only after reproducing a stopped server. Revert if it does not help or battery drain rises. [Samsung battery guidance](https://www.samsung.com/us/support/answer/ANS10002534/) covers these controls. They cannot prevent every low-memory termination.
- **Optional ADB step.** Use a trusted computer only if an identified, optional app is still a problem. USB debugging is separate from OEM unlocking. Confirm one authorized tablet and verify the foreground user. The commands below assume user 0. Replace `PACKAGE` with a confirmed optional package and save its original state. If the package is ambiguous or Android blocks the operation, skip it.

```sh
adb devices
adb shell getprop ro.product.model
adb shell am get-current-user
adb shell pm list packages -d --user 0
adb shell pm path PACKAGE
adb shell pm disable-user --user 0 PACKAGE
```

To undo a change to a previously enabled app, run `adb shell pm enable --user 0 PACKAGE`. Recheck the tablet, revoke USB debugging authorizations and turn debugging off. See [Android’s ADB package manager reference](https://developer.android.com/tools/adb). The initial setup needs no ADB commands.

### 4. Build a small local workspace

**Scripted path.** The scripts in `tablet/` automate the steps below and the issue #3 checks. In Termux from F-Droid:

```sh
pkg upgrade -y -o Dpkg::Options::=--force-confnew
pkg install -y git
git clone https://github.com/erroldee1984/TabA8project.git ~/TabA8project
bash ~/TabA8project/tablet/termux-setup.sh install
webdev
```

Inside the guest (opened by `webdev`):

```sh
taba8-check first-run
```

Upgrade first: a fresh Termux ships older libraries, and installing git before upgrading can fail with `library "libcrypto.so.4" not found`. `termux-setup.sh install` checks the architecture, the Termux source and free space first, and it's safe to run again. If a step fails, it names that step and you can still test offline editing with `taba8-check first-run --fallback` in native Termux (needs `git`, `nano` and `curl`). After restarting the tablet, run `webdev` and then `taba8-check verify`. `bash ~/TabA8project/tablet/termux-setup.sh backup` archives the guest and bundles the workspace into `Documents/taba8-backups` once `termux-setup-storage` has been allowed. Check results build up in `~/taba8-issue-3-results.md` (inside the guest, or in the Termux home for `--fallback` and failed setup steps). They contain only versions, PASS/FAIL lines and a commit hash from the throwaway repo, so you can copy them into `docs/test-notes/issue-3.md`. Run the tests on the PC with `bash tests/run.sh`.

The manual steps below are what the scripts do.

Use [Termux from F-Droid](https://f-droid.org/packages/com.termux/) and keep any Termux add-ons from the same source. Keep repositories in the Linux home directory. Store backups elsewhere before clearing app data or removing Termux. Avoid shared Downloads or microSD for active repositories and `node_modules`.

**In Termux**, run the following with internet access. The intended architecture is `aarch64`. If it differs, check that you have the correct device and Termux build first.

```sh
pkg update
pkg upgrade
pkg install proot-distro git nano curl
uname -m
df -h "$HOME"
proot-distro install node:24-bookworm-slim --name webdev
proot-distro login webdev
```

The current [PRoot-Distro](https://github.com/termux/proot-distro) supports installing an OCI image directly. The [official Node 24 Debian slim image](https://github.com/nodejs/docker-node/blob/main/24/bookworm-slim/Dockerfile) supplies Linux ARM64 Node and npm without running a Docker daemon. If the image name is rejected, check `proot-distro install --help` and update the Termux package. Do not install a random patched runtime. The initial login is simulated root inside the guest.

**Inside the guest**, prepare the editor and tools, then exit back to Termux.

```sh
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl git nano less
exit
```

**In Termux**, start the normal working session. Repeat this login each time you return. The image supplies the `node` user.

```sh
proot-distro login webdev --user node
```

**Inside the guest**, verify that you see `linux arm64`, Node 24 and a writable home directory. If needed, add `/usr/local/bin` to the front of the guest PATH.

```sh
export PATH="/usr/local/bin:$PATH"
cd "$HOME"
test -w "$HOME" && echo "Writable home"
node -p "process.platform + ' ' + process.arch + ' ' + process.version"
npm --version
git --version
```

#### First local test

**Scripted path.** `tablet/termux-setup.sh install` copies `tablet/nextjs-sqlite-check.sh` into the guest as `taba8-nextjs`. After pulling the latest repo in Termux (`cd ~/TabA8project && git pull && bash tablet/termux-setup.sh install`), run inside the guest (`webdev`):

```sh
taba8-nextjs setup            # creates ~/tab-a8-check (ESM, lockfile, Next 16, React 19, SQLite)
taba8-nextjs serve            # session 1: one Webpack dev server on 127.0.0.1:3000
```

In a second Termux session (`webdev`):

```sh
taba8-nextjs warm             # while online: warms / and /api/check
# Turn off Wi-Fi, reload http://127.0.0.1:3000/ in Chrome, then:
taba8-nextjs offline-check    # edits app/page.js offline and verifies both routes
# Stop serve (Ctrl+C), start `taba8-nextjs serve` from a fresh session, then:
taba8-nextjs verify-restart   # verifies the edited greeting and /api/check after restart
```

Results append to `~/taba8-issue-4-results.md` (including any compiler failure or signal 9 termination), ready to copy into `docs/test-notes/issue-4.md` separately from the PC test.

The manual steps below are what `taba8-nextjs` does.

Run this once in the guest as the `node` user. It creates a fresh directory and an offline fixture. If the directory already exists, the first line exits the guest instead of overwriting your work. The sample deliberately sets ES modules and uses [Next’s Webpack option](https://nextjs.org/docs/app/api-reference/cli/next) and [Node’s built-in SQLite](https://nodejs.org/download/release/latest-v24.x/docs/api/sqlite.html) to keep the test small.

```sh
mkdir "$HOME/tab-a8-check" && cd "$HOME/tab-a8-check" || exit 1
npm init -y
npm pkg set type=module
npm install --no-audit --no-fund --ignore-scripts next@16 react@19 react-dom@19
mkdir -p app/api/check
cat > app/layout.js <<'EOF'
export default function Layout({ children }) {
  return <html lang="en"><body>{children}</body></html>
}
EOF
cat > app/page.js <<'EOF'
export default function Page() {
  return <main>Tab A8 ready. <a href="/api/check">Read SQLite</a></main>
}
EOF
cat > app/api/check/route.js <<'EOF'
import { DatabaseSync } from 'node:sqlite'
export const runtime = 'nodejs'
export const dynamic = 'force-dynamic'

export function GET() {
  const db = new DatabaseSync('demo.sqlite')
  try {
    const row = db.prepare('SELECT label FROM demo WHERE id = 1').get()
    return Response.json(row)
  } finally {
    db.close()
  }
}
EOF
node <<'EOF'
const { DatabaseSync } = require('node:sqlite')
const db = new DatabaseSync('demo.sqlite')
db.exec("CREATE TABLE IF NOT EXISTS demo (id INTEGER PRIMARY KEY, label TEXT)")
db.prepare('INSERT OR REPLACE INTO demo VALUES (1, ?)').run('offline OK')
db.close()
EOF
NEXT_TELEMETRY_DISABLED=1 ./node_modules/.bin/next dev --webpack --hostname 127.0.0.1 --port 3000
```

1. Open [the tablet’s local page](http://127.0.0.1:3000/) in Chrome. Tap **Read SQLite** and check for `{"label":"offline OK"}`.
2. Start a second Termux session, log in using `proot-distro login webdev --user node` and run `nano "$HOME/tab-a8-check/app/page.js"`. Change the greeting. Save with Ctrl+O, Enter, Ctrl+X. Check that Chrome shows the change after a refresh.
3. Once dependencies are installed and both routes have compiled, switch off Wi-Fi and reload both routes. This tests local code and a local database. Reconnect before using cloud services. Press Ctrl+C in the server session to stop it.
4. For later sessions, log in again, then run the following inside the guest.

```sh
cd "$HOME/tab-a8-check"
NEXT_TELEMETRY_DISABLED=1 ./node_modules/.bin/next dev --webpack --hostname 127.0.0.1 --port 3000
```

If the compiler fails, confirm the platform and architecture above. Install dependencies inside this guest from the project's own lockfile. Never copy an existing `node_modules` from Windows, the PC or native Termux. If the terminal reports signal 9, close other apps, stop the AI session and retest with one server. [Termux documents Android process limits](https://github.com/termux/termux-app#readme). If PRoot itself fails, keep native Termux Git and nano for offline edits and run the full Next.js preview on the PC until the local failure is understood.

### 5. Move to a real project

**Scripted path for Git (issue #7).** `tablet/termux-setup.sh install` copies `tablet/git-handoff.sh` into the guest as `taba8-handoff`. It takes one small change from the PC to the tablet and back. If your guest is older than this command, update it first in Termux:

```sh
cd ~/TabA8project && git pull && bash tablet/termux-setup.sh install
```

1. **Choose a project** with an npm or pnpm lockfile and a `test` script, already pushed to GitHub, with no sensitive data or production secrets in it. Its Node version must allow Node 24. The `test` script is the check that the commands below run.
2. **Create a token** on GitHub: **Settings → Developer settings → Personal access tokens → Fine-grained tokens**. Under **Repository access**, choose **Only select repositories** and pick the one project. Under **Permissions**, set **Contents** to **Read and write**. Set it to expire in 30 days or less. The tablet needs no other permission, SSH key or production secret.
3. **On the tablet, online**, in the guest (`webdev`). The script asks for the token without showing it, clones a separate copy into `~/projects`, creates the branch `tablet/NAME`, installs from the lockfile and runs the check. For a monorepo, `--package` picks one workspace package. `--test` limits the check to matching tests.

   ```sh
   taba8-handoff start OWNER/REPO NAME --package PACKAGE --test TEST
   ```

4. **Turn off Wi-Fi**, edit, then commit. The script runs the check, refuses secrets, dependencies and database files, and shows the full diff before you confirm. The secret scan only catches common patterns, so read the diff.

   ```sh
   cd ~/projects/REPO
   nano FILE
   taba8-handoff commit "what changed"
   ```

5. **Turn on Wi-Fi** and push. The script prints the exact command for the PC.

   ```sh
   taba8-handoff push
   ```

6. **On the PC**, inside its own clone, run the printed `receive` command. It expects this repository at `~/TabA8project`, so change that path if yours differs. It confirms the commit is the one the tablet sent, shows the diff and reruns the check in a temporary folder, so work in progress on the PC is left alone. To continue there, run `git switch tablet/NAME`.

**One branch, one machine.** Only the tablet commits to a `tablet/*` branch until it is pushed. After that the branch belongs to the PC, and the script refuses more commits to it on the tablet. For the next change run `start` with a new name, which begins from the latest default branch. The script never force-pushes. If the branch was changed elsewhere, `push` stops and overwrites nothing. Production builds and large test suites stay on the PC.

**The token** is saved in `~/.config/taba8` in the guest. PRoot does not isolate it, so anything else running in Termux or the guest, including the Antigravity CLI, could read it. `taba8-handoff token`, run inside the project, replaces it and `taba8-handoff forget` deletes all saved tokens. Revoke it on GitHub if the tablet is lost. `termux-setup.sh backup` refuses to run while a token is saved, because backups go to shared storage. Those backups also include any private code in `~/projects`.

Results build up in `~/taba8-issue-7-results.md` on each machine, without repository, branch or file names.

**Scripted path for hosted vs. offline SQLite data switching (issue #8).** `tablet/termux-setup.sh install` copies `tablet/data-source-check.sh` into the guest as `taba8-datasource`. After updating the guest in Termux (`cd ~/TabA8project && git pull && bash tablet/termux-setup.sh install`), verify your project's explicit data-source switch inside `webdev`:

```sh
taba8-datasource preflight ~/projects/REPO                  # checks SQLite/journal .gitignore, no privileged keys, and clean Git status
# Start the local dev server online and confirm hosted dev data with its active-source indicator:
taba8-datasource check-hosted ~/projects/REPO
# Turn off Wi-Fi and switch the screen to SQLite:
taba8-datasource check-sqlite ~/projects/REPO http://127.0.0.1:PORT/LOCAL_SQLITE_ROUTE
# Turn Wi-Fi back on, confirm SQLite persisted with no upload, then switch back explicitly to Hosted:
taba8-datasource check-reconnect ~/projects/REPO http://127.0.0.1:PORT/LOCAL_SQLITE_ROUTE
```

Results append to `~/taba8-issue-8-results.md` without repository, URL, key or file names, ready to record in `docs/test-notes/issue-8.md`. Synchronization of real offline writes and conflict resolution stay out of scope.

**Scripted path for Expo preview (issue #9).** Run `scripts/issue-9-expo-preview.sh` on the home PC to verify Metro independently of T3 Connect and record redacted results to `~/taba8-issue-9-results.md`:

```sh
scripts/issue-9-expo-preview.sh preflight /path/to/expo-project   # checks package.json, Expo SDK, Expo Go vs dev build, and networking notes
# Start Metro on the home PC (same trusted Wi-Fi; under WSL2 use mirrored networking or `npx expo start --tunnel`):
scripts/issue-9-expo-preview.sh check-metro                       # verifies http://127.0.0.1:8081/status -> packager-status:running
# Open in Expo Go (or a compatible development build) on the tablet, confirm direct Metro access, edit + touch, close and reopen, then:
scripts/issue-9-expo-preview.sh record-preview
```

Results omit project names, paths, IP addresses, URLs (including `exp://`), `*.exp.direct` tunnel hostnames, emails and connection codes, ready to record in `docs/test-notes/issue-9.md`.

The manual rules are:

- **Git.** Clone a separate working copy in the guest. Start from a pushed commit and use a tablet branch. Follow the repository’s declared Node version, package manager and lockfile. For an npm project with a lockfile, use `npm ci`. Use a dedicated, revocable development credential with minimal scope. Never copy the home machine's private keys. Push once connected and review on the PC. Avoid editing the same branch independently on both machines.
- **Online data.** Use a development Supabase project with a publishable key and [row-level security](https://supabase.com/docs/guides/database/postgres/row-level-security). Never expose [secret or service-role keys](https://supabase.com/docs/guides/getting-started/api-keys) to the browser. For MongoDB, prefer a narrow development API. If the local Node server connects directly, use a restricted test database user and a [limited IP access list](https://www.mongodb.com/docs/atlas/security/ip-access-list/). Keep connection strings server-side, out of Git and out of `NEXT_PUBLIC_*`.
- **Offline data.** Start with synthetic SQLite fixtures behind the same interface as the online database. Select the data source explicitly. Show when the app uses local data. Ignore local database files and their journal files in Git. Reconnecting should never silently upload test rows. Real offline writes need a separate synchronization and conflict policy.
- **Expo.** For occasional work, run Metro on the PC with `npx expo start` and open the project in a compatible Expo Go client on the same network. Use a development build if the project needs unsupported native modules. Keep native builds and full tests on the PC. Follow [Expo’s device guide](https://docs.expo.dev/get-started/start-developing/). A working T3 session alone does not establish a Metro connection.

### 6. Try Antigravity separately

**Scripted path.** `tablet/termux-setup.sh install` copies `tablet/antigravity-trial.sh` into the guest as `taba8-agy`. After pulling the latest repo in Termux (`cd ~/TabA8project && git pull && bash tablet/termux-setup.sh install`), stop Next.js and run inside the guest (`webdev`):

```sh
taba8-agy preflight         # checks tools and confirms no sensitive data is in reach
taba8-agy install           # downloads, opens in less for inspection, runs installer, checks --version
taba8-agy trial             # runs official interactive sign-in, reviewed hello.js edit, or logs compatibility failure
taba8-agy verify-baseline   # confirms Node, Git and nano still work without the CLI
```

Redacted results append to `~/taba8-issue-6-results.md`, ready to copy into `docs/test-notes/issue-6.md`. A documented compatibility failure is a valid result.

The manual steps below are what `taba8-agy` does.

[Google’s installation guide](https://antigravity.google/docs/getting-started/?app=antigravity&tab=cli) documents the Linux CLI. Google’s [Android support discussion](https://github.com/google-antigravity/antigravity-cli/issues/934) includes compatibility and sign-in problems. The following is an experiment in the Linux guest. It still depends on internet access for the cloud model. No desktop environment is required.

1. Stop Next.js to free memory. Log in to the guest as `node`. Start in a fresh throwaway directory with no private files. PRoot does **not** isolate an agent from your other Termux files, so do this before adding sensitive repositories.
2. Download and inspect Google's installer. Exit `less` with **q**. Run the second block only if satisfied with the script.

```sh
mkdir -p "$HOME/agy-check"
cd "$HOME/agy-check"
curl -fsSL https://antigravity.google/cli/install.sh -o install-agy.sh
less install-agy.sh
```

```sh
bash install-agy.sh
"$HOME/.local/bin/agy" --version
"$HOME/.local/bin/agy"
```

3. Use the official interactive sign-in flow and require review of commands. Ask it to create a single `hello.js` that prints a greeting. Inspect it, exit the CLI and run `node hello.js`. A version string alone does not demonstrate sign-in, editing or command execution.
4. If startup, authentication, permission checks or responsiveness fail, stop the experiment. Avoid unofficial token helpers or patched binaries. Keep editing and previewing locally. With the PC online, use T3 or [Antigravity Remote Control](https://antigravity.google.com/) for remote work. Cloud sessions do not operate on the tablet’s local files automatically.

## Verified facts

- **Firmware.** [Samsung’s XTC change log](https://doc.samsungmobile.com/SM-X200/021414220201/eng.html) lists `X200XXS6DYG6`, released August 28, 2025 with the August 1, 2025 security patch. It matches the reported build. The Tab A8 is absent from [Samsung’s current regular security update list](https://security.samsungmobile.com/workScope.smsb).
- **Alternative Android builds.** The [SM-X200 repository](https://github.com/ismail-demirbas/android_device_samsung_gta8wifi) identifies `gta8wifi`. Its [releases](https://github.com/ismail-demirbas/android_device_samsung_gta8wifi/releases) include unofficial LineageOS 24 from December 6, 2026 and LineageOS 21 from December 5. Both tagged configurations declare the same August 2025 vendor patch date and a prebuilt kernel. Compare the [24 board file](https://github.com/ismail-demirbas/android_device_samsung_gta8wifi/blob/ota-linegeos24-20261206/BoardConfig.mk) and [21 board file](https://github.com/ismail-demirbas/android_device_samsung_gta8wifi/blob/ota-linegeos21-20261205/BoardConfig.mk). The vendor date describes one layer of the software. It does not establish the patch level of every Android component.
- **Credential handling.** The [24 device file](https://github.com/ismail-demirbas/android_device_samsung_gta8wifi/blob/ota-linegeos24-20261206/device.mk#L108-L112) selects nonsecure KeyMint and Gatekeeper services. The [21 device file](https://github.com/ismail-demirbas/android_device_samsung_gta8wifi/blob/ota-linegeos21-20261205/device.mk#L105-L109) selects a software Gatekeeper. [Android’s authentication architecture](https://source.android.com/docs/security/features/authentication) explains the role of secure hardware. These are source observations. The installed behavior and hardware key protection of a flashed unit remain unverified.
- **Stability.** One SM-X200 owner reported [boot looping and launcher lag](https://github.com/ismail-demirbas/android_device_samsung_gta8wifi/issues/1). That report cannot establish frequency. [An unofficial /e/OS thread](https://community.e.foundation/t/unofficial-build-samsung-galaxy-tab-a8-sm-x200-sm-x205-sm-x207-gta8wifi-gta8-for-e-os-a17-4-x/86222) also documents installation trouble and later rebuilds. [UBports lists an old release](https://devices.ubuntu-touch.io/device/gta8/) for this tablet. None of these sources establishes faster T3 work or reliable Play Store support.
- **Next.js compatibility.** [Termux users reported native compiler problems](https://github.com/termux/termux-packages/issues/27937) on Android ARM64. The Linux guest is a compatibility choice. It consumes extra CPU and storage and cannot guarantee success.
- **Test evidence.** The clean sample ran on the home machine in Linux x86-64 under WSL with Node 24.24.0, Next.js 16.5.3 and React 19.3.1. Both routes returned HTTP 200, the database returned `offline OK`, and an edited greeting appeared after reloading. The check used a temporary loopback port. An initial CommonJS manifest failed, which is why the sample sets `type=module`. The example uses major version ranges. Keep the generated lockfile for repeatability. Tablet preparation ([issue #1 notes](test-notes/issue-1.md)), T3 Connect pairing, remote preview and hotspot reconnect ([issue #2 notes](test-notes/issue-2.md)), PRoot image startup, the offline edit/commit test, post-restart verification and backup ([issue #3 notes](test-notes/issue-3.md)), the on-tablet Next.js 16 + SQLite offline edit, Chrome reload and restart test ([issue #4 notes](test-notes/issue-4.md)), the Antigravity CLI sign-in, reviewed edit and Node run trial ([issue #6 notes](test-notes/issue-6.md)), the real-project Git handoff from the tablet (offline edit and commit) back to the home PC ([issue #7 notes](test-notes/issue-7.md)), the hosted dev data vs. offline SQLite fixture switching and reconnection test ([issue #8 notes](test-notes/issue-8.md)), and the Expo Go live preview, touch, and reconnect test over Metro (`--tunnel` from WSL2) ([issue #9 notes](test-notes/issue-9.md)) are now recorded.

## Risks

- **Old firmware.** App and Google Play system updates cannot guarantee current vendor fixes. Use this device only where its patch age is acceptable. For sensitive work requiring current patches, use a supported client. Disable unused sessions and revoke access promptly if the tablet goes missing.
- **Irreversible firmware changes.** [Android bootloader unlocking](https://source.android.com/docs/core/architecture/bootloader/locking_unlocking) normally wipes data. [Samsung documents permanent Knox changes](https://docs.samsungknox.com/admin/fundamentals/kbas/kba-360039680233/) from unofficial software. Restoring stock does not repair a tripped Knox bit. The visible OEM switch is no proof that a given image can boot.
- **Limited memory and storage.** Keep a single active project and avoid concurrent builds, Metro, CLI and many browser tabs. Save work before switching apps. Device speed, background survival and battery life require the on-device checks above. No speed increase is assumed.

## Deferred

No interview questions were deferred. Reconsider a custom ROM only if repeatable failures persist after cleanup or a maintained build offers a verifiable advantage. Require current device-specific installation and recovery instructions, matching SM-X200 stock recovery files, evidence of encryption and hardware credential protection, and successful Wi-Fi, sleep, keyboard, Play and T3 tests before using real accounts. Treat a future trial as a separate decision because of the wipe and Knox risk.

## Open threads

None. The missing OEM switch was resolved during setup. The owner confirmed the switch was visible and off. Remaining items are on-device verification steps in this guide.
