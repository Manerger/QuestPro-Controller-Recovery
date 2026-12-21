# Temporary Shell workaround for Horizon OS v2.10

Tested on a Quest 2 at build `52371960023100150` on 2026-12-21.

> **Electron v1.1.0+ automates this:** tick the compatibility-Shell option on the Ready
> screen. The app backs up the installed Shell, verifies and installs the bundled
> v2.9 APK, retries the gate, then reinstalls and SHA-256-verifies the saved original
> after the gate is restored. See [`../electron/README.md`](../electron/README.md#horizon-os-v210-compatibility-shell-built-in-from-v110).
> The manual procedure below remains for the SwiftUI and Android apps.

Horizon OS v2.10 blocks the pairing-recovery DeviceConfig key by removing
`android.permission.WRITE_DEVICE_CONFIG` from `com.android.shell`. The shell
still has `WRITE_ALLOWLISTED_DEVICE_CONFIG`, but
`oculus_shared_os_services/oculus_mobile_bypass_permissive_pairing` is not in
that allowlist. The result is the `SecurityException` reported in upstream
issue #3.

## What I compared

I downloaded these full OTA ZIPs from the [Quest 2 archive](https://cocaine.trade/Quest_2_firmware)
and extracted their `system` partitions:

| Build | Version | `com.android.shell` requests `WRITE_DEVICE_CONFIG`? |
| --- | --- | --- |
| [`52322490022300150`](https://files.cocaine.trade/firmware/meta/Quest%202/q2_52322490022300150.zip) | v2.9.0, Nov 3 2026 | yes |
| [`52371960020200150`](https://files.cocaine.trade/firmware/meta/Quest%202/q2_52371960020200150.zip) | v2.10.0, Nov 30 2026 | no |
| `52371960023100150` | v2.10.0, Dec 7 2026 (installed headset) | no |

Both the v2.9 and v2.10 `Shell.apk` files have the same package name,
version code 34, target SDK 34, and the same Meta signing certificate
(`55ba763637d4af13f7a0434a4111bc78fc5653e67e4a15769f48cb361536d557`).
In v2.9, the shell is granted `android.permission.WRITE_DEVICE_CONFIG` on
install, which makes the SettingsProvider allow the gate write. This is a
permission-manifest change and does not depend on the old DeviceConfig allowlist.

## Tested workaround

1. Back up the current Shell APK from the headset:

   ```bash
   adb exec-out cat /system/priv-app/Shell/Shell.apk > Shell-original.apk
   ```

2. Extract `Shell.apk` from the v2.9 full OTA:
   - unzip the v2.9 ZIP, extract `system.img` with `payload-dumper-go -p system`;
   - use `debugfs -R 'dump /system/priv-app/Shell/Shell.apk Shell-v2.9.apk' system.img`.

3. Install it as an update (no OS downgrade):

   ```bash
   adb install -r -d Shell-v2.9.apk
   adb shell dumpsys package com.android.shell \
     | grep -E 'codePath=/data/app|WRITE_DEVICE_CONFIG: granted'
   ```

   The output should show `codePath=/data/app/...` and
   `android.permission.WRITE_DEVICE_CONFIG: granted=true`.

4. Run the recovery app normally. The temporary gate write now succeeds.
   The app reads the old value, sets `true`, captures, restores the old value,
   and verifies the read-back.

5. Restore the original Shell once finished:

   ```bash
   adb install -r -d Shell-original.apk
   ```

   Then confirm the gate was left at its original value:

   ```bash
   adb shell device_config get oculus_shared_os_services oculus_mobile_bypass_permissive_pairing
   ```

On the test headset the gate was set `true`, read back as `true`, then set
back `false` before the patch was left in place for the live pairing run.
No other setting was changed. This is a temporary compatibility workaround,
not a guarantee, and it modifies a privileged system package. Restore the
original Shell after the recovery attempt.

The local backup from this test is in:

`~/Documents/QuestPro Controller Recovery/Compatibility Shell/`

## Separate firmware finding: how the controller interface works

Decompiling `CMSHeadset.apk` and related libraries from the supplied Quest Pro
backup shows that the controller management service does not speak Bluetooth
LE GATT:

- Pairing and control messages use protobuf `PulsaRpc` traffic sent through
  the vendor sensor HAL's `Zapper` interface. `SecurePairingUtils`/`KeyExchange`
  perform the certificate-backed pairing flow.
- After key exchange, the headset creates a Wi-Fi P2P group and sends the
  controller encrypted P2P connection info (SSID, passphrase, gateway address,
  and fixed addresses `192.168.43.150` / `192.168.43.250` for the controllers).
- The headset runs a local HTTP server on port 9000. It serves OTA metadata at
  `/mobile_release_updates` and `/firmware_ota_update`, and serves the signed
  controller image at `/ota_package` (or `/force_localota_package`).
- Controller OTA starts with the `StartOta` PulsaRpc message; progress and
  targets come back as `StartOtaAck`, `OtaProgress`, and `OtaTarget`.

The controller image is itself a full signed Android A/B package
(`oculus/starlet/starlet:14/...`, product `starlet`; found at
`system/system/firmware/starlet-otapackage.zip` in the supplied Quest Pro
firmware). An nRF52840 Bluetooth dongle alone is therefore not enough to
update the controller: the OTA file delivery is over Wi-Fi P2P, and the
control/authentication path is a proprietary PulsaRpc/Zapper stack. An nRF
sniffer might help study the low-level radio frames, but it cannot emulate the
headset's Wi-Fi P2P server or its secure pairing credentials by itself.


## Live result on the test Quest 2

After the Shell workaround, the first pass paired successfully and triggered
the controller's mandatory OTA. Because the app restored the gate as soon as
the logcat window ended, the controller's post-OTA key exchange rejected the
controller again. With the updated controller firmware, a second pass succeeded:
the log contains `Peer cert valid?: true` and `KeyExchange succeeded for right
controller`. After the gate returned to `false`, the right controller reported
`Status: Active`, `TrackingStatus: POSITION`, `Tracking Level: 6dof`, and
`Current state: Running`, with no `SECURITY_REJECTION`.

The original Shell was then reinstalled, the gate was confirmed `false`, and
no pending rollback record remained. The longer-term reconnect behavior after
a headset reboot was not tested in this session.
