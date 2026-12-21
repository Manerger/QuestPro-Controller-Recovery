"use strict";

const { app, BrowserWindow, ipcMain, dialog, shell } = require("electron");
const path = require("node:path");
const fs = require("node:fs");
const fsp = require("node:fs/promises");
const os = require("node:os");
const crypto = require("node:crypto");
const { spawn } = require("node:child_process");
const AdmZip = require("adm-zip");

const APP_NAME = "Quest Pro Controller Recovery";
const platform = process.platform;
const exeName = platform === "win32" ? "adb.exe" : "adb";
const runningLogcats = new Map();
let mainWindow = null;
let busy = false;

function pathCandidates() {
  const home = os.homedir();
  const sep = path.delimiter;
  const list = [];
  if (process.env.ADB_PATH) list.push(process.env.ADB_PATH);
  list.push(
    path.join(app.getPath("userData"), "platform-tools", "platform-tools", exeName),
    path.join(home, "Library", "Android", "sdk", "platform-tools", exeName),
    path.join(home, "Android", "Sdk", "platform-tools", exeName),
    "/opt/homebrew/bin/adb",
    "/usr/local/bin/adb",
    "/usr/bin/adb"
  );
  if (platform === "win32") {
    const local = process.env.LOCALAPPDATA || path.join(home, "AppData", "Local");
    const roaming = process.env.APPDATA || path.join(home, "AppData", "Roaming");
    list.push(
      path.join(local, "Android", "Sdk", "platform-tools", exeName),
      path.join(home, "scoop", "apps", "adb", "current", exeName),
      path.join(roaming, "Android", "Sdk", "platform-tools", exeName)
    );
  }
  for (const entry of String(process.env.PATH || "").split(sep)) {
    if (!entry) continue;
    list.push(path.join(entry, exeName));
  }
  return [...new Set(list.map((p) => path.resolve(p)))];
}

function findAdb() {
  for (const candidate of pathCandidates()) {
    try {
      const st = fs.statSync(candidate);
      if (!st.isFile()) continue;
      if (platform !== "win32") fs.accessSync(candidate, fs.constants.X_OK);
      return candidate;
    } catch {}
  }
  return null;
}

function resultFromBuffers(exitCode, stdout, stderr) {
  const out = stdout.toString("utf8");
  const err = stderr.toString("utf8");
  let combined;
  if (!err) combined = out;
  else if (!out) combined = err;
  else combined = out + (out.endsWith("\n") ? "" : "\n") + err;
  return { exitCode, stdout: out, stderr: err, combined };
}

function runProcess(executable, args, options = {}) {
  return new Promise((resolve) => {
    let child;
    try {
      child = spawn(executable, args, {
        windowsHide: true,
        stdio: ["ignore", "pipe", "pipe"],
        cwd: options.cwd,
        env: process.env,
      });
    } catch (error) {
      resolve(resultFromBuffers(127, "", String(error)));
      return;
    }
    const out = [];
    const err = [];
    let settled = false;
    const finish = (exitCode, extraError) => {
      if (settled) return;
      settled = true;
      if (extraError) err.push(Buffer.from(String(extraError)));
      resolve(resultFromBuffers(exitCode, Buffer.concat(out), Buffer.concat(err)));
    };
    child.stdout.on("data", (chunk) => out.push(chunk));
    child.stderr.on("data", (chunk) => err.push(chunk));
    child.on("error", (error) => finish(127, error && error.message ? error.message : error));
    child.on("close", (code) => finish(code == null ? 1 : code));
  });
}

async function probeAdb(adbPath) {
  const version = await runProcess(adbPath, ["version"]);
  const devices = await runProcess(adbPath, ["devices", "-l"]);
  return { version, devices };
}

async function makeReportPaths() {
  const base = path.join(app.getPath("documents"), "QuestPro Controller Recovery", "Reports");
  const now = new Date();
  const pad = (n) => String(n).padStart(2, "0");
  const stamp = `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}_${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}`;
  let directory = path.join(base, stamp);
  let usedStamp = stamp;
  let suffix = 2;
  while (fs.existsSync(directory)) {
    usedStamp = `${stamp}_${suffix}`;
    directory = path.join(base, usedStamp);
    suffix++;
  }
  await fsp.mkdir(directory, { recursive: true });
  return {
    directory,
    stamp: usedStamp,
    report: path.join(directory, `QuestPro_Recovery_Report_${usedStamp}.txt`),
    before: path.join(directory, `QuestPro_BEFORE_${usedStamp}.txt`),
    after: path.join(directory, `QuestPro_AFTER_${usedStamp}.txt`),
    pairing: path.join(directory, `QuestPro_PAIRING_${usedStamp}.txt`),
    pairingError: path.join(directory, `QuestPro_PAIRING_ERR_${usedStamp}.txt`),
  };
}

