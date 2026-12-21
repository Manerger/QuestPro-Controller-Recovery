import Foundation
import CryptoKit

enum AppPaths {
    static var applicationSupport: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("QuestPro Controller Recovery", isDirectory: true)
    }

    static var installedPlatformToolsRoot: URL {
        applicationSupport.appendingPathComponent("tools", isDirectory: true)
    }

    static var installedADB: URL {
        installedPlatformToolsRoot.appendingPathComponent("platform-tools/adb")
    }

    static var setupLogDirectory: URL {
        applicationSupport.appendingPathComponent("Setup Logs", isDirectory: true)
    }
}

/// Finds ADB in the locations used by Homebrew, Android Studio and a local
/// Google Platform Tools download. GUI apps launched from Finder do not inherit
/// the shell's full PATH, so the fixed locations matter.
enum ADBLocator {
    static func find() -> String? {
        let fm = FileManager.default
        var candidates: [String] = [
            AppPaths.installedADB.path,
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb"
        ]

        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for directory in path.split(separator: ":") {
                candidates.append(String(directory) + "/adb")
            }
        }

        var seen = Set<String>()
        for candidate in candidates {
            let normalized = URL(fileURLWithPath: candidate).standardizedFileURL.path
            guard seen.insert(normalized).inserted else { continue }
            if fm.isExecutableFile(atPath: normalized) {
                return normalized
            }
        }
        return nil
    }

    static func version(at path: String) -> String {
        let result = ProcessRunner.run(executablePath: path, arguments: ["version"])
        if result.exitCode != 0 { return "" }
        return result.trimmedCombined
    }
}

protocol LogcatCapture {
    func stop()
}

extension ManagedProcess: LogcatCapture {}

protocol RecoveryADB {
    func run(_ arguments: [String]) -> ProcessResult
    func startLogcat(outputURL: URL, errorURL: URL) throws -> LogcatCapture
}

/// ADB wrapper for one selected headset serial. Arguments are passed directly to
/// the child process, never through a shell, so device-provided text cannot be
/// interpreted as a shell command.
final class ADBClient: RecoveryADB {
    let adbPath: String
    let serial: String

    init(adbPath: String, serial: String) {
        self.adbPath = adbPath
        self.serial = serial
    }

    func run(_ arguments: [String]) -> ProcessResult {
        ProcessRunner.run(
            executablePath: adbPath,
            arguments: ["-s", serial] + arguments
        )
    }

    func startLogcat(outputURL: URL, errorURL: URL) throws -> LogcatCapture {
        try ProcessRunner.start(
            executablePath: adbPath,
            arguments: ["-s", serial, "logcat", "-v", "threadtime"],
            stdoutURL: outputURL,
            stderrURL: errorURL
        )
    }

    static func runGlobal(adbPath: String, arguments: [String]) -> ProcessResult {
        ProcessRunner.run(executablePath: adbPath, arguments: arguments)
    }

    static func listDevices(adbPath: String) -> (ProcessResult, [ADBDevice]) {
        let result = runGlobal(adbPath: adbPath, arguments: ["devices", "-l"])
        return (result, RecoveryLogic.parseDevices(result.combined))
    }
}

enum PlatformToolsInstallerError: Error, LocalizedError {
    case badResponse(Int)
    case extractionFailed(String)
    case adbMissing(String)

    var errorDescription: String? {
        switch self {
        case .badResponse(let code):
            return "Google's Platform Tools server returned HTTP \(code)."
        case .extractionFailed(let detail):
            return "The downloaded Platform Tools archive could not be extracted: \(detail)"
        case .adbMissing(let path):
            return "Platform Tools downloaded, but adb was not found at \(path)."
        }
    }
}

/// Optional, user-initiated install of Google's official macOS Platform Tools
/// ZIP. It never modifies PATH and keeps everything inside Application Support.
enum PlatformToolsInstaller {
    static let sourceURL = URL(string: "https://dl.google.com/android/repository/platform-tools-latest-darwin.zip")!

    static func install(into support: URL = AppPaths.applicationSupport) async throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: support, withIntermediateDirectories: true)

        let (temporaryDownload, response) = try await URLSession.shared.download(from: sourceURL)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw PlatformToolsInstallerError.badResponse((response as? HTTPURLResponse)?.statusCode ?? -1)
        }

        let stampFormatter = DateFormatter()
        stampFormatter.locale = Locale(identifier: "en_US_POSIX")
        stampFormatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = stampFormatter.string(from: Date())
        let zipURL = support.appendingPathComponent("platform-tools-\(stamp).zip")
        if fm.fileExists(atPath: zipURL.path) { try fm.removeItem(at: zipURL) }
        try fm.moveItem(at: temporaryDownload, to: zipURL)

        let zipData = try Data(contentsOf: zipURL)
        let digest = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()

        let toolsRoot = support.appendingPathComponent("tools", isDirectory: true)
        if fm.fileExists(atPath: toolsRoot.path) {
            try fm.removeItem(at: toolsRoot)
        }
        try fm.createDirectory(at: toolsRoot, withIntermediateDirectories: true)

        let extraction = ProcessRunner.run(
            executablePath: "/usr/bin/ditto",
            arguments: ["-x", "-k", zipURL.path, toolsRoot.path]
        )
        guard extraction.exitCode == 0 else {
            throw PlatformToolsInstallerError.extractionFailed(extraction.trimmedCombined)
        }

        let adbURL = toolsRoot.appendingPathComponent("platform-tools/adb")
        guard fm.isExecutableFile(atPath: adbURL.path) else {
            throw PlatformToolsInstallerError.adbMissing(adbURL.path)
        }
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adbURL.path)
        try? fm.removeItem(at: zipURL)

        let logDirectory = support.appendingPathComponent("Setup Logs", isDirectory: true)
        try? fm.createDirectory(at: logDirectory, withIntermediateDirectories: true)
        let logURL = logDirectory.appendingPathComponent("Setup_Log_\(stamp).txt")
        let log = [
            "TOOL_VERSION=macOS 1.0",
            "STARTED=\(Date())",
            "PLATFORM_TOOLS_SOURCE=\(sourceURL.absoluteString)",
            "PLATFORM_TOOLS_ZIP_SHA256=\(digest)",
            "PLATFORM_TOOLS_INSTALL=SUCCESS",
            "ADB_FOUND=\(adbURL.path)",
            ""
        ].joined(separator: "\n")
        try? log.write(to: logURL, atomically: true, encoding: .utf8)

        return adbURL.path
    }
}
