"use strict";

const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("desktop", {
  findAdb: () => ipcRenderer.invoke("adb:find"),
  probeAdb: (adbPath) => ipcRenderer.invoke("adb:probe", adbPath),
  runAdb: (adbPath, serial, args) => ipcRenderer.invoke("adb:run", adbPath, serial, args),
  startLogcat: (adbPath, serial, outputPath, errorPath) =>
    ipcRenderer.invoke("adb:startLogcat", adbPath, serial, outputPath, errorPath),
  stopLogcat: (id) => ipcRenderer.invoke("adb:stopLogcat", id),
  captureAdbToFile: (adbPath, serial, args, outputPath) =>
    ipcRenderer.invoke("adb:captureToFile", adbPath, serial, args, outputPath),
  makeReportPaths: () => ipcRenderer.invoke("report:makePaths"),
  pathsInfo: () => ipcRenderer.invoke("paths:info"),
  readFile: (filePath) => ipcRenderer.invoke("file:read", filePath),
  writeFile: (filePath, text, append = false) =>
    ipcRenderer.invoke("file:write", filePath, text, append),
  fileExists: (filePath) => ipcRenderer.invoke("file:exists", filePath),
  removeFile: (filePath) => ipcRenderer.invoke("file:remove", filePath),
  sha256File: (filePath) => ipcRenderer.invoke("file:sha256", filePath),
  showItemInFolder: (filePath) => ipcRenderer.invoke("shell:showItem", filePath),
  installPlatformTools: () => ipcRenderer.invoke("tools:install"),
  setBusy: (value) => ipcRenderer.invoke("app:setBusy", value),
});