function startLogcat(adbPath, serial, outputPath, errorPath) {
  return new Promise((resolve, reject) => {
    fs.mkdirSync(path.dirname(outputPath), { recursive: true });
    const out = fs.createWriteStream(outputPath, { flags: "w" });
    const err = fs.createWriteStream(errorPath, { flags: "w" });
    let child;
    try {
      child = spawn(adbPath, ["-s", serial, "logcat", "-v", "threadtime"], {
        windowsHide: true,
        stdio: ["ignore", "pipe", "pipe"],
      });
    } catch (error) {
      out.end();
      err.end();
      reject(error);
      return;
    }
    const id = crypto.randomUUID();
    let settled = false;
    let closed = false;
    const streamsClosed = Promise.all([
      new Promise((done) => out.once("close", done)),
      new Promise((done) => err.once("close", done)),
    ]);
    child.stdout.pipe(out);
    child.stderr.pipe(err);
    child.once("spawn", () => {
      if (settled) return;
      settled = true;
      runningLogcats.set(id, { child, out, err, closed, streamsClosed });
      resolve(id);
    });
    child.once("error", (error) => {
      if (!settled) {
        settled = true;
        out.end();
        err.end();
        reject(error);
      }
    });
    child.on("close", () => {
      closed = true;
      const item = runningLogcats.get(id);
      if (item) item.closed = true;
    });
  });
}

function stopLogcat(id) {
  return new Promise((resolve) => {
    const item = runningLogcats.get(id);
    if (!item) {
      resolve();
      return;
    }
    const done = () => {
      runningLogcats.delete(id);
      resolve();
    };
    item.streamsClosed.then(done);
    if (item.closed || item.child.exitCode !== null) {
      item.out.end();
      item.err.end();
      return;
    }
    let hardKill = setTimeout(() => {
      try { item.child.kill("SIGKILL"); } catch {}
    }, 2000);
    item.child.once("close", () => {
      clearTimeout(hardKill);
      item.out.end();
      item.err.end();
    });
    try { item.child.kill(); } catch { item.out.end(); item.err.end(); }
  });
}

async function downloadPlatformTools() {
  const urls = {
    darwin: "https://dl.google.com/android/repository/platform-tools-latest-darwin.zip",
    linux: "https://dl.google.com/android/repository/platform-tools-latest-linux.zip",
    win32: "https://dl.google.com/android/repository/platform-tools-latest-windows.zip",
  };
  const url = urls[platform];
  if (!url) throw new Error(`No official Platform Tools download for ${platform}.`);
  const destination = path.join(app.getPath("userData"), "platform-tools");
  const zipPath = path.join(app.getPath("userData"), `platform-tools-${Date.now()}.zip`);
  await fsp.mkdir(path.dirname(destination), { recursive: true });
  const res = await fetch(url);
  if (!res.ok) throw new Error(`Google returned HTTP ${res.status}.`);
  const data = Buffer.from(await res.arrayBuffer());
  await fsp.writeFile(zipPath, data);
  const digest = crypto.createHash("sha256").update(data).digest("hex");
  if (fs.existsSync(destination)) await fsp.rm(destination, { recursive: true, force: true });
  const zip = new AdmZip(zipPath);
  zip.extractAllTo(path.dirname(destination), true);
  try { await fsp.chmod(path.join(destination, exeName), 0o755); } catch {}
  await fsp.rm(zipPath, { force: true });
  const logDir = path.join(app.getPath("userData"), "Setup Logs");
  await fsp.mkdir(logDir, { recursive: true });
  const setupLog = [
    "TOOL_VERSION=Electron 1.0",
    `STARTED=${new Date().toISOString()}`,
    `PLATFORM_TOOLS_SOURCE=${url}`,
    `PLATFORM_TOOLS_ZIP_SHA256=${digest}`,
    "PLATFORM_TOOLS_INSTALL=SUCCESS",
    `ADB_FOUND=${path.join(destination, exeName)}`,
    "",
  ].join("\n");
  await fsp.writeFile(path.join(logDir, `Setup_Log_${Date.now()}.txt`), setupLog, "utf8");
  return path.join(destination, exeName);
}

