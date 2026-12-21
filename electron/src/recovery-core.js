/* Shared pure recovery logic, usable from Node tests and the Electron renderer. */
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.RecoveryCore = factory();
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  const NAMESPACE = "oculus_shared_os_services";
  const GATE_KEY = "oculus_mobile_bypass_permissive_pairing";
  const COMPAT_SHELL_NAME = "Shell-v2.9-52322490022300150.apk";
  const COMPAT_SHELL_SHA256 = "a9a90f8d5b8bc2dc23a774ae6ab81efd15dd6d2f0e61323f03d230b494c8055f";

  function regExpMatches(pattern, text) {
    return new RegExp(pattern, "i").test(text);
  }

  function normalizedLines(text) {
    return String(text || "").replace(/\r\n/g, "\n").replace(/\r/g, "\n").split("\n");
  }

  function escapeRegex(text) {
    return text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  }

  /** Extract the selected controller block. Same start/stop/150-line limits as the upstream core. */
  function controllerBlock(text, side) {
    const lines = normalizedLines(text);
    const sidePattern = "Paired device: .*Type:\\s+" + escapeRegex(side);
    const start = lines.findIndex((line) => regExpMatches(sidePattern, line));
    if (start < 0) return "";
    const output = [];
    const limit = Math.min(lines.length, start + 150);
    for (let i = start; i < limit; i++) {
      const line = lines[i];
      if (
        i > start &&
        regExpMatches("Paired device: .*Type:\\s+(Left|Right)", line) &&
        !regExpMatches("Type:\\s+" + escapeRegex(side), line)
      ) break;
      output.push(line);
    }
    return output.join("\n");
  }

  function trim(value) {
    return String(value == null ? "" : value).trim();
  }

  function isUnsetGateValue(value) {
    const v = trim(value);
    return v === "" || v.toLowerCase() === "null";
  }

  function restoreArguments(original) {
    if (isUnsetGateValue(original)) {
      return ["shell", "device_config", "delete", NAMESPACE, GATE_KEY];
    }
    return ["shell", "device_config", "put", NAMESPACE, GATE_KEY, trim(original)];
  }

  function gateRestored(original, restored) {
    const a = trim(original);
    const b = trim(restored);
    if (isUnsetGateValue(a)) return isUnsetGateValue(b);
    return a === b;
  }

  function gateRejectionMessage(output) {
    const lower = String(output || "").toLowerCase();
    if (
      lower.includes("securityexception") ||
      lower.includes("permission denial") ||
      lower.includes("permission denied") ||
      lower.includes("not in the allowlist") ||
      lower.includes("allowlist")
    ) {
      return "Horizon OS rejected the pairing-recovery setting. Your build likely enforces the DeviceConfig allowlist (upstream issue #3). The original setting was restored; no firmware was changed.";
    }
    return null;
  }

  function looksLikeCommandFailure(text) {
    const lower = String(text || "").toLowerCase();
    return (
      lower.includes("securityexception") ||
      lower.includes("permission denial") ||
      lower.includes("permission denied") ||
      lower.includes("allowlist") ||
      lower.includes("could not access the package manager") ||
      lower.includes("unknown command") ||
      lower.includes("unknown service") ||
      lower.includes("can't find service") ||
      lower.includes("cannot find service") ||
      lower.includes("exception:")
    );
  }

  /** Parse `adb devices -l` output. */
  function parseDevices(text) {
    const devices = [];
    const knownStates = new Set([
      "device", "unauthorized", "offline", "recovery", "sideload",
      "bootloader", "authorizing", "connecting", "no", "host",
    ]);
    for (const rawLine of normalizedLines(text)) {
      const line = rawLine.trim();
      if (!line || line.startsWith("*") || line.startsWith("List of devices") || line.startsWith("adb ")) continue;
      const fields = line.split(/\s+/);
      if (fields.length < 2 || !knownStates.has(fields[1])) continue;
      let state = fields[1];
      let rest = fields.slice(2);
      if (state === "no" && rest[0] === "permissions") {
        state = "no permissions";
        rest = rest.slice(1);
      }
      let model = null;
      for (const field of rest) {
        if (field.startsWith("model:")) model = field.slice(6).replace(/_/g, " ");
      }
      devices.push({ serial: fields[0], state, model, details: rest.join(" ") });
    }
    return devices;
  }

  /** Upstream's success regex is case-insensitive, but a bare substring of the negative line is not success. */
  function pairingSucceeded(log) {
    if (regExpMatches("cms_secure_pair_success", log) || regExpMatches("Secure pairing result:\\s*true\\b", log)) return true;
    for (const line of normalizedLines(log)) {
      if (regExpMatches("Successfully paired", line) && !regExpMatches("Successfully paired\\?\\s*:\\s*false", line)) return true;
    }
    return false;
  }

  function signature(block) {
    return {
      securityRejection: regExpMatches("SECURITY_REJECTION", block),
      blocked: regExpMatches("Status:\\s*Blocked|ExternalStatus:\\s*BLOCKED", block),
      trackingNone: regExpMatches("TrackingStatus:\\s*NONE", block),
    };
  }

  function signatureMatched(check) {
    return !!(check && check.securityRejection && check.blocked && check.trackingNone);
  }

  function afterCheck(block, pairLog, restored) {
    return {
      pairSuccess: pairingSucceeded(pairLog),
      active: regExpMatches("Status:\\s*Active", block),
      connected: regExpMatches("ExternalStatus:\\s*CONNECTED_(ACTIVE|INACTIVE)", block),
      trackingPosition: regExpMatches("TrackingStatus:\\s*POSITION", block),
      running: regExpMatches("Current state:\\s*Running", block),
      securityRejection: regExpMatches("SECURITY_REJECTION", block),
      gateRestored: !!restored,
    };
  }

  function afterPassed(a) {
    return !!(
      a &&
      a.pairSuccess && a.active && a.connected && a.trackingPosition &&
      a.running && !a.securityRejection && a.gateRestored
    );
  }

  /** Controller OTA is a native follow-up; keep the gate during it when the response indicates OTA. */
  function isOtaInProgress(block) {
    return regExpMatches("OTA:\\s*InProgress", block) ||
      regExpMatches("Current state:\\s*PerformOta", block) ||
      regExpMatches("ExternalStatus:\\s*(UPDATING|CONNECTED_ACTIVE_OTA)", block);
  }

  /** A right controller that has only been re-keyed after the OTA is still a successful recovery. */
  function keyExchangeSucceeded(pairLog) {
    return regExpMatches("KeyExchange succeeded", pairLog) || regExpMatches("Peer cert valid\\?:\\s*true", pairLog);
  }

  /** Parse the package:/data/.../base.apk line printed by `pm path com.android.shell`. */
  function parseShellApkPath(output) {
    const candidates = [];
    for (const rawLine of normalizedLines(output)) {
      const line = rawLine.trim();
      if (!line.startsWith("package:")) continue;
      const candidate = line.slice("package:".length).trim();
      if (candidate.startsWith("/") && candidate.endsWith(".apk")) candidates.push(candidate);
    }
    return candidates.find((value) => value.endsWith("/base.apk")) || candidates[0] || null;
  }

  /*
   * dumpsys package lists both WRITE_DEVICE_CONFIG and WRITE_ALLOWLISTED_DEVICE_CONFIG.
   * Find the granted=true line for the exact broad permission, not its allowlisted sibling.
   */
  function shellHasWriteDeviceConfig(dumpsys) {
    for (const rawLine of normalizedLines(dumpsys)) {
      const line = rawLine.trim();
      if (!line.startsWith("android.permission.WRITE_DEVICE_CONFIG:")) continue;
      if (/\bgranted=true\b/i.test(line)) return true;
    }
    return false;
  }

  function shellInstallSucceeded(output) {
    return normalizedLines(output).some((line) => line.trim() === "Success");
  }

  function parseSha256(output) {
    const match = String(output || "").match(/\b([0-9a-f]{64})\b/i);
    return match ? match[1].toLowerCase() : null;
  }

  function sanitizePem(pem) {
    return String(pem || "").replace(/\s+/g, " ").trim();
  }

  return {
    NAMESPACE,
    GATE_KEY,
    COMPAT_SHELL_NAME,
    COMPAT_SHELL_SHA256,
    regExpMatches,
    normalizedLines,
    controllerBlock,
    trim,
    isUnsetGateValue,
    restoreArguments,
    gateRestored,
    gateRejectionMessage,
    looksLikeCommandFailure,
    parseDevices,
    pairingSucceeded,
    signature,
    signatureMatched,
    afterCheck,
    afterPassed,
    isOtaInProgress,
    keyExchangeSucceeded,
    parseShellApkPath,
    shellHasWriteDeviceConfig,
    shellInstallSucceeded,
    parseSha256,
    sanitizePem,
  };
});
