#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ADB="${ADB:-adb}"
args=()
if [ -n "${ANDROID_SERIAL:-}" ]; then args=(-s "$ANDROID_SERIAL"); fi

echo "==> Installing signed v2.9 compatibility Shell"
"$ADB" "${args[@]}" install -r -d Shell-v2.9-52322490022300150.apk
echo "==> Checking the restored write permission"
"$ADB" "${args[@]}" shell dumpsys package com.android.shell | grep 'WRITE_DEVICE_CONFIG: granted' || true
echo "You can now run the recovery app. Restore with restore.sh when done."
