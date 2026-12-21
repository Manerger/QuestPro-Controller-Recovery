# Horizon OS v2.10 Shell compatibility

This directory contains the **tested compatibility Shell** that makes the
pairing-recovery DeviceConfig gate writable on Quest 2 build
`52371960023100150`. It is the step that let the live Quest 2 pair its right
controller after Horizon OS v2.10 started rejecting the gate.

Horizon OS v2.10 stopped giving `com.android.shell` the broad
`android.permission.WRITE_DEVICE_CONFIG` permission. The signed v2.9 Shell
still requests that permission. Installing the v2.9 Shell as an update is a
temporary workaround — **not** an OS downgrade, and it does not flash
firmware.

| File | Purpose |
| --- | --- |
| `Shell-v2.9-52322490022300150.apk` | Signed v2.9 Shell that restores the write permission |
| `Shell-original-52371960023100150.apk` | Original Shell pulled from the test headset; reinstall to revert |
| `SHA256SUMS.txt` | SHA-256 checksums |

Both APKs have the same Meta signing certificate, package name, version code
34, and target SDK 34. The swap was tested on a real Quest 2: the gate was set
`true`, read back as `true`, and restored to `false`. After pairing, the
original Shell was reinstalled and the gate was confirmed `false`.

## Apply

Connect the Quest to a computer with ADB and run, from this directory:

```bash
adb install -r -d Shell-v2.9-52322490022300150.apk
adb shell dumpsys package com.android.shell | grep 'WRITE_DEVICE_CONFIG: granted'
```

You should see `codePath=/data/app/...` and
`android.permission.WRITE_DEVICE_CONFIG: granted=true`.

Now run the recovery app. When finished, **restore the original Shell**:

```bash
adb install -r -d Shell-original-52371960023100150.apk
adb shell device_config get oculus_shared_os_services oculus_mobile_bypass_permissive_pairing
```

The last command must print the original gate value (`false` in the tested
case). See `../../docs/LATEST_HORIZON_WORKAROUND.md` for the full comparison
and the controller-transport notes.

> This modifies a privileged system package. Keep the compatibility shell
> installed only long enough to complete the recovery, do not install it on a
> headset you do not own, and restore the original immediately afterward.
