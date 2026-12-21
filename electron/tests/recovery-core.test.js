"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const core = require("../src/recovery-core.js");

const BEFORE = [
  "noise",
  "Paired device: AAAA Type: Right",
  "  Status: Blocked",
  "  ExternalStatus: BLOCKED",
  "  TrackingStatus: NONE",
  "  Current state: KeyExchangeInitiated",
  "  SECURITY_REJECTION",
  "  extra right detail",
  "Paired device: BBBB Type: Left",
  "  Status: Active",
  "Paired device: CCCC Type: Right",
  "  second right block",
].join("\r\n");

const GOOD_AFTER = [
  "Paired device: AAAA Type: Right",
  "  Status: Active",
  "  ExternalStatus: CONNECTED_ACTIVE",
  "  TrackingStatus: POSITION",
  "  Current state: Running",
].join("\n");

test("controller block extraction stops at the other controller type", () => {
  const right = core.controllerBlock(BEFORE, "Right");
  assert.match(right, /AAAA/);
  assert.match(right, /extra right detail/);
  assert.doesNotMatch(right, /BBBB/);
  assert.doesNotMatch(right, /second right block/);
  assert.match(core.controllerBlock(BEFORE, "Left"), /BBBB/);
  assert.equal(core.controllerBlock("no controller here", "Right"), "");
});

test("controller block uses the upstream 150-line limit", () => {
  const many = ["Paired device: MANY Type: Right", ...Array(200).fill("filler")].join("\n");
  assert.equal(core.controllerBlock(many, "Right").split("\n").length, 150);
});

test("known failure signature requires all three flags", () => {
  const sig = core.signature(core.controllerBlock(BEFORE, "Right"));
  assert.deepEqual(sig, { securityRejection: true, blocked: true, trackingNone: true });
  assert.equal(core.signatureMatched(sig), true);
  assert.equal(core.signatureMatched(core.signature("Status: Active\nTrackingStatus: POSITION")), false);
  assert.equal(core.signatureMatched(core.signature("Status: Blocked\nTrackingStatus: NONE")), false);
});

test("after checks accept connected inactive and reject incomplete evidence", () => {
  const good = core.afterCheck(GOOD_AFTER, "cms_secure_pair_success", true);
  assert.equal(core.afterPassed(good), true);
  const inactive = core.afterCheck(GOOD_AFTER.replace("CONNECTED_ACTIVE", "CONNECTED_INACTIVE"), "cms_secure_pair_success", true);
  assert.equal(inactive.connected, true);
  assert.equal(core.afterPassed({ ...good, securityRejection: true }), false);
  assert.equal(core.afterPassed({ ...good, gateRestored: false }), false);
  assert.equal(core.afterPassed({ ...good, trackingPosition: false }), false);
});

test("paired?: false is not success just because the phrase occurs", () => {
  assert.equal(core.pairingSucceeded("Successfully paired?: false"), false);
  assert.equal(core.pairingSucceeded("Successfully paired?: true"), true);
  assert.equal(core.pairingSucceeded("Successfully paired device: X"), true);
  assert.equal(core.pairingSucceeded("Secure pairing result: true, Successfully paired?: true"), true);
  assert.equal(core.pairingSucceeded("Secure pairing result: false, Successfully paired?: false"), false);
  assert.equal(core.pairingSucceeded("cms_secure_pair_success"), true);
});

test("device config gate planning mirrors upstream", () => {
  assert.equal(core.isUnsetGateValue("null"), true);
  assert.equal(core.isUnsetGateValue(""), true);
  assert.equal(core.isUnsetGateValue("true"), false);
  assert.equal(core.gateRestored("null", "null"), true);
  assert.equal(core.gateRestored("", "null"), true);
  assert.equal(core.gateRestored("false", "false"), true);
  assert.equal(core.gateRestored("false", "true"), false);
  assert.deepEqual(core.restoreArguments("null"), ["shell", "device_config", "delete", core.NAMESPACE, core.GATE_KEY]);
  assert.deepEqual(core.restoreArguments("false"), ["shell", "device_config", "put", core.NAMESPACE, core.GATE_KEY, "false"]);
});

