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
- The macOS/Windows/Linux downloads are official Google Platform Tools; no
  system PATH changes.
- Actual device testing here was on macOS; Windows and Linux build paths and
  process invocations are implemented and shared from the same code, but not
  executed on separate Windows/Linux hardware in this session.

## Security

Renderer has `nodeIntegration: false` and `contextIsolation: true`; the
preload exposes a small fixed IPC API. Only local files are loaded. External
issue links open in the system browser.

## Horizon OS v2.10 compatibility Shell

The app detects a DeviceConfig allowlist `SecurityException` and explains it,
but the tested compatibility Shell swap is a **manual step**. The APKs,
checksums, and apply/restore scripts are in
[`../compat/horizon-v210`](../compat/horizon-v210/README.md). Apply that step
before the capture on an affected v2.10 build, then restore the original Shell
when recovery finishes. See [`../docs/LATEST_HORIZON_WORKAROUND.md`](../docs/LATEST_HORIZON_WORKAROUND.md).
