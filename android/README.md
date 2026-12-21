# Quest Pro Controller Recovery — Android USB-host companion

This is a **separate native Android app**, not an Electron build. It lets an
Android phone act as the USB host and run ADB against a Quest over a USB-C OTG
adapter. iPhone is not supported: iOS does not expose USB host/ADB access.

## Requirements

- Android 8.0 (API 26) or later, with USB host / USB-C OTG support.
- USB debugging enabled and authorized on the Quest.
- USB-C OTG adapter/cable that lets the phone host the Quest.
- The phone approves the headset's USB access prompt; the headset approves the
  phone's ADB RSA prompt.

No desktop and no root on the phone are required. The app contains a USB bulk
transport plus the vendored [cgutman/AdbLib](https://github.com/cgutman/AdbLib)
ADB protocol implementation (BSD-style license in `adblib/LICENSE`).

## Build

Use JDK 17 or 21 and Android SDK Platform 36. The Android Studio bundled JDK
works well; Java 25 is too new for the current Gradle/AGP combination.

```bash
cd android
JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home" \
ANDROID_HOME="$HOME/Library/Android/sdk" \
./gradlew :app:testDebugUnitTest :app:assembleDebug
```

The debug APK is at `app/build/outputs/apk/debug/app-debug.apk`. A release
build (`./gradlew :app:assembleRelease`) is signed with the debug key because
this is a local utility; generate a proper release key if distributing it.

## What it runs

1. Connects ADB over the USB bulk endpoints with AdbLib.
2. Reads `dumpsys OVRRemoteService` and extracts the selected side.
3. Applies the same signature checks and safe gate read/set/restore sequence.
4. Captures `logcat -v threadtime` for the countdown.
5. Saves reports under the app's external files directory.

The implementation mirrors the desktop flow, including the `RECOVER` override
and explicit `SecurityException` reporting. The v2.10 compatibility Shell
workaround is a desktop-side procedure; if Horizon rejects the gate on the
current OS build, the app will report it and leave the gate untouched.

## Horizon OS v2.10 compatibility Shell

If the gate write is rejected with `SecurityException`, apply the tested
compatibility Shell from a computer first — see
[`../compat/horizon-v210`](../compat/horizon-v210/README.md). The Android app
does not install that privileged package itself; it reports the allowlist
rejection and restores the original gate. Restore the original Shell after
the recovery.
