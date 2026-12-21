<div align="center">

# 🎮 Quest Pro Controller Recovery

**Bring a pair-failing Meta Quest Touch Pro controller back — no firmware flashing.**

A community-built, rollback-safe recovery app for macOS, Windows, Linux, and Android.
It turns the upstream ADB workaround into a guided tool with strict checks and a full report.

![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20Windows%20%7C%20Linux%20%7C%20Android-2457CA?style=flat-square)
![Status](https://img.shields.io/badge/live%20tested-Quest%202%20Touch%20Pro-11865A?style=flat-square)
![Firmware flashing](https://img.shields.io/badge/firmware%20flashing-none-5B6478?style=flat-square)
![License](https://img.shields.io/badge/license-MIT-2457CA?style=flat-square)

**New in Electron v1.1.0:** the Horizon OS v2.10 compatibility Shell workaround is built in as an opt-in step, with automatic backup and SHA-256-verified restore.

[Download](#download) · [v2.10 Shell fix](#latest-horizon-os-v210--the-fix-that-worked) · [How it works](#how-it-works) · [Safety](#safety--rollback) · [Build from source](#build-from-source) · [License](#license)

<img src="docs/screenshots/electron-connect.png" width="760" alt="Quest Pro Controller Recovery desktop app connection screen">

</div>

> [!WARNING]
> **Independent community tool — not affiliated with Meta.** This is the upstream
> community workaround, not an official repair, and it is not guaranteed to fix every
> controller. It does not flash firmware, certificates, or the OS image. Read
> [Safety & rollback](#safety--rollback) before you start.

---

## Download

Grab every build from the [latest release](https://github.com/Manerger/QuestPro-Controller-Recovery/releases/latest)
alongside its SHA-256 checksums.

| Platform | Build | Download |
| --- | --- | --- |
| **macOS · Apple silicon** | Electron desktop | [Arm64 ZIP](https://github.com/Manerger/QuestPro-Controller-Recovery/releases/download/v1.1.0/QuestPro-Controller-Recovery-Electron-macOS-arm64.zip) |
| **macOS · Intel** | Electron desktop | [x64 ZIP](https://github.com/Manerger/QuestPro-Controller-Recovery/releases/download/v1.1.0/QuestPro-Controller-Recovery-Electron-macOS-x64.zip) |
| **Windows 10/11 · x64** | Electron desktop | [Portable ZIP](https://github.com/Manerger/QuestPro-Controller-Recovery/releases/download/v1.1.0/QuestPro-Controller-Recovery-Electron-Windows-x64.zip) |
| **Linux · x64** | Electron desktop | [AppImage](https://github.com/Manerger/QuestPro-Controller-Recovery/releases/download/v1.1.0/QuestPro-Controller-Recovery-Electron-Linux-x64.AppImage) · [Portable ZIP](https://github.com/Manerger/QuestPro-Controller-Recovery/releases/download/v1.1.0/QuestPro-Controller-Recovery-Electron-Linux-x64.zip) |
| **Android 8+ · USB-C OTG** | Native USB-host companion | [APK](https://github.com/Manerger/QuestPro-Controller-Recovery/releases/download/v1.1.0/QuestPro-Controller-Recovery-Android-USBHost.apk) |
| **macOS 13+ · universal** | Native SwiftUI app | [Universal ZIP](https://github.com/Manerger/QuestPro-Controller-Recovery/releases/download/v1.1.0/QuestPro-Controller-Recovery-macOS.zip) |

The desktop archives are **portable**: unzip and launch the executable inside.
On Linux, make the AppImage executable (`chmod +x file.AppImage`) and run it.
The builds are not code-signed or notarized, so macOS Gatekeeper and Windows
SmartScreen may ask you to confirm. On macOS, use Finder → right-click → **Open**.

> **iPhone is not supported.** iOS does not expose USB host or ADB access to
> apps, so the recovery cannot run there. Electron covers desktop OSes only.

---

## Latest Horizon OS v2.10 — the fix that worked

Horizon OS v2.10 started returning a `SecurityException` when the recovery tried
to write the pairing gate: `com.android.shell` had lost the broad
`WRITE_DEVICE_CONFIG` permission. Upstream issue
[#3](https://github.com/moneymag14/QuestPro-Controller-Recovery/issues/3) tracks
that restriction.

The Electron desktop app **v1.1.0+** now implements this compatibility step itself:

1. On the **Ready** screen, tick **“Use the Horizon OS v2.10 compatibility Shell if the gate is rejected.”**
2. If Horizon returns the allowlist `SecurityException`, the app checks the bundled v2.9 Shell APK SHA-256, saves your installed Shell APK through ADB, and writes a Shell rollback record before changing anything.
3. It installs the signed v2.9 Shell, verifies `WRITE_DEVICE_CONFIG: granted=true`, and retries the gate. You continue with the normal pairing capture.
4. After the original gate is restored and read back, the app reinstalls the saved original Shell and verifies its SHA-256 before taking the AFTER snapshot. A PASS now also requires a successful Shell restore.
5. If the app is interrupted, the Connection screen shows pending gate and Shell rollbacks. It deliberately restores the DeviceConfig gate first — the compatibility Shell is needed for that — then restores the original Shell.

<img src="docs/screenshots/electron-v210-ready.png" width="720" alt="Electron Ready screen with the opt-in Horizon v2.10 compatibility Shell checkbox">

The tested APKs, checksums, and manual `apply.sh` / `restore.sh` scripts remain in [`compat/horizon-v210`](compat/horizon-v210/README.md). The native SwiftUI and Android builds still use that manual step. Nothing is installed unless you tick the Electron checkbox and the gate actually returns `SecurityException`.

**Tested live:** on the Quest 2 running v2.10, the right Touch Pro reached
`Status: Active`, `TrackingStatus: POSITION`, `Tracking Level: 6dof`, and
`Current state: Running` with no `SECURITY_REJECTION`. The gate was restored to
`false` and the original Shell was reinstalled afterward.

If the controller starts an official OTA after pairing, **let it finish** and run
a second pass. The first pass's gate was restored before the post-OTA key
exchange, so the controller can reject itself again. The Electron and Android
apps recognise a later `KeyExchange succeeded` / `Peer cert valid?: true` as
pairing evidence when the AFTER state is healthy.

Read the full analysis in [`docs/LATEST_HORIZON_WORKAROUND.md`](docs/LATEST_HORIZON_WORKAROUND.md).

---

## What it fixes

For Quest Touch Pro controllers whose pairing fails with the known secure-pairing
signature:

```
Peer cert valid?: false
LOCAL_SECURITY_REJECTION
cms_secure_pair_rejection
Status: Blocked
TrackingStatus: NONE
```

The app reads `OVRRemoteService`, finds the selected controller block, and checks
for `SECURITY_REJECTION`, **Blocked**, and `TrackingStatus: NONE` together. If the
full signature is absent it asks you to type `RECOVER` — the same override as the
upstream tool, not a recommendation.

It is **not** a direct controller interface. It works through ADB on the headset
and cannot repair every failure (for example, upstream issue
[#2](https://github.com/moneymag14/QuestPro-Controller-Recovery/issues/2) reports
a left-controller boot loop that did not recover). It does not repair hardware
damage.

---

## How it works

The flow is the upstream recovery sequence with a guided UI and explicit checks:

1. **BEFORE snapshot** — read `dumpsys OVRRemoteService` and keep the untouched
   output for the selected side.
2. **Check the signature** — `SECURITY_REJECTION` + blocked + `TrackingStatus: NONE`.
3. **Record the gate** — save the exact value of:

   ```
   oculus_shared_os_services / oculus_mobile_bypass_permissive_pairing
   ```

   A pending-rollback record is persisted *before* changing anything.
4. **Enable temporarily** — put `true`, read it back as `true`.
5. **Capture the pairing window** — clear logcat, start `logcat -v threadtime`,
   and show a countdown (60 s default).
6. **Start pairing in the Meta Horizon phone app** — not in the desktop app.
   On the phone: **Menu → Devices → your headset → Headset settings → Controllers
   → Pair new controller**. Hold **Meta/Oculus + B** on the right controller
   (or **Menu + Y** on the left) when prompted. See Meta's
   [current controller pairing help](https://www.meta.com/en-gb/help/quest/967070027432609/).
7. **Restore and read back** — delete the key when the original was `null`,
   otherwise put the saved value, then verify it. Only then is the pending
   record cleared.
8. **AFTER snapshot and report** — save the evidence and mark the run
   `PASS` or `REVIEW_REQUIRED`.

**PASS requires all of:** pairing success (or a post-OTA key exchange) in the
log; `Status: Active`; `CONNECTED_ACTIVE` or `CONNECTED_INACTIVE`;
`TrackingStatus: POSITION`; `Current state: Running`; no `SECURITY_REJECTION`;
and a verified gate restoration. Anything else is `REVIEW_REQUIRED`.

### Reports

Reports use plain text: `QuestPro_Recovery_Report_<stamp>.txt`, `QuestPro_BEFORE_<stamp>.txt`,
`QuestPro_AFTER_<stamp>.txt`, `QuestPro_PAIRING_<stamp>.txt`, and the pairing stderr.
The Electron app stores them under your Documents folder; Android stores them under
the app's external files directory. The report lists every check and saved gate value.
**Share reports privately** — logs can contain device identifiers.

---

## Cross-platform details

| Build | Runs on | Validation |
| --- | --- | --- |
| **Electron desktop** | macOS, Windows, Linux | 13 core tests pass. A full fake-ADB flow also passed, including the allowlist rejection → Shell backup → compat install → gate retry → capture → gate restore → Shell hash restore path, plus pending-Shell recovery. Packaged and smoke-launched on macOS; Intel macOS, Windows, and Linux bundles were built but not launched on separate hardware. |
| **Native SwiftUI** | macOS 13+, universal arm64 + x86_64 | 69 recovery-core + 23 ViewModel-flow checks. Live Apple-silicon test. Intel slice not run on separate Intel hardware. |
| **Android USB-host** | Android 8+, USB-C OTG host | 7 unit tests pass; debug-signed APK compiled with SDK 36. No Android phone was attached here, so the physical USB-host path is **not hardware-tested**. |
| **iPhone** | — | Not possible: iOS grants no USB host/ADB access to apps. |

The Electron app finds ADB in PATH, Homebrew, the Android SDK, or its own data
folder. If none exists it can download Google's official Platform Tools for the
current OS. It has a locked-down renderer (`nodeIntegration: false`,
`contextIsolation: true`). Detailed build notes: [`electron/README.md`](electron/README.md)
and [`android/README.md`](android/README.md).

The native macOS app is the original SwiftUI build and remains available for
macOS 13+ as a universal binary. Screens:

| Connect | Diagnosis |
| --- | --- |
| ![Connect screen](docs/screenshots/connect.png) | ![Diagnosis screen](docs/screenshots/diagnosis.png) |
| **Capture** | **Result** |
| ![Capture screen](docs/screenshots/capturing.png) | ![Result screen](docs/screenshots/result-pass.png) |

---

## Safety & rollback

This repository's normal flow does **not** flash firmware, copy controller
certificates, serials, or identities, patch Meta apps, or change the bootloader.
The optional v2.10 compatibility Shell swap is the only privileged-package change.
In Electron v1.1.0+ it is opt-in; the app saves the installed Shell first and
automatically reinstalls and SHA-256-verifies that saved original before the AFTER
snapshot. For the native SwiftUI/Android apps, revert it with `restore.sh` from
[`compat/horizon-v210`](compat/horizon-v210/README.md).

The only DeviceConfig control is the temporary gate, restored and verified after
each run. A pending gate record is cleared only after the read-back matches the
original value. The Electron app keeps a separate Shell rollback record until its
hash verification succeeds. The desktop apps block quitting during capture and
restoration. After an interruption, relaunch the app and use **Restore original
value** before another attempt; if both rollbacks are pending, Electron makes you
restore the gate first, because the compatibility Shell is still needed for it.

Manual check (or if the app cannot be used):

```bash
adb shell device_config get oculus_shared_os_services oculus_mobile_bypass_permissive_pairing
```

If the recorded original was `null`, restore it with:

```bash
adb shell device_config delete oculus_shared_os_services oculus_mobile_bypass_permissive_pairing
```

Never guess a replacement value: put back exactly the value in your report/pending
record and read it back. Do not deliberately unpair a working controller to test
this. If Meta offers an official controller update, let it finish and do not
interrupt it.

---

## Build from source

Requires Node.js 22+ for Electron, or JDK 17/21 + Android SDK Platform 36 for Android.

```bash
# Electron desktop
cd electron
npm ci
npm test
npm start                 # dev
npm run dist:mac          # or dist:win / dist:linux on that OS

# Native macOS app (needs Command Line Tools)
bash build.sh

# Android USB-host app
bash android/build.sh      # tests + app-debug.apk
```

The repository's **Build cross-platform recovery apps** workflow packages Electron
on macOS, Linux, and Windows and builds the Android APK. Artifacts with checksums
are attached to releases. The root [SHA256SUMS](dist/SHA256SUMS.txt) covers local
release copies in `dist/`.

### Source map

| Path | Purpose |
| --- | --- |
| `electron/` | Electron main/preload/renderer, portable recovery core, tests |
| `android/` | Native Kotlin/Compose USB-host app and vendored AdbLib |
| `Sources/`, `Tests/`, `build.sh` | Native SwiftUI macOS app |
| `compat/horizon-v210/` | Tested v2.10 Shell workaround APKs, checksums, scripts, notes |
| `docs/LATEST_HORIZON_WORKAROUND.md` | v2.10 allowlist analysis and controller-transport research |
| `docs/UPSTREAM_README.md` | Original upstream README |
| `dist/` | Locally published builds and checksums |

---

## License

Original source code, scripts, and documentation in this repository are
released under the [MIT License](LICENSE). Third-party material is excluded:
`android/adblib/` keeps its BSD-style license, and the Meta compatibility Shell
APKs are unmodified Meta packages that are not covered by MIT. See
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) for the scope and attribution.
This is an independent community project and is not affiliated with or endorsed
by Meta.

---

## Credits & upstream

Original project: [moneymag14/QuestPro-Controller-Recovery](https://github.com/moneymag14/QuestPro-Controller-Recovery)
(Windows PowerShell utility, v1.3.3 beta). The recovery mechanism is attributed
to that project; this repository adds a native macOS port, a cross-platform
Electron desktop app, and a native Android USB-host companion.

The Android app vendors [cgutman/AdbLib](https://github.com/cgutman/AdbLib) under
its BSD-style license (see `android/adblib/LICENSE`). Meta names and product
names belong to Meta Platforms, Inc. This is an independent community tool.
