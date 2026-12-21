"use strict";

const core = window.RecoveryCore;
const api = window.desktop;
const app = document.getElementById("app");
const STEP_LABELS = ["Connect", "Prepare", "Capture", "Result"];

const state = {
  pathsInfo: null,
  adbPath: null,
  adbVersion: "",
  devices: [],
  selectedSerial: null,
  probeError: null,
  checked: false,
  refreshing: false,
  installing: false,
  pendingGate: null,
  pendingMessage: "",
  pendingShell: null,
  pendingShellMessage: "",
  useCompatShell: false,
  phase: "connect",
  side: null,
  paths: null,
  beforeBlock: "",
  signature: null,
  override: "",
  windowSeconds: 60,
  captureStage: "",
  remaining: 0,
  outcome: null,
  finalResult: null,
  busy: false,
  error: null,
};

function esc(value) {
  return String(value == null ? "" : value).replace(/[&<>"']/g, (c) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  }[c]));
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function combined(result) {
  return (result && typeof result.combined === "string")
    ? result.combined
    : ((result && result.stdout) || "") + ((result && result.stdout && result.stderr && !result.stdout.endsWith("\n")) ? "\n" : "") + ((result && result.stderr) || "");
}

function joinFsPath(directory, name) {
  return String(directory).replace(/[\\/]+$/, "") + "/" + name;
}

async function writeFileChecked(filePath, text, append = false) {
  const result = await api.writeFile(filePath, text, append);
  if (!result || !result.ok) throw new Error((result && result.error) || "Could not write " + filePath);
}

async function hashFileChecked(filePath) {
  const result = await api.sha256File(filePath);
  if (!result || !result.ok || !result.sha256) throw new Error((result && result.error) || "Could not hash " + filePath);
  return result.sha256;
}

/**
 * Save the currently installed Shell APK, write a rollback record, install the bundled
 * signed v2.9 Shell and verify that WRITE_DEVICE_CONFIG is now granted.
 * Returns { ok, record, error }; the record is returned even on partial failure so the
 * caller can restore the original Shell in its cleanup phase.
 */
async function installCompatibilityShell(adbPath, serial, log = async () => {}) {
  const info = state.pathsInfo;
  let record = null;
  try {
    if (!info || !info.compatAvailable || !info.compatShell) {
      throw new Error("This build does not contain the Horizon v2.10 compatibility Shell files.");
    }
    const compatHash = await hashFileChecked(info.compatShell);
    if (compatHash !== core.COMPAT_SHELL_SHA256) {
      throw new Error("The bundled compatibility Shell failed its SHA-256 check. Refusing to install it.");
    }
    await log(`COMPAT_SHELL_HASH=${compatHash}`);

    const pathResult = await api.runAdb(adbPath, serial, ["shell", "pm", "path", "com.android.shell"]);
    const installedPath = core.parseShellApkPath(combined(pathResult));
    await log(`SHELL_ORIGINAL_APK_PATH=${installedPath || ""}`);
    if (!installedPath) throw new Error("Could not locate the installed Shell APK with pm path com.android.shell.");

    const backupPath = joinFsPath(
      info.shellBackupDir,
      `shell-original-${String(serial).replace(/[^A-Za-z0-9._-]/g, "_")}-${Date.now()}.apk`,
    );
    const capture = await api.captureAdbToFile(adbPath, serial, ["exec-out", "cat", installedPath], backupPath);
    await log(`SHELL_BACKUP_EXIT=${capture.exitCode}`, `SHELL_BACKUP_BYTES=${capture.bytes}`);
    if (capture.exitCode !== 0 || !(capture.bytes > 0)) {
      throw new Error("Could not save the current Shell APK before changing it. " + String(capture.stderr || "").trim().slice(0, 300));
    }
    const originalHash = await hashFileChecked(backupPath);
    await log(`SHELL_BACKUP_PATH=${backupPath}`);
    await log(`SHELL_BACKUP_HASH=${originalHash}`);

    record = {
      serial,
      backupPath,
      backupHash: originalHash,
      originalApkPath: installedPath,
      compatPath: info.compatShell,
      compatHash,
      savedAt: new Date().toISOString(),
    };
    await writeFileChecked(info.pendingShell, JSON.stringify(record, null, 2), false);
    state.pendingShell = record;
    await log("SHELL_ROLLBACK_RECORD=1");

    const install = await api.runAdb(adbPath, serial, ["install", "-r", "-d", info.compatShell]);
    const installOutput = combined(install).trim();
    await log(`SHELL_COMPAT_INSTALL_EXIT=${install.exitCode}`, `SHELL_COMPAT_INSTALL_OUTPUT=${installOutput.replace(/\n/g, " | ").slice(0, 300)}`);
    if (install.exitCode !== 0 || !core.shellInstallSucceeded(installOutput)) {
      throw new Error("ADB could not install the bundled compatibility Shell. " + installOutput.slice(0, 300));
    }

    const permission = await api.runAdb(adbPath, serial, ["shell", "dumpsys", "package", "com.android.shell"]);
    const granted = core.shellHasWriteDeviceConfig(combined(permission));
    await log(`SHELL_WRITE_DEVICE_CONFIG_GRANTED=${granted}`);
    if (!granted) throw new Error("The compatibility Shell installed, but Horizon still did not grant WRITE_DEVICE_CONFIG.");

    record.installed = true;
    await writeFileChecked(info.pendingShell, JSON.stringify(record, null, 2), false);
    return { ok: true, record };
  } catch (error) {
    return { ok: false, record, error: String(error && error.message ? error.message : error) };
  }
}

/** Reinstall the saved original Shell APK, then prove the installed file has the same SHA-256. */
async function restoreShellFromRecord(adbPath, serial, record, log = async () => {}) {
  try {
    if (!record || !record.backupPath || !record.backupHash) throw new Error("No original Shell APK backup was recorded.");
    if (!(await api.fileExists(record.backupPath))) throw new Error("The saved original Shell APK is missing: " + record.backupPath);

    const install = await api.runAdb(adbPath, serial, ["install", "-r", "-d", record.backupPath]);
    const installOutput = combined(install).trim();
    await log(`SHELL_RESTORE_INSTALL_EXIT=${install.exitCode}`, `SHELL_RESTORE_INSTALL_OUTPUT=${installOutput.replace(/\n/g, " | ").slice(0, 300)}`);
    if (install.exitCode !== 0 || !core.shellInstallSucceeded(installOutput)) {
      throw new Error("ADB could not reinstall the original Shell. " + installOutput.slice(0, 300));
    }

    const pathResult = await api.runAdb(adbPath, serial, ["shell", "pm", "path", "com.android.shell"]);
    const currentPath = core.parseShellApkPath(combined(pathResult));
    if (!currentPath) throw new Error("Could not locate the Shell APK after restoration.");
    const hashResult = await api.runAdb(adbPath, serial, ["shell", "sha256sum", currentPath]);
    const currentHash = core.parseSha256(combined(hashResult));
    await log(`SHELL_RESTORED_HASH=${currentHash || ""}`, `SHELL_EXPECTED_HASH=${record.backupHash}`);
    if (!currentHash) throw new Error("Could not hash the restored Shell APK.");
    if (currentHash !== record.backupHash) throw new Error("The restored Shell hash does not match the saved original Shell.");
    return { ok: true, hash: currentHash };
  } catch (error) {
    return { ok: false, error: String(error && error.message ? error.message : error) };
  }
}

function authorized() {
  return state.devices.filter((d) => d.state === "device");
}

function selectedDevice() {
  return authorized().find((d) => d.serial === state.selectedSerial) || null;
}

function stepIndex() {
  return { connect: 0, consent: 1, choose: 1, diagnosis: 1, ready: 1, capturing: 2, result: 3 }[state.phase] ?? 0;
}

function callout(tone, title, text) {
  const mark = tone === "success" ? "✓" : tone === "danger" ? "✕" : tone === "warning" ? "!" : "i";
  return `<div class="callout ${tone}"><span class="callout-mark">${mark}</span><div><strong>${esc(title)}</strong><p>${esc(text)}</p></div></div>`;
}

function card(title, body) {
  return `<section class="card">${title ? `<h3>${esc(title)}</h3>` : ""}${body}</section>`;
}

function step(number, title, text) {
  return `<div class="step"><span class="step-num">${number}</span><div><strong>${esc(title)}</strong><p>${esc(text)}</p></div></div>`;
}

function banner() {
  return state.error
    ? `<div class="global-error">${callout("danger", "Something went wrong", state.error)}</div>`
    : "";
}

function hero() {
  const idx = stepIndex();
  const steps = STEP_LABELS.map((label, i) => `
    <div class="stepper-item ${i === idx ? "current" : ""} ${i < idx ? "done" : ""}">
      <span class="dot">${i < idx ? "✓" : i + 1}</span><span>${label}</span>
    </div>${i < STEP_LABELS.length - 1 ? '<span class="step-line"></span>' : ""}`).join("");
  return `<header class="hero">
    <div class="brand"><div class="brand-icon">🎮</div>
      <div><h1>Quest Pro Controller Recovery</h1><p>Community pairing recovery · cross-platform desktop</p></div></div>
    <nav class="stepper" aria-label="Progress">${steps}</nav>
  </header>`;
}

function footer() {
  return `<footer><span>✓ No firmware or certificates are flashed. DeviceConfig is restored automatically.</span><span>Independent community tool</span></footer>`;
}

function connectionReadiness() {
  if (!state.checked) return "checking";
  if (!state.adbPath) return "noadb";
  if (state.probeError && authorized().length === 0) return "adberror";
  if (authorized().length) return "ready";
  if (state.devices.some((d) => d.state === "unauthorized")) return "unauthorized";
  if (state.devices.some((d) => d.state === "offline")) return "offline";
  return "nodevice";
}

function pendingCard() {
  if (!state.pendingGate) return "";
  const p = state.pendingGate;
  const can = selectedDevice() && state.selectedSerial === p.serial;
  return `<section class="pending-card">
    ${callout("warning", "Interrupted recovery needs attention", `A previous run for ${p.serial} kept the original DeviceConfig value [${p.originalGate}] but did not verify its restoration. Continue is locked until it is restored.`)}
    ${can
      ? `<button class="btn primary" data-action="restorePending" ${state.busy ? "disabled" : ""}>Restore original value</button>`
      : `<p class="muted">Reconnect and select headset ${esc(p.serial)} to restore it.</p>`}
    ${state.pendingMessage ? `<p class="pending-message">${esc(state.pendingMessage)}</p>` : ""}
  </section>`;
}

function pendingShellCard() {
  if (!state.pendingShell) return "";
  const p = state.pendingShell;
  const can = selectedDevice() && state.selectedSerial === p.serial;
  const waitingForGate = !!state.pendingGate;
  return `<section class="pending-card">
    ${callout("warning", "Compatibility Shell rollback is pending", `A previous run for ${p.serial} saved your original Shell APK before using the Horizon v2.10 compatibility Shell. It has not yet been proven that the original Shell is back.`)}
    <p class="mono small muted">Backup: ${esc(p.backupPath || "")}</p>
    ${waitingForGate
      ? `<p class="muted">Restore the original DeviceConfig value first — the compatibility Shell is still needed for that step. Then restore this Shell.</p>`
      : (!can ? `<p class="muted">Reconnect and select headset ${esc(p.serial)} to restore it.</p>` : "")}
    <button class="btn primary" data-action="restorePendingShell" ${(!can || waitingForGate || state.busy) ? "disabled" : ""}>Restore original Shell</button>
    ${state.pendingShellMessage ? `<p class="pending-message">${esc(state.pendingShellMessage)}</p>` : ""}
  </section>`;
}

function renderConnect() {
  const r = connectionReadiness();
  const auth = authorized();
  let adbBlock;
  if (state.adbPath) {
    adbBlock = `<div class="status-row"><span class="ok-mark">✓</span><div>
      <strong>ADB is available</strong>
      <p class="muted small">${esc(state.adbVersion.replace(/\n/g, " · "))}</p>
      <p class="mono small">${esc(state.adbPath)}</p></div></div>`;
    if (state.probeError) adbBlock += callout("danger", "ADB did not respond correctly", state.probeError);
  } else {
    adbBlock = `<p class="muted">Android Platform Tools were not found. You can download Google's official macOS/Windows/Linux build into the app's data folder; no admin password or PATH change is needed.</p>
      <div class="button-row"><button class="btn primary" data-action="installTools" ${state.installing || state.busy ? "disabled" : ""}>${state.installing ? "Downloading…" : "Download official Platform Tools…"}</button></div>`;
  }

  let connBlock = "";
  if (r === "checking") connBlock = `<p class="muted">Checking USB debugging and connected headsets…</p>`;
  else if (r === "noadb") connBlock = `<p class="muted">Install Android Platform Tools above, then check again.</p>`;
  else if (r === "adberror") connBlock = callout("danger", "Could not query devices", state.probeError || "ADB returned an error.");
  else if (r === "nodevice") connBlock = `<strong>No Quest detected</strong><p class="muted">Connect the headset with a data-capable USB cable, unlock it, and approve the USB debugging prompt. Then choose Check again.</p>`;
  else if (r === "unauthorized") connBlock = callout("warning", "USB debugging permission is needed", "Put on the headset, approve the USB debugging prompt (choose Always allow from this computer), then choose Check again.");
  else if (r === "offline") connBlock = callout("warning", "Quest is offline", "Reconnect the USB cable, unlock the headset, and choose Check again.");
  else if (r === "ready") {
    connBlock = `<div class="status-row"><span class="ok-mark">✓</span><div><strong>${auth.length === 1 ? "Authorized Quest connected" : auth.length + " authorized Quests connected"}</strong><p class="muted small">${esc(selectedDevice() ? (selectedDevice().model || "") + " — " + selectedDevice().serial : "")}</p></div></div>`;
    if (auth.length > 1) {
      connBlock += `<select id="deviceSelect" class="select">${auth.map((d) => `<option value="${esc(d.serial)}" ${d.serial === state.selectedSerial ? "selected" : ""}>${esc((d.model || "Quest") + " — " + d.serial)}</option>`).join("")}</select>`;
    }
  }

  return `<h2>Connect your Quest</h2>
    <p class="lede">The recovery runs through Android Debug Bridge (ADB) on this computer. Your headset does the pairing; the app reads its state and temporarily changes one pairing setting. If you opt in on the v2.10 build, it can also swap a system Shell package and restore the saved original automatically.</p>
    ${pendingCard()}
    ${pendingShellCard()}
    ${card("1 · Android Platform Tools", adbBlock)}
    ${card("2 · USB debugging connection", connBlock + `<div class="button-row"><button class="btn" data-action="refresh" ${state.refreshing || state.busy ? "disabled" : ""}>⟳ Check again</button>${state.refreshing ? '<span class="spinner"></span>' : ""}</div>`)}
    ${card("What this recovery does", `<p>▸ Saves an untouched BEFORE snapshot of the headset's controller state.</p>
      <p>▸ Temporarily enables the pairing-recovery DeviceConfig gate only after recording its exact original value.</p>
      <p>▸ Captures logcat while you start the controller pairing attempt in the Meta Horizon phone app.</p>
      <p>▸ Restores and verifies the original value, then saves an AFTER snapshot and a plain-text report.</p>
      <p>▸ On Horizon v2.10 you can opt in to a temporary Shell compatibility step. The app backs up your current Shell APK, installs the included signed v2.9 Shell, then restores and SHA-256-verifies the saved original after the gate is restored.</p>
      <p class="strong muted">It does not flash firmware, copy certificates or controller IDs, patch Meta apps, or modify the Quest OS image.</p>`)}
    ${callout("warning", "Newer Horizon OS builds may reject this key", "Horizon may enforce a DeviceConfig allowlist and return a SecurityException. This is upstream issue #3. On the next screen you can opt in to the bundled Horizon v2.10 compatibility Shell; it is installed temporarily and the original is restored and hash-verified before the final snapshot.")}
    <div class="button-row end"><a class="link" href="https://github.com/moneymag14/QuestPro-Controller-Recovery/issues/3" target="_blank" rel="noreferrer">Read upstream issue #3</a><span class="grow"></span>
      <button class="btn primary big" data-action="toConsent" ${r !== "ready" || state.pendingGate || state.pendingShell || state.busy ? "disabled" : ""}>Continue</button></div>`;
}

function renderConsent() {
  return `<h2>Before you begin</h2>
    <p class="lede">This is a community workaround for a specific controller pairing failure. It changes one headset setting temporarily, and on Horizon v2.10 can optionally perform a tightly scoped Shell compatibility swap with automatic restore. It does not flash your controller.</p>
    ${card("The exact sequence", `
      ${step(1, "Take a BEFORE snapshot", "Read the headset's controller state for the side you select. Nothing is changed in this step.")}
      ${step(2, "Check the known failure signature", "The rule looks for SECURITY_REJECTION, a blocked controller, and TrackingStatus: NONE. If it is absent, the upstream tool lets you type RECOVER to continue.")}
      ${step(3, "Record the original gate, then enable it temporarily", "The gate is oculus_shared_os_services / oculus_mobile_bypass_permissive_pairing. Its exact value is saved first, and a rollback record is written. If Horizon rejects the gate on v2.10, you can opt in to the bundled compatibility Shell on the next screen.")}
      ${step(4, "Capture your pairing attempt", "After the gate is enabled and logcat is running, you start the pairing attempt in the Meta Horizon phone app. The capture window is 60 seconds by default.")}
      ${step(5, "Restore, verify, and report", "The original value is put back automatically, read back for verification, and an AFTER snapshot plus report are saved.")}
    `)}
    ${card("Keep these conditions while it runs", `<p>▸ Keep the Quest connected by USB and stay in Developer Mode with USB debugging authorized.</p>
      <p>▸ Do not quit this app, disconnect the headset, or let the computer sleep during the capture.</p>
      <p>▸ If Meta Horizon offers an official controller update, let it finish. Do not interrupt it.</p>
      <p>▸ Do not deliberately unpair or reset a working controller to test this.</p>
      <p>▸ Recent Horizon OS builds may block the DeviceConfig key with a SecurityException. The app reports that and restores the original value. The opt-in compatibility Shell on the Ready screen can resolve this.</p>`)}
    ${callout("info", "No controller firmware is flashed", "There is no firmware image, certificate, serial, bootloader, or OS downgrade. The normal flow changes only the temporary DeviceConfig value. If you opt in to the v2.10 compatibility Shell, the app also saves your current Shell APK, installs the bundled signed v2.9 Shell, and restores and SHA-256-verifies your saved original before reporting.")}
    <div class="button-row"><button class="btn big" data-action="backConnect">Back</button><span class="grow"></span><button class="btn primary big" data-action="toChoose">I understand — choose controller</button></div>`;
}

function renderChoose() {
  const sideCard = (side) => {
    const selected = state.side === side;
    return `<button class="side-card ${selected ? "selected" : ""}" data-action="selectSide" data-side="${side}">
      <span class="side-letter ${selected ? "on" : ""}">${side === "Left" ? "L" : "R"}</span>
      <strong>${side === "Left" ? "Left Touch Pro" : "Right Touch Pro"}</strong>
      <span class="muted small">Pairing shortcut: ${side === "Left" ? "Menu + Y" : "Meta/Oculus + B"}</span>
    </button>`;
  };
  return `<h2>Which controller is failing?</h2>
    <p class="lede">Choose the Touch Pro controller you want the headset to pair. The app reads that controller's block from OVRRemoteService and does not unpair the other side.</p>
    <div class="side-grid">${sideCard("Left")}${sideCard("Right")}</div>
    ${state.side ? callout("info", state.side + " Touch Pro selected", state.side === "Left" ? "Hold Menu + Y on the LEFT controller until its status LED pulses." : "Hold Meta/Oculus + B on the RIGHT controller until its status LED pulses.") : ""}
    <div class="button-row"><button class="btn big" data-action="backConsent" ${state.busy ? "disabled" : ""}>Back</button><span class="grow"></span>
      ${state.busy ? '<span class="spinner"></span><span class="muted">Reading headset state…</span>' : ""}
      <button class="btn primary big" data-action="diagnose" ${!state.side || state.busy ? "disabled" : ""}>Take BEFORE snapshot</button></div>`;
}

function evidenceRow(title, detail, found) {
  return `<div class="evidence-row"><span class="evidence-icon ${found ? "found" : ""}">${found ? "!" : "○"}</span>
    <div><strong>${esc(title)}</strong><p class="muted small">${esc(detail)}</p></div>
    <span class="pill ${found ? "found" : ""}">${found ? "FOUND" : "not found"}</span></div>`;
}

function renderDiagnosis() {
  if (state.busy || !state.signature) {
    return `<div class="loading-block"><span class="big-spinner"></span><h2>Reading the BEFORE snapshot</h2><p class="muted">Running dumpsys OVRRemoteService on the selected headset…</p></div>`;
  }
  const sig = state.signature;
  const matched = core.signatureMatched(sig);
  return `<div class="title-with-pill"><h2>Diagnostic snapshot</h2><span class="tag">${state.side || ""} Touch Pro</span></div>
    <p class="lede">This reads only the selected controller's block. It is saved as the untouched BEFORE state.</p>
    ${card("Evidence for the known failure signature",
      evidenceRow("SECURITY_REJECTION", "The controller block contains this error text.", sig.securityRejection) +
      evidenceRow("Blocked controller", "Status: Blocked or ExternalStatus: BLOCKED", sig.blocked) +
      evidenceRow("TrackingStatus: NONE", "The controller is not tracking.", sig.trackingNone)
    )}
    ${matched
      ? callout("success", "Validated failure signature detected", "All three expected signals are present. This controller matches the community recovery case. Continue to prepare the pairing capture.")
      : callout("warning", "The exact failure signature was not found", "The upstream tool lets a tester continue anyway by typing RECOVER. The workaround may not help, but it still does not flash firmware.")}
    <p class="mono small muted">BEFORE saved to ${esc(state.paths ? state.paths.before : "")}</p>
    ${!matched ? card("Override the signature check", `<p class="muted">Type RECOVER exactly as shown. This is the upstream safety prompt, not a recommendation.</p>
      <div class="inline-control"><input id="overrideInput" class="text-input" value="${esc(state.override)}" placeholder="RECOVER" autocomplete="off" spellcheck="false" />
      <span id="overrideStatus" class="muted small">${state.override.trim().toUpperCase() === "RECOVER" ? "Override accepted" : "Not yet accepted"}</span></div>`) : ""}
    <details><summary>View the extracted controller block</summary><pre>${esc(state.beforeBlock || "(No matching controller block was found in the BEFORE output.)")}</pre></details>
    <div class="button-row"><button class="btn big" data-action="backChoose">Back to controller choice</button><span class="grow"></span>
      <button id="continueDiagnosis" class="btn primary big" data-action="continueDiagnosis" ${!matched && state.override.trim().toUpperCase() !== "RECOVER" ? "disabled" : ""}>${matched ? "Continue to recovery" : "Continue anyway"}</button></div>`;
}

function renderReady() {
  const s = state.side || "Right";
  const compatReady = !!(state.pathsInfo && state.pathsInfo.compatAvailable);
  return `<h2>Ready to capture the pairing attempt</h2>
    <p class="lede">The next button temporarily enables the pairing-recovery gate and starts logcat. You will start pairing only after the capture is running.</p>
    ${card("Set up in this order", `
      ${step(1, "Put only the " + s.toLowerCase() + " controller in pairing mode", (s === "Right" ? "Hold Meta/Oculus + B on the RIGHT controller until its status LED pulses." : "Hold Menu + Y on the LEFT controller until its status LED pulses.") + " Do this close to the next step.")}
      ${step(2, "Get the Meta Horizon phone app ready — do NOT start pairing yet", "On your phone, open Meta Horizon → Menu → Devices → your headset → Headset settings → Controllers. Do not tap Pair new controller until the PC timer is running.")}
      ${step(3, "Start the recovery capture here", "The app reads and records the original DeviceConfig value, temporarily enables it, clears old logcat, and starts capturing.")}
      ${step(4, "Start pairing in the Meta Horizon phone app immediately", "When the timer is shown, tap Pair new controller, choose " + s + ", then hold " + (s === "Right" ? "Meta/Oculus + B" : "Menu + Y") + " until the controller LED blinks. Keep the headset connected until the app restores and reads back the original gate.")}
    `)}
    ${card("Capture settings", `<div class="setting-row"><div><strong>Pairing capture window</strong><p class="muted small">The upstream default is 60 seconds. The gate is restored as soon as this window ends.</p></div>
      <input id="windowSecondsInput" class="text-input short" type="number" min="30" max="120" step="15" value="${state.windowSeconds}" /></div>`)}
    <section class="compat-box ${state.useCompatShell ? "on" : ""} ${compatReady ? "" : "unavailable"}">
      <label class="compat-label"><input type="checkbox" id="compatShellToggle" ${state.useCompatShell ? "checked" : ""} ${compatReady ? "" : "disabled"} />
        <span><strong>Use the Horizon OS v2.10 compatibility Shell if the gate is rejected</strong></span></label>
      <p class="muted small">Opt in if your headset returns a DeviceConfig <code>SecurityException</code>. Only then will the app check the bundled signed v2.9 Shell APK, save your current Shell, temporarily install it, and verify <code>WRITE_DEVICE_CONFIG</code>. The saved original Shell is reinstalled and SHA-256-verified before the AFTER snapshot.</p>
      <p class="muted small">This is a temporary privileged-package change, not an OS downgrade. The app records a separate rollback record before touching the Shell. ${compatReady ? "Tested on Quest 2 build 52371960023100150." : "The bundled compatibility Shell files were not found in this build."}</p>
    </section>
    ${callout("warning", "Keep this app open while it runs", "Quit is blocked during the capture and restoration. If the app is interrupted, a pending rollback record lets it offer a restore on the next launch.")}
    <div class="button-row"><button class="btn big" data-action="backDiagnosis">Back</button><span class="grow"></span>
      <button class="btn primary big" data-action="startRecovery">Enable gate & start ${state.windowSeconds}s capture</button></div>`;
}

function renderCapturing() {
  const s = state.side || "Right";
  const stage = state.captureStage;
  let title, detail;
  if (stage === "readingGate") { title = "Reading the original DeviceConfig value"; detail = "The value is recorded before anything is changed so it can be restored exactly."; }
  else if (stage === "enablingGate") { title = "Temporarily enabling the pairing-recovery gate"; detail = "This should only take a moment. If Horizon blocks the key, the app reports it and puts the original value back."; }
  else if (stage === "installingShell") { title = "Installing the Horizon v2.10 compatibility Shell"; detail = "The current Shell is backed up first. The app then installs the bundled signed v2.9 Shell and verifies that WRITE_DEVICE_CONFIG is granted. The original Shell will be restored and hash-verified after the gate is restored."; }
  else if (stage === "restoringGate") { title = "Restoring the original DeviceConfig value"; detail = "The pairing window has ended. The original value is being put back and read back for verification."; }
  else if (stage === "restoringShell") { title = "Restoring and verifying the original Shell"; detail = "The saved original Shell APK is being reinstalled. The app then hashes the installed Shell and requires it to match the saved backup before it takes the AFTER snapshot."; }
  else if (stage === "readingAfter") { title = "Reading the controller's updated state"; detail = "Waiting a few seconds for the controller state to settle, then requesting a fresh OVRRemoteService dump."; }
  else if (stage === "evaluating") { title = "Evaluating the evidence and writing the report"; detail = "Checking pairing success, connection, tracking, running state, rejection status, and gate restoration."; }
  else { title = "CAPTURE IS RUNNING NOW"; detail = "Logcat on the headset is recording the pairing exchange."; }
  const m = Math.floor(state.remaining / 60), sec = String(state.remaining % 60).padStart(2, "0");
  return `<h2>${stage === "capturing" ? "CAPTURE IS RUNNING NOW" : "Recovery in progress"}</h2>
    <p class="lede">Keep the USB cable connected and do not quit the app. The original DeviceConfig value will be restored automatically when this window ends.</p>
    <section class="card capture-card">
      ${stage === "capturing"
        ? `<div class="timer-row"><div class="timer"><span>${m}:${sec}</span><small>remaining</small></div><div><h3>Start the pairing attempt in the Meta Horizon phone app now.</h3><p>${esc(s === "Right" ? "Hold Meta/Oculus + B on the RIGHT controller until its status LED pulses." : "Hold Menu + Y on the LEFT controller until its status LED pulses.")}</p><p class="muted small">If Meta starts an official controller update, let it finish and do not interrupt it.</p></div></div>`
        : `<div class="loading-block"><span class="big-spinner"></span></div>`}
      <div class="capture-detail"><h3>${esc(title)}</h3><p class="muted">${esc(detail)}</p></div>
    </section>
    ${stage === "capturing" ? callout("warning", "Pair now", "The pairing-recovery gate is enabled and logcat is recording. Start the pairing attempt immediately; the app restores the original setting when the timer reaches zero.") : callout("info", "Please wait", "This step is automatic. Do not close the app or disconnect the headset while the gate is being read, changed, or restored.")}`;
}

function renderResult() {
  const out = state.outcome;
  if (!out) return `<p class="muted">No result is available.</p>`;
  const pass = state.finalResult === "PASS";
  const a = out.after;
  const chk = (ok, title, detail) => `<div class="check-row"><span class="${ok ? "check-ok" : "check-bad"}">${ok ? "✓" : "✕"}</span><div><strong>${esc(title)}</strong><p class="muted small">${esc(detail)}</p></div></div>`;
  const hasPending = !!(state.pendingGate || state.pendingShell);
  const canRetryCompat = !!(out.gateError && /Horizon OS rejected/i.test(out.gateError) && !out.shellUsed && !out.shellError && out.gateRestored && state.pathsInfo && state.pathsInfo.compatAvailable && !hasPending);
  return `<div class="result-head"><span class="result-icon ${pass ? "pass" : "review"}">${pass ? "✓" : "!"}</span><div><h2>${pass ? "Recovery PASS" : "Review required"}</h2>
      <p class="lede">${pass ? "The captured pairing evidence passed every check and the original DeviceConfig value was restored and verified." + (out.shellUsed ? " The original Shell was also reinstalled and hash-verified." : "") : "Not every PASS criterion was met. The files were kept for review. Do not assume the controller is fixed just because the run finished."}</p></div></div>
    ${out.gateError ? callout("danger", "Horizon rejected the pairing-recovery gate", out.gateError) : ""}
    ${out.errorMessage && out.errorMessage !== out.gateError ? callout("warning", "Recovery note", out.errorMessage) : ""}
    ${!out.gateRestored && state.pendingGate ? callout("danger", "The original setting is not verified", "A rollback record was kept. Go to the Connection screen and use Restore original value before another recovery.") : ""}
    ${out.shellUsed && out.shellRestored === true ? callout("success", "Horizon v2.10 compatibility Shell restored", "The temporary compatibility Shell was replaced with your saved original Shell; the SHA-256 matched the backup.") : ""}
    ${out.shellUsed && out.shellRestored === false ? (out.gateRestored
      ? callout("danger", "Original Shell is not verified", "The compatibility Shell rollback did not complete. Go to the Connection screen and restore the original Shell before you reconnect the controller.")
      : callout("warning", "Compatibility Shell kept in place", "The DeviceConfig gate was not verified, so the compatibility Shell was deliberately left installed. On the Connection screen, restore the gate first, then restore the original Shell.")) : ""}
    ${card("What the evidence says", `
      ${chk(out.pairSuccess, "Pairing succeeded in the captured log", "cms_secure_pair_success, Secure pairing result: true, KeyExchange succeeded, or a positive Successfully paired line")}
      ${chk(a.active, "Controller is Active", "Status: Active")}
      ${chk(a.connected, "Controller is connected", "ExternalStatus: CONNECTED_ACTIVE or CONNECTED_INACTIVE")}
      ${chk(a.trackingPosition, "Controller is tracking in position", "TrackingStatus: POSITION")}
      ${chk(a.running, "Controller state is Running", "Current state: Running")}
      ${chk(!a.securityRejection, "No SECURITY_REJECTION in AFTER", "The selected controller block no longer contains this rejection")}
      ${chk(a.gateRestored, "Original DeviceConfig value restored", "Original [" + out.originalGate + "] → read back [" + out.restoredGate + "]")}
      ${out.shellUsed ? chk(out.shellRestored === true, "Compatibility Shell restored and hash-verified", "The saved original Shell APK was reinstalled and its SHA-256 matched the backup") : ""}
    `)}
    ${state.paths ? card("Saved files", `<p class="mono small muted">${esc(state.paths.directory)}</p><p class="small">QuestPro_Recovery_Report · QuestPro_BEFORE · QuestPro_AFTER · QuestPro_PAIRING</p>`) : ""}
    <div class="button-row"><button class="btn big" data-action="showFiles">📁 Show saved files in Finder</button><span class="grow"></span>
      ${canRetryCompat ? `<button class="btn primary big" data-action="retryWithCompat">Retry with v2.10 compatibility Shell</button>` : ""}
      <button class="btn ${hasPending ? "primary" : ""} big" data-action="${hasPending ? "backConnect" : "runAgain"}">${hasPending ? "Go to Connection to restore" : (canRetryCompat ? "Start over" : "Run again")}</button></div>
    <p class="muted small">Share the report and logs privately. They can contain device IDs or serial numbers. If Meta offers an official controller update, let it finish and do not interrupt it.</p>`;
}

function render() {
  let body = "";
  switch (state.phase) {
    case "connect": body = renderConnect(); break;
    case "consent": body = renderConsent(); break;
    case "choose": body = renderChoose(); break;
    case "diagnosis": body = renderDiagnosis(); break;
    case "ready": body = renderReady(); break;
    case "capturing": body = renderCapturing(); break;
    case "result": body = renderResult(); break;
  }
  app.innerHTML = hero() + `<main class="page">${banner()}${body}</main>` + footer();
}

async function loadPending() {
  if (!state.pathsInfo) return;
  state.pendingGate = null;
  state.pendingShell = null;
  const r = await api.readFile(state.pathsInfo.pending);
  if (r.ok) {
    try {
      const p = JSON.parse(r.text);
      state.pendingGate = p && p.serial && typeof p.originalGate === "string" ? p : null;
    } catch { state.pendingGate = null; }
  }
  if (state.pathsInfo.pendingShell) {
    const s = await api.readFile(state.pathsInfo.pendingShell);
    if (s.ok) {
      try {
        const p = JSON.parse(s.text);
        state.pendingShell = p && p.serial && p.backupPath && p.backupHash ? p : null;
      } catch { state.pendingShell = null; }
    }
  }
}

async function refreshConnection() {
  if (state.refreshing) return;
  state.refreshing = true;
  state.error = null;
  render();
  try {
    const found = await api.findAdb();
    if (!found) {
      state.adbPath = null; state.adbVersion = ""; state.devices = []; state.selectedSerial = null; state.probeError = null; state.checked = true;
      return;
    }
    const probe = await api.probeAdb(found);
    state.adbPath = found;
    state.adbVersion = (combined(probe.version) || "").trim();
    state.devices = core.parseDevices(combined(probe.devices));
    state.checked = true;
    state.probeError = !state.adbVersion ? "adb version failed." : (probe.devices.exitCode !== 0 ? (combined(probe.devices) || "").trim() : null);
    const auth = authorized();
    if (!state.selectedSerial || !auth.some((d) => d.serial === state.selectedSerial)) state.selectedSerial = auth[0]?.serial || null;
    await loadPending();
  } catch (e) {
    state.error = String(e.message || e);
    state.checked = true;
  } finally {
    state.refreshing = false;
    render();
  }
}

async function installTools() {
  if (state.installing || state.busy) return;
  state.installing = true; state.error = null; render();
  try {
    await api.installPlatformTools();
    state.installing = false;
    await refreshConnection();
  } catch (e) {
    state.installing = false;
    state.error = "Android Platform Tools could not be installed: " + String(e.message || e);
    render();
  }
}

async function restorePending() {
  const p = state.pendingGate;
  if (!p || !state.adbPath) return;
  const dev = state.devices.find((d) => d.serial === p.serial && d.state === "device");
  if (!dev) { state.pendingMessage = "Reconnect the headset from the interrupted recovery (" + p.serial + ") and select it first."; render(); return; }
  state.busy = true; state.error = null; state.pendingMessage = ""; render();
  await api.setBusy(true);
  try {
    const rr = await api.runAdb(state.adbPath, p.serial, core.restoreArguments(p.originalGate));
    const read = await api.runAdb(state.adbPath, p.serial, ["shell", "device_config", "get", core.NAMESPACE, core.GATE_KEY]);
    const value = (combined(read) || "").trim();
    const ok = read.exitCode === 0 && !core.looksLikeCommandFailure(value) && core.gateRestored(p.originalGate, value);
    if (ok) {
      await api.removeFile(state.pathsInfo.pending);
      state.pendingGate = null;
      state.pendingMessage = "Original pairing-recovery setting restored: [" + value + "]";
    } else {
      state.pendingMessage = "Restoration could not be verified. Keep the headset connected and try again. " + (combined(rr) || "").trim();
    }
  } catch (e) { state.pendingMessage = String(e.message || e); }
  state.busy = false;
  await api.setBusy(false);
  await loadPending();
  render();
}

async function restorePendingShell() {
  const p = state.pendingShell;
  if (!p || !state.adbPath) return;
  if (state.pendingGate) { state.pendingShellMessage = "Restore the original DeviceConfig value first."; render(); return; }
  const dev = state.devices.find((d) => d.serial === p.serial && d.state === "device");
  if (!dev) { state.pendingShellMessage = "Reconnect and select headset " + p.serial + " first."; render(); return; }
  state.busy = true; state.error = null; state.pendingShellMessage = ""; render();
  await api.setBusy(true);
  try {
    const result = await restoreShellFromRecord(state.adbPath, p.serial, p, async (...lines) => {
      await api.writeFile(joinFsPath(state.pathsInfo.userData, "shell-restore.log"), lines.join("\n") + "\n", true);
    });
    if (result.ok) {
      await api.removeFile(state.pathsInfo.pendingShell);
      state.pendingShell = null;
      state.pendingShellMessage = "Original Shell restored and hash-verified: " + result.hash;
    } else {
      state.pendingShellMessage = "Shell restoration could not be verified: " + result.error;
    }
  } catch (e) { state.pendingShellMessage = String(e.message || e); }
  state.busy = false;
  await api.setBusy(false);
  await loadPending();
  render();
}


async function runDiagnosis() {
  if (state.busy || !state.side) return;
  state.error = null; state.busy = true; state.phase = "diagnosis"; render();
  try {
    const paths = await api.makeReportPaths();
    const res = await api.runAdb(state.adbPath, state.selectedSerial, ["shell", "dumpsys", "OVRRemoteService"]);
    const beforeText = combined(res);
    await api.writeFile(paths.before, beforeText, false);
    const block = core.controllerBlock(beforeText, state.side);
    const sig = core.signature(block);
    const reportLines = [
      `Quest Pro Controller Recovery — Electron ${state.pathsInfo.appVersion || "1.1.0"}`, `STARTED=${new Date().toISOString()}`,
      `ADB=${state.adbPath}`, `DEVICE=${state.selectedSerial}`, `SIDE=${state.side}`,
      `BEFORE_EXIT=${res.exitCode}`, "", "=== BEFORE ===", block, "",
      `BEFORE_SECURITY_REJECTION=${sig.securityRejection}`, `BEFORE_BLOCKED=${sig.blocked}`,
      `BEFORE_TRACKING_NONE=${sig.trackingNone}`, `KNOWN_FAILURE_SIGNATURE=${core.signatureMatched(sig)}`, "",
    ];
    await api.writeFile(paths.report, reportLines.join("\n"), false);
    state.paths = paths; state.beforeBlock = block; state.signature = sig; state.override = ""; state.busy = false; render();
  } catch (e) { state.error = "Could not take the BEFORE snapshot: " + String(e.message || e); state.busy = false; state.phase = "choose"; render(); }
}

async function startRecovery() {
  if (state.busy || state.phase !== "ready" || !state.paths) return;
  const adbPath = state.adbPath, serial = state.selectedSerial;
  const paths = state.paths, side = state.side;
  state.busy = true; state.error = null; state.phase = "capturing";
  state.captureStage = "readingGate"; state.remaining = state.windowSeconds;
  await api.setBusy(true);
  render();

  let originalGate = "", restoredGate = "", gateTouched = false, gateRestored = false;
  let gateError = null, errorMessage = null;
  let shellRecord = null, shellUsed = false, shellRestored = null, shellError = null;
  const log = (...lines) => api.writeFile(paths.report, lines.join("\n") + "\n", true);
  const getGate = async () => {
    const res = await api.runAdb(adbPath, serial, ["shell", "device_config", "get", core.NAMESPACE, core.GATE_KEY]);
    return { res, value: (combined(res) || "").trim() };
  };

  try {
    const original = await getGate();
    await log(`ORIGINAL_GATE_READ_EXIT=${original.res.exitCode}`);
    if (original.res.exitCode !== 0 || core.looksLikeCommandFailure(original.value)) {
      errorMessage = "Could not safely read the original pairing-recovery setting, so no change was attempted. " + original.value.slice(0, 350);
      await log(`ERROR=${errorMessage}`);
    } else {
      originalGate = original.value;
      await log(`ORIGINAL_GATE=[${originalGate}]`);
      try {
        await writeFileChecked(state.pathsInfo.pending, JSON.stringify({ serial, originalGate, savedAt: new Date().toISOString() }, null, 2), false);
      } catch (e) {
        errorMessage = "Could not write the rollback record; the headset was not modified. " + String(e.message || e);
        await log(`ERROR=${errorMessage}`);
      }
      if (!errorMessage) {
        gateTouched = true;
        state.captureStage = "enablingGate"; render();
        let put = await api.runAdb(adbPath, serial, ["shell", "device_config", "put", core.NAMESPACE, core.GATE_KEY, "true"]);
        await log(`GATE_PUT_EXIT=${put.exitCode}`);
        let temp = await getGate();
        await log(`TEMP_GATE=[${temp.value}]`);
        let rejection = core.gateRejectionMessage(combined(put) + "\n" + combined(temp.res));

        if (rejection && state.useCompatShell) {
          gateError = rejection;
          await log("V210_SHELL_FALLBACK_REQUESTED=1");
          state.captureStage = "installingShell"; render();
          const fallback = await installCompatibilityShell(adbPath, serial, log);
          shellRecord = fallback.record;
          if (!fallback.ok) {
            shellError = fallback.error;
            errorMessage = "The Horizon v2.10 compatibility Shell could not be enabled: " + fallback.error;
            await log(`SHELL_ERROR=${fallback.error}`);
          } else {
            shellUsed = true;
            await log("V210_COMPAT_SHELL_IN_USE=1");
            state.captureStage = "enablingGate"; render();
            put = await api.runAdb(adbPath, serial, ["shell", "device_config", "put", core.NAMESPACE, core.GATE_KEY, "true"]);
            await log(`GATE_PUT_RETRY_EXIT=${put.exitCode}`);
            temp = await getGate();
            await log(`TEMP_GATE_RETRY=[${temp.value}]`);
            rejection = core.gateRejectionMessage(combined(put) + "\n" + combined(temp.res));
            if (!rejection) gateError = null;
          }
        }

        if (!errorMessage) {
          if (rejection) {
            gateError = rejection; errorMessage = rejection;
            await log(`GATE_ERROR=${rejection}`);
          } else if (temp.res.exitCode !== 0 || temp.value !== "true") {
            gateError = errorMessage = "The recovery gate did not report true after it was enabled. " + temp.value.slice(0, 350);
            await log(`GATE_ERROR=${gateError}`);
          } else {
            gateError = null;
            const clear = await api.runAdb(adbPath, serial, ["logcat", "-c"]);
            await log(`LOGCAT_CLEAR_EXIT=${clear.exitCode}`);
            let captureId = null;
            try {
              captureId = await api.startLogcat(adbPath, serial, paths.pairing, paths.pairingError);
              await log("CAPTURE_STARTED=1");
              state.captureStage = "capturing"; state.remaining = state.windowSeconds; render();
              for (let remaining = state.windowSeconds; remaining > 0; remaining--) {
                state.remaining = remaining; render();
                await sleep(1000);
              }
              await api.stopLogcat(captureId); captureId = null;
              await log("CAPTURE_STOPPED=1");
            } catch (e) {
              errorMessage = "Could not start logcat: " + String(e.message || e);
              await log(`ERROR=${errorMessage}`);
            } finally {
              if (captureId) { try { await api.stopLogcat(captureId); } catch {} }
            }
          }
        }
      }
    }
  } catch (e) {
    errorMessage = errorMessage || String(e.message || e);
    await log(`ERROR=${errorMessage}`);
  }

  if (gateTouched) {
    state.captureStage = "restoringGate"; render();
    try {
      const restore = await api.runAdb(adbPath, serial, core.restoreArguments(originalGate));
      await log(`RESTORE_EXIT=${restore.exitCode}`);
      if (restore.exitCode !== 0) await log(`RESTORE_OUTPUT=${(combined(restore) || "").slice(0, 400).replace(/\n/g, " | ")}`);
      const read = await getGate();
      restoredGate = read.value;
      const readOK = read.res.exitCode === 0 && !core.looksLikeCommandFailure(restoredGate);
      gateRestored = readOK && core.gateRestored(originalGate, restoredGate);
      await log(`RESTORED_GATE=[${restoredGate}]`);
      if (gateRestored) {
        await api.removeFile(state.pathsInfo.pending);
      } else if (!errorMessage) {
        errorMessage = "The original pairing-recovery setting could not be verified after restoration. The pending rollback record was kept.";
        await log(`ERROR=${errorMessage}`);
      }
    } catch (e) {
      errorMessage = errorMessage || String(e.message || e);
      await log(`ERROR=${errorMessage}`);
    }
  }

  if (shellRecord && !gateRestored) {
    // The gate still needs the broad WRITE_DEVICE_CONFIG permission. Keep the compatibility
    // Shell in place so the pending gate can be restored first (the connection screen enforces
    // that order). The Shell rollback record stays on disk.
    shellRestored = false;
    await log("SHELL_RESTORE_DEFERRED=1");
    await log("SHELL_RESTORE_DEFERRED_REASON=DeviceConfig gate not verified; compatibility Shell kept so the gate can be restored first");
  } else if (shellRecord) {
    state.captureStage = "restoringShell"; render();
    const shellRestore = await restoreShellFromRecord(adbPath, serial, shellRecord, log);
    if (shellRestore.ok) {
      shellRestored = true;
      await log("SHELL_RESTORED_VERIFIED=1");
      const removed = await api.removeFile(state.pathsInfo.pendingShell);
      if (removed && removed.ok) state.pendingShell = null;
    } else {
      shellRestored = false;
      shellError = shellError ? shellError + " " + shellRestore.error : shellRestore.error;
      errorMessage = errorMessage ? errorMessage + " " + shellRestore.error : "The original Shell could not be restored and verified: " + shellRestore.error;
      await log(`SHELL_ERROR=${shellRestore.error}`);
      await log(`ERROR=${errorMessage}`);
    }
  }

  state.captureStage = "readingAfter"; render();
  await sleep(3000);
  let afterRes;
  try {
    afterRes = await api.runAdb(adbPath, serial, ["shell", "dumpsys", "OVRRemoteService"]);
    await api.writeFile(paths.after, combined(afterRes), false);
  } catch (e) {
    afterRes = { exitCode: 1, combined: "" };
    if (!errorMessage) errorMessage = "Could not save the AFTER dump: " + String(e.message || e);
    await log(`ERROR=${errorMessage}`);
  }
  const afterBlock = core.controllerBlock(combined(afterRes), side);
  let pairText = "";
  const pairRead = await api.readFile(paths.pairing);
  if (pairRead.ok) pairText = pairRead.text || "";
  const afterPlain = core.afterCheck(afterBlock, pairText, gateRestored);
  const rekey = core.keyExchangeSucceeded(pairText);
  const pairEvidence = afterPlain.pairSuccess || rekey;
  const after = { ...afterPlain, pairSuccess: pairEvidence };
  await log(`CMS_SECURE_PAIR_SUCCESS=${afterPlain.pairSuccess}`);
  await log(`KEY_EXCHANGE_SUCCESS=${rekey}`);
  await log(`SHELL_USED=${shellUsed}`);
  if (shellRecord) await log(`SHELL_RESTORED=${shellRestored === true}`);
  await log("", "=== AFTER ===", afterBlock, "",
    `AFTER_ACTIVE=${after.active}`, `AFTER_CONNECTED=${after.connected}`, `AFTER_POSITION=${after.trackingPosition}`,
    `AFTER_RUNNING=${after.running}`, `AFTER_SECURITY_REJECTION=${after.securityRejection}`,
    `GATE_RESTORED=${after.gateRestored}`);
  const passed = core.afterPassed(after) && !errorMessage && shellRestored !== false;
  const finalResult = passed ? "PASS" : "REVIEW_REQUIRED";
  await log(`FINAL_RESULT=${finalResult}`);
  if (errorMessage) await log(`ERROR_DETAIL=${errorMessage}`);

  state.outcome = { after, finalResult, gateRestored, gateError, errorMessage, originalGate, restoredGate, pairSuccess: pairEvidence, shellUsed, shellRestored, shellError };
  state.finalResult = finalResult;
  state.phase = "result"; state.busy = false;
  await api.setBusy(false);
  await loadPending();
  render();
}

async function retryWithCompat() {
  if (state.busy || state.phase !== "result") return;
  if (!state.pathsInfo || !state.pathsInfo.compatAvailable) {
    state.error = "The bundled compatibility Shell files are not available in this build.";
    render();
    return;
  }
  state.useCompatShell = true;
  state.outcome = null;
  state.finalResult = null;
  state.error = null;
  state.captureStage = "";
  state.remaining = 0;
  state.phase = "ready";
  if (state.paths) await api.writeFile(state.paths.report, "RETRY_WITH_V210_COMPAT_SHELL=1\n", true);
  render();
}

function resetRun() {
  if (state.pendingGate || state.pendingShell) { state.phase = "connect"; render(); return; }
  state.useCompatShell = false;
  state.phase = "choose";
  state.paths = null; state.signature = null; state.beforeBlock = ""; state.override = "";
  state.outcome = null; state.finalResult = null; state.captureStage = ""; state.remaining = 0; state.error = null;
  render();
}

app.addEventListener("click", async (event) => {
  const el = event.target.closest("[data-action]");
  if (!el || el.disabled) return;
  const action = el.dataset.action;
  switch (action) {
    case "refresh": refreshConnection(); break;
    case "installTools": installTools(); break;
    case "toConsent": state.error = null; state.phase = "consent"; render(); break;
    case "backConnect":
      state.error = null; state.pendingMessage = ""; state.phase = "connect"; render(); refreshConnection(); break;
    case "toChoose": state.error = null; state.phase = "choose"; render(); break;
    case "backConsent": state.error = null; state.phase = "consent"; render(); break;
    case "selectSide": state.side = el.dataset.side; state.error = null; state.override = ""; render(); break;
    case "diagnose": runDiagnosis(); break;
    case "backChoose": state.phase = "choose"; state.error = null; render(); break;
    case "continueDiagnosis": {
      if (!state.signature) break;
      if (!core.signatureMatched(state.signature) && state.override.trim().toUpperCase() !== "RECOVER") break;
      if (!core.signatureMatched(state.signature)) await api.writeFile(state.paths.report, "OVERRIDE_ACCEPTED=RECOVER\n", true);
      state.error = null; state.phase = "ready"; render(); break;
    }
    case "backDiagnosis": state.phase = "diagnosis"; state.error = null; render(); break;
    case "startRecovery": startRecovery(); break;
    case "showFiles": if (state.paths) api.showItemInFolder(state.paths.report); break;
    case "runAgain": resetRun(); break;
    case "retryWithCompat": retryWithCompat(); break;
    case "restorePending": restorePending(); break;
    case "restorePendingShell": restorePendingShell(); break;
  }
});

app.addEventListener("input", (event) => {
  if (event.target.id === "overrideInput") {
    state.override = event.target.value;
    const ok = core.signatureMatched(state.signature) || state.override.trim().toUpperCase() === "RECOVER";
    const btn = document.getElementById("continueDiagnosis");
    if (btn) btn.disabled = !ok;
    const status = document.getElementById("overrideStatus");
    if (status) status.textContent = ok ? "Override accepted" : "Not yet accepted";
  }
  if (event.target.id === "windowSecondsInput") {
    const n = Number(event.target.value);
    if (Number.isFinite(n)) state.windowSeconds = Math.max(30, Math.min(120, Math.round(n / 15) * 15));
  }
});

app.addEventListener("change", (event) => {
  if (event.target.id === "deviceSelect") {
    state.selectedSerial = event.target.value;
    state.pendingMessage = "";
    render();
  }
  if (event.target.id === "windowSecondsInput") {
    event.target.value = state.windowSeconds;
    const btn = document.querySelector('[data-action="startRecovery"]');
    if (btn) btn.textContent = "Enable gate & start " + state.windowSeconds + "s capture";
  }
  if (event.target.id === "compatShellToggle") {
    state.useCompatShell = event.target.checked;
    const box = event.target.closest(".compat-box");
    if (box) box.classList.toggle("on", state.useCompatShell);
  }
});

(async function init() {
  state.pathsInfo = await api.pathsInfo();
  await loadPending();
  render();
  await refreshConnection();
})();
