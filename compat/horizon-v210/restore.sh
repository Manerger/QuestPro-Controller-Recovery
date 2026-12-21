#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ADB="${ADB:-adb}"
args=()
if [ -n "${ANDROID_SERIAL:-}" ]; then args=(-s "$ANDROID_SERIAL"); fi

echo "==> Restoring the original v2.10 Shell"
"$ADB" "${args[@]}" install -r -d Shell-original-52371960023100150.apk
echo "==> Current pairing-recovery gate value"
"$ADB" "${args[@]}" shell device_config get oculus_shared_os_services oculus_mobile_bypass_permissive_pairing