test("allowlist SecurityException gets a clear diagnosis", () => {
  const text = "java.lang.SecurityException: Permission denial for flag 'x'; allowlist permission granted, but must add flag to the allowlist.";
  assert.match(core.gateRejectionMessage(text), /Horizon OS rejected/);
  assert.equal(core.gateRejectionMessage("true"), null);
  assert.equal(core.looksLikeCommandFailure("SecurityException: permission denial"), true);
});

test("adb devices parser handles daemon lines and states", () => {
  const out = [
    "* daemon not running; starting now at tcp:5037",
    "* daemon started successfully",
    "List of devices attached",
    "1WMHH8377Q1032          device product:hollywood model:Quest_Pro device:hollywood transport_id:1",
    "ABC123                  unauthorized transport_id:2",
    "OFFLINE1                 offline transport_id:3",
  ].join("\n");
  const d = core.parseDevices(out);
  assert.equal(d.length, 3);
  assert.equal(d[0].serial, "1WMHH8377Q1032");
  assert.equal(d[0].state, "device");
  assert.equal(d[0].model, "Quest Pro");
  assert.equal(d[1].state, "unauthorized");
  assert.equal(d[2].state, "offline");
});

test("OTA and post-OTA re-key evidence are handled", () => {
  assert.equal(core.isOtaInProgress("OTA: InProgress\nCurrent state: PerformOta"), true);
  assert.equal(core.isOtaInProgress("Current state: Running"), false);
  const rekeyLog = "Nonce valid?: true; Peer cert valid?: true;\n55e9ba7e9394e5f6: KeyExchange succeeded for right controller.";
  assert.equal(core.keyExchangeSucceeded(rekeyLog), true);
  assert.equal(core.keyExchangeSucceeded("Peer cert valid?: false; KeyExchange failure Reason: LOCAL_SECURITY_REJECTION"), false);
});

test("Shell APK paths come from pm path output", () => {
  const out = "package:/data/app/~~abc==/com.android.shell-XYZ==/base.apk\r\n";
  assert.equal(core.parseShellApkPath(out), "/data/app/~~abc==/com.android.shell-XYZ==/base.apk");
  assert.equal(core.parseShellApkPath("package:/system/priv-app/Shell/Shell.apk\n"), "/system/priv-app/Shell/Shell.apk");
  assert.equal(core.parseShellApkPath("Error: package not found"), null);
});

test("broad WRITE_DEVICE_CONFIG is distinguished from the allowlisted permission", () => {
  const v210 = [
    "  install permissions:",
    "    android.permission.WRITE_ALLOWLISTED_DEVICE_CONFIG: granted=true",
  ].join("\n");
  assert.equal(core.shellHasWriteDeviceConfig(v210), false);
  const withAllowlist = v210 + "\n    android.permission.WRITE_DEVICE_CONFIG: granted=false";
  assert.equal(core.shellHasWriteDeviceConfig(withAllowlist), false);
  const compat = withAllowlist + "\n    android.permission.WRITE_DEVICE_CONFIG: granted=true";
  assert.equal(core.shellHasWriteDeviceConfig(compat), true);
  assert.equal(core.shellHasWriteDeviceConfig("android.permission.WRITE_DEVICE_CONFIG: granted=false\nandroid.permission.WRITE_DEVICE_CONFIG: granted=true"), true);
});

test("Shell install success is an exact Success line", () => {
  assert.equal(core.shellInstallSucceeded("Performing Streamed Install\nSuccess"), true);
  assert.equal(core.shellInstallSucceeded("Performing Streamed Install\r\nSuccess\r\n"), true);
  assert.equal(core.shellInstallSucceeded("Failure [INSTALL_FAILED_VERSION_DOWNGRADE]"), false);
  assert.equal(core.shellInstallSucceeded("Success: not really an install"), false);
});

test("sha256 and bundled compatibility APK identity are represented", () => {
  const hash = "a9a90f8d5b8bc2dc23a774ae6ab81efd15dd6d2f0e61323f03d230b494c8055f";
  assert.equal(core.parseSha256(hash + "  /data/app/base.apk\n"), hash);
  assert.equal(core.parseSha256("not a hash"), null);
  assert.equal(core.COMPAT_SHELL_SHA256, hash);
  assert.match(core.COMPAT_SHELL_NAME, /^Shell-v2\.9-.*\.apk$/);
});