function setBusy(value) {
  busy = !!value;
}

async function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1010,
    height: 900,
    minWidth: 880,
    minHeight: 700,
    backgroundColor: "#f3f4f8",
    title: APP_NAME,
    show: false,
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
    },
  });
  mainWindow.setMenuBarVisibility(false);
  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https:\/\//.test(url)) shell.openExternal(url);
    return { action: "deny" };
  });
  mainWindow.webContents.on("will-navigate", (event, url) => {
    if (!url.startsWith("file:")) {
      event.preventDefault();
      if (/^https:\/\//.test(url)) shell.openExternal(url);
    }
  });
  if (process.env.QPR_UI_SNAPSHOT) {
    mainWindow.webContents.once("did-finish-load", () => {
      setTimeout(async () => {
        try {
          const image = await mainWindow.webContents.capturePage();
          await fsp.writeFile(process.env.QPR_UI_SNAPSHOT, image.toPNG());
        } catch (error) { console.error(error); }
        app.quit();
      }, 1800);
    });
  }
  await mainWindow.loadFile(path.join(__dirname, "renderer", "index.html"));
  mainWindow.once("ready-to-show", () => mainWindow.show());

  mainWindow.on("close", (event) => {
    if (busy && !app.isQuitting) {
      event.preventDefault();
      dialog.showMessageBox(mainWindow, {
        type: "warning",
        title: "Recovery is still running",
        message: "Recovery is still in progress",
        detail: "Wait for the capture window to finish and for the original DeviceConfig value to be restored. Closing is blocked while the gate can be changed.",
        buttons: ["Keep Waiting"],
      });
    }
  });
}

ipcMain.handle("adb:find", async () => findAdb());
ipcMain.handle("adb:probe", async (_event, adbPath) => probeAdb(adbPath));
ipcMain.handle("adb:run", async (_event, adbPath, serial, args) =>
  runProcess(adbPath, serial ? ["-s", serial, ...args] : args)
);
ipcMain.handle("adb:startLogcat", async (_event, adbPath, serial, outputPath, errorPath) =>
  startLogcat(adbPath, serial, outputPath, errorPath)
);
ipcMain.handle("adb:stopLogcat", async (_event, id) => stopLogcat(id));
ipcMain.handle("report:makePaths", async () => makeReportPaths());
ipcMain.handle("paths:info", async () => ({
  userData: app.getPath("userData"),
  documents: app.getPath("documents"),
  home: os.homedir(),
  platform,
  pending: path.join(app.getPath("userData"), "pending-gate.json"),
}));
ipcMain.handle("file:read", async (_event, filePath) => {
  try { return { ok: true, text: await fsp.readFile(filePath, "utf8") }; }
  catch (error) { return { ok: false, error: error.message }; }
});
ipcMain.handle("file:write", async (_event, filePath, text, append) => {
  try {
    await fsp.mkdir(path.dirname(filePath), { recursive: true });
    if (append) await fsp.appendFile(filePath, text, "utf8");
    else await fsp.writeFile(filePath, text, "utf8");
    return { ok: true };
  } catch (error) { return { ok: false, error: error.message }; }
});
ipcMain.handle("file:exists", async (_event, filePath) => {
  try { await fsp.access(filePath); return true; } catch { return false; }
});
ipcMain.handle("file:remove", async (_event, filePath) => {
  try { await fsp.rm(filePath, { force: true }); return { ok: true }; }
  catch (error) { return { ok: false, error: error.message }; }
});
ipcMain.handle("shell:showItem", async (_event, filePath) => {
  shell.showItemInFolder(filePath);
  return true;
});
ipcMain.handle("tools:install", async () => downloadPlatformTools());
ipcMain.handle("app:setBusy", async (_event, value) => setBusy(value));

app.whenReady().then(async () => {
  await createWindow();
  app.on("activate", async () => {
    if (BrowserWindow.getAllWindows().length === 0) await createWindow();
  });
});

app.on("before-quit", (event) => {
  if (busy) {
    event.preventDefault();
    dialog.showMessageBox({
      type: "warning",
      title: "Recovery is still running",
      message: "Recovery is still in progress",
      detail: "Wait for the capture window to finish and for the original DeviceConfig value to be restored.",
      buttons: ["Keep Waiting"],
    });
    return;
  }
  app.isQuitting = true;
});

app.on("window-all-closed", () => {
  if (process.platform !== "darwin") app.quit();
});
