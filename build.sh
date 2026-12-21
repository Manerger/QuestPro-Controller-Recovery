#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p Build
APP="Build/Quest Pro Controller Recovery.app"

echo "==> Running recovery-core tests"
swiftc -swift-version 5 \
    Sources/RecoveryCore.swift \
    Sources/ProcessRunner.swift \
    Sources/ADBClient.swift \
    Sources/PendingGate.swift \
    Sources/RecoveryEngine.swift \
    Tests/RecoveryCoreTests.swift \
    -o Build/recovery-tests
Build/recovery-tests

echo "==> Running synthetic ViewModel end-to-end flow test (fake adb subprocess)"
swiftc -swift-version 5 \
    Sources/RecoveryCore.swift \
    Sources/ProcessRunner.swift \
    Sources/ADBClient.swift \
    Sources/PendingGate.swift \
    Sources/RecoveryEngine.swift \
    Sources/RecoveryViewModel.swift \
    Tests/ViewModelFlowTests.swift \
    -o Build/viewmodel-flow-tests
Build/viewmodel-flow-tests

echo "==> Building universal macOS app (arm64 + x86_64)"
rm -rf "$APP" Build/QuestProControllerRecovery-arm64 Build/QuestProControllerRecovery-x86_64
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -whole-module-optimization -swift-version 5 -target arm64-apple-macos13 \
    Sources/*.swift -o Build/QuestProControllerRecovery-arm64
swiftc -O -whole-module-optimization -swift-version 5 -target x86_64-apple-macos13 \
    Sources/*.swift -o Build/QuestProControllerRecovery-x86_64

lipo -create \
    Build/QuestProControllerRecovery-arm64 \
    Build/QuestProControllerRecovery-x86_64 \
    -output "$APP/Contents/MacOS/QuestProControllerRecovery"

cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

echo "==> Signing locally (ad hoc, no Apple notarization)"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "==> Packaging"
ZIP="Build/QuestPro-Controller-Recovery-macOS.zip"
rm -f "$ZIP"
ditto -c -k --norsrc --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP" > "$ZIP.sha256"

mkdir -p dist
cp "$ZIP" dist/QuestPro-Controller-Recovery-macOS.zip
( cd dist && shasum -a 256 QuestPro-Controller-Recovery-macOS.zip > SHA256SUMS.txt )

echo
echo "Built:    $APP"
echo "Archive:  $ZIP"
echo "Release:  dist/QuestPro-Controller-Recovery-macOS.zip"
echo "Checksum: dist/SHA256SUMS.txt"
echo "Run:      open \"$APP\""
