# Quest Pro Controller Recovery — Electron desktop

The same guided recovery workflow, rewritten for **macOS, Windows, and Linux**.
It uses Node's child-process API to run the platform's `adb`, so the Swift
app's behavior does not depend on macOS-only APIs.

## Run

Requires Node.js 22 or newer for development, or one of the packaged builds.

```bash
cd electron
npm install
npm test
npm start
```

`npm start` uses the development Electron binary. ADB is found in PATH,
Homebrew, the Android SDK, or the app's own Platform Tools folder. If none is
found, the app downloads Google's official macOS/Windows/Linux Platform Tools
ZIP into Electron's user-data directory and extracts it with `adm-zip`.

## Build installers

```bash
npm run dist:mac       # .dmg/.zip (depending on host tooling)
npm run dist:win       # NSIS + portable
npm run dist:linux     # AppImage
```

Build the Windows and Linux artifacts on the corresponding OS (or use the
GitHub Actions workflow). The renderer has no native dependencies;
`electron-builder` uses the platform icons in `build/`.

## Differences from the Swift app

- Same recovery sequence and same `OVRRemoteService` / DeviceConfig keys.
- Uses a per-user pending-rollback JSON in Electron user data.
- Uses Electron's own report directory under the OS Documents folder.
- On a **post-OTA re-key**, `KeyExchange succeeded` / `Peer cert valid?: true`
  counts as pairing evidence. The app still requires the healthy AFTER state.
- From v1.1.0 the Electron app has the opt-in, automatic v2.10 compatibility
  Shell fallback and hash-verified rollback; the SwiftUI and Android apps use
  the manual compatibility scripts.
- The macOS/Windows/Linux downloads are official Google Platform Tools; no
  system PATH changes.
- Actual device testing here was on macOS; Windows and Linux build paths and
  process invocations are implemented and shared from the same code, but not
  executed on separate Windows/Linux hardware in this session.

## Security

Renderer has `nodeIntegration: false` and `contextIsolation: true`; the
preload exposes a small fixed IPC API. Only local files are loaded. External
issue links open in the system browser.

## Horizon OS v2.10 compatibility Shell (built in from v1.1.0)

The app detects a DeviceConfig allowlist `SecurityException`. On the **Ready**
screen, tick **Use the Horizon OS v2.10 compatibility Shell if the gate is
rejected** to let the app handle the tested workaround automatically:

1. Verify the bundled signed v2.9 Shell APK's SHA-256 (`a9a90f8d…c8055f`).
2. Read the installed Shell APK path, save it through `adb exec-out cat`, hash
   the copy, and write `pending-shell.json` in Electron user data.
3. Install the bundled v2.9 Shell, verify that
   `android.permission.WRITE_DEVICE_CONFIG: granted=true`, then retry the gate.
4. After the gate is restored and verified, reinstall the saved original Shell,
   hash it on-device, require the hash to match the backup, and only then take
   the AFTER snapshot. A PASS requires this Shell restore success when the
   fallback was used.
5. If the app is interrupted, the Connection screen shows a **Compatibility
   Shell rollback is pending** card. It disables Continue and restores the
   DeviceConfig gate first (the compatibility Shell is still needed), then the
   original Shell.

The checkbox is opt-in and the swap only happens if the gate is actually
rejected. Without the checkbox, the normal gate flow is unchanged. The tested
APKs, checksums, and manual scripts are still available in
[`../compat/horizon-v210`](../compat/horizon-v210/README.md), and the SwiftUI
and Android implementations still require that manual step. See
[`../docs/LATEST_HORIZON_WORKAROUND.md`](../docs/LATEST_HORIZON_WORKAROUND.md)
for the analysis and live test.
