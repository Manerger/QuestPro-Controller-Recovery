# Quest Pro Controller Recovery

A native macOS port of the community [QuestPro-Controller-Recovery](https://github.com/moneymag14/QuestPro-Controller-Recovery) Windows utility (v1.3.3 beta, built around the v1.2 recovery core).

It is intended for Meta Quest Touch Pro controllers that pair-fail with a secure-pairing error — for example a log that says `Peer cert valid?: false`, `LOCAL_SECURITY_REJECTION`, or `cms_secure_pair_rejection`. It reproduces the upstream workaround through ADB, with a guided macOS app in place of the PowerShell wizard.

> Independent community tool. Not affiliated with Meta. No firmware is flashed.

## Cross-platform builds

- **macOS native app** — the original SwiftUI build described below.
- **Electron desktop app** — macOS, Windows, and Linux; see [`electron/README.md`](electron/README.md). Build with `cd electron && npm install && npm test && npm start`.
  - Ready builds: [macOS arm64](dist/QuestPro-Controller-Recovery-Electron-macOS-arm64.zip), [Windows x64](dist/QuestPro-Controller-Recovery-Electron-Windows-x64.zip), [Linux x64](dist/QuestPro-Controller-Recovery-Electron-Linux-x64.zip).
- **Android USB-host companion** — a separate native Android app that uses USB-C OTG and AdbLib, no desktop required; see [`android/README.md`](android/README.md). Build with `bash android/build.sh` (JDK 17/21 and Android SDK 36). The debug-signed APK is [here](dist/QuestPro-Controller-Recovery-Android-USBHost.apk).
- **iPhone** — the recovery cannot run there: iOS does not expose USB host/ADB access to apps. A phone browser/PWA could only show reports or instructions.

| Connect | Diagnosis |
| --- | --- |
| ![Connect screen](docs/screenshots/connect.png) | ![Diagnosis screen](docs/screenshots/diagnosis.png) |
| **Capture** | **Result** |
| ![Capture screen](docs/screenshots/capturing.png) | ![Result screen](docs/screenshots/result-pass.png) |

## Quick start

A ready-to-run build is included at [`dist/QuestPro-Controller-Recovery-macOS.zip`](dist/QuestPro-Controller-Recovery-macOS.zip). Or build it yourself with `bash build.sh`.

1. Unzip the archive and move **Quest Pro Controller Recovery.app** to Applications (optional).
2. Connect the Quest Pro by a data-capable USB cable. Unlock the headset.
3. Make sure **Developer Mode** is enabled and **USB debugging** is authorized. On the headset, approve the USB debugging prompt (choose *Always allow from this computer*).
4. Open the app. It searches for ADB in Homebrew, the Android SDK, and its own Application Support folder. If none is found, the app can download Google's official macOS Platform Tools into Application Support — no administrator password or PATH change is needed.
5. Follow the steps: choose the failing controller and review the BEFORE snapshot. When the app reaches the countdown, start the pairing attempt in the **Meta Horizon phone app on your phone** — Menu → Devices → your headset → Headset settings → Controllers → Pair new controller — not in this Mac app.

   Meta's [current Touch-controller pairing help](https://www.meta.com/en-gb/help/quest/967070027432609/) uses that phone-app sequence. Pairing is **not** started from the Mac app or the headset's internal settings screen.

The app is **ad-hoc signed, not notarized**. Because it is built locally, it normally opens directly. If macOS attaches a Gatekeeper warning to a downloaded copy, use Finder's **Open** context-menu action for this app, or build it yourself from source.

Do not deliberately unpair or reset a working controller to test this. If Meta Horizon starts an official controller update, let it finish and do not interrupt it.

## What the app does

The workflow is the upstream recovery sequence, not a new firmware or certificate bypass:

1. **BEFORE:** Read `dumpsys OVRRemoteService` and extract only the selected controller's block.
2. Check the known pattern: `SECURITY_REJECTION`, a blocked controller, and `TrackingStatus: NONE`. If the full pattern is absent, the app requires typing `RECOVER` before continuing, just like the Windows tool.
3. Read and preserve the exact value of:

   ```
   oculus_shared_os_services / oculus_mobile_bypass_permissive_pairing
   ```

4. Write a crash-safe rollback record, then run:

   ```
   adb shell device_config put oculus_shared_os_services oculus_mobile_bypass_permissive_pairing true
   ```

5. Clear old logcat, start `logcat -v threadtime`, and show a countdown (60 seconds by default). Start the pairing attempt in the Meta Horizon phone app during this window.
6. Put the original value back — delete the key when it was `null`, otherwise put the saved value — and read it back to verify.
7. Wait for the controller state to settle, take an **AFTER** snapshot, and produce the upstream-style PASS / REVIEW_REQUIRED checks and report.

Without the optional v2.10 Shell workaround described below, the app does **not** flash firmware, copy controller certificates, serials, or identities, patch Meta APKs, change the Quest OS image, or change the bootloader. The normal flow's only headset mutation is the temporary DeviceConfig value, which is restored and read back.

## What you get on disk

Reports go to:

```
~/Documents/QuestPro Controller Recovery/Reports/<timestamp>/
```

| File | Contents |
| --- | --- |
| `QuestPro_Recovery_Report_<timestamp>.txt` | Upstream-style fields: before/after flags, gate values, pairing result, PASS or REVIEW_REQUIRED |
| `QuestPro_BEFORE_<timestamp>.txt` | Untouched OVRRemoteService output before any change |
| `QuestPro_AFTER_<timestamp>.txt` | OVRRemoteService output after the attempt |
| `QuestPro_PAIRING_<timestamp>.txt` | Full logcat capture from the pairing window |
| `QuestPro_PAIRING_ERR_<timestamp>.txt` | Logcat stderr |

The Result screen has a **Show saved files in Finder** button. Share the files privately: pairing logs can contain device IDs or serial numbers.

### PASS checks

PASS is deliberately strict and requires **all** of these:

- pairing success in the captured log (`cms_secure_pair_success`, `Secure pairing result: true`, or a positive `Successfully paired` line);
- `Status: Active`;
- `ExternalStatus: CONNECTED_ACTIVE` or `CONNECTED_INACTIVE`;
- `TrackingStatus: POSITION`;
- `Current state: Running`;
- no `SECURITY_REJECTION` in the AFTER block;
- the original DeviceConfig value was read back correctly after restoration.

Anything else is `REVIEW_REQUIRED`. Keep the generated files for review.

## Compatibility and limits

- This is the upstream community workaround. It is not guaranteed to repair every controller. In particular, upstream issue [#2](https://github.com/moneymag14/QuestPro-Controller-Recovery/issues/2) reports a left-controller boot loop that did not recover.
- Newer Horizon OS builds may enforce a DeviceConfig allowlist and return a `SecurityException` for this key. Upstream issue [#3](https://github.com/moneymag14/QuestPro-Controller-Recovery/issues/3) documents that. The macOS port detects this wording, shows a clear explanation, restores the original value, and marks the run `REVIEW_REQUIRED` by default. A tested, temporary Shell workaround for v2.10 is documented in [`docs/LATEST_HORIZON_WORKAROUND.md`](docs/LATEST_HORIZON_WORKAROUND.md): v2.10 removed `WRITE_DEVICE_CONFIG` from `com.android.shell`, while the signed v2.9 Shell still requests it. It is a privileged-package change, not a full OS downgrade; restore the original Shell after recovery.
- Only the accepted pairing failure signature is validated. The `RECOVER` override exists because the upstream tool also allows it; it is not a recommendation.
- The tool needs a working ADB connection to the **headset**. It cannot talk to the controller directly.
- The build is universal (arm64 + x86_64) for macOS 13 or later. It was built and UI-tested on Apple-silicon macOS 27; the Intel slice has not been run on separate Intel hardware. No live Quest was attached during this port's build/test session, so the real pairing path still needs a live run on your hardware.
- Firmware image files are not required by the app. The recovery app does not flash, unpack, or upload the extracted `QPro_*` images; it only uses the headset over ADB.

## Crash and interruption safety

Before changing anything, the app writes:

```
~/Library/Application Support/QuestPro Controller Recovery/pending-gate.json
```

It contains the headset serial and the original DeviceConfig value. The record is removed only after restoration is read back successfully. If the app is force-quit or power is lost, the next launch shows an **Interrupted recovery needs attention** card on the connection screen with a **Restore original value** button for the matching headset.

Normal Cmd-Q is blocked while a capture or restore is active. Closing the window leaves the background work running. If the original value cannot be verified after restoration, the Result screen keeps the report and sends you back to the pending-restore card; do not start another recovery until it is restored.

Manual check, if the app cannot be used:

```bash
adb shell device_config get oculus_shared_os_services oculus_mobile_bypass_permissive_pairing
```

Only restore the value recorded in your report/pending record. When the original was `null`, use:

```bash
adb shell device_config delete oculus_shared_os_services oculus_mobile_bypass_permissive_pairing
```

Do not guess another value. Re-run the get command and confirm it matches the recorded original.

## Build and test

Requirements: macOS 13+ and Apple's Command Line Tools (`swiftc`, `codesign`, `lipo`, `ditto`). No Xcode project or third-party packages are needed.

```bash
bash build.sh
```

The script:

1. compiles and runs the synthetic recovery-core tests (69 checks: block parsing, signature checks, gate planning, device parsing, process capture, and complete success / failure / crash-rollback flows), then a 23-check ViewModel flow (including pending-gate restore) through a fake `adb` subprocess;
2. builds arm64 and x86_64 slices and combines them with `lipo`;
3. builds **Build/Quest Pro Controller Recovery.app**, ad-hoc signs it, verifies the signature;
4. creates **Build/QuestPro-Controller-Recovery-macOS.zip** and its SHA-256 file.

The release copy in `dist/` is that archive. The app's offline UI previews are in `docs/screenshots/`; they were rendered from synthetic state, not a live headset.

## Source map

| Path | Purpose |
| --- | --- |
| `Sources/RecoveryCore.swift` | Pure upstream-derived checks, parser, report writer, paths |
| `Sources/RecoveryEngine.swift` | Gate read/change/restore, logcat window, AFTER checks |
| `Sources/PendingGate.swift` | Crash-safe rollback record |
| `Sources/ProcessRunner.swift` | Child processes and stoppable logcat capture |
| `Sources/ADBClient.swift` | ADB discovery, official Platform Tools install, device wrapper |
| `Sources/RecoveryViewModel.swift` | UI state machine and async operations |
| `Sources/Views.swift` | SwiftUI screens |
| `Sources/App.swift` | App entry point and quit guard |
| `Tests/RecoveryCoreTests.swift` | Synthetic tests, including a fake ADB and failure paths |
| `Tests/ViewModelFlowTests.swift` | End-to-end state-machine flow using a fake `adb` executable |
| `build.sh` | Tests, universal build, ad-hoc signing, packaging |
| `docs/UPSTREAM_README.md` | Unmodified upstream README from the source repository |

## Deliberate differences from the Windows script

- Native guided UI instead of a PowerShell console; multiple authorized headsets are selectable instead of relying on ADB's default device.
- GUI apps do not inherit the shell PATH, so ADB is looked up in common Homebrew/SDK/local locations.
- The optional Platform Tools download is the official macOS ZIP from Google, extracted under Application Support; no PATH modification.
- A pending rollback record and an explicit **Restore original value** flow survive crashes. The upstream PowerShell `finally` cannot run after an OS crash.
- Restoration is read back before the pending record is cleared.
- The pairing-success check no longer treats `Successfully paired?: false` as success merely because the substring `Successfully paired` appears. (Upstream's PowerShell `-match` would match that substring; the other PASS checks still required a healthy AFTER state.)
- `SecurityException` / allowlist denial from newer Horizon builds gets an explicit result message while still attempting restoration.
- Reports are written alongside the app's state in `~/Documents`, not inside the script folder.

## Upstream

Original project: <https://github.com/moneymag14/QuestPro-Controller-Recovery>

The upstream commits and public release contain the Windows PowerShell core and installer. Its original README is preserved at [`docs/UPSTREAM_README.md`](docs/UPSTREAM_README.md). The recovery mechanism is attributed to that project; this repository is the macOS implementation.
