import Foundation
import Darwin

struct ProcessResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String

    var combined: String {
        if stderr.isEmpty { return stdout }
        if stdout.isEmpty { return stderr }
        if stdout.hasSuffix("\n") { return stdout + stderr }
        return stdout + "\n" + stderr
    }

    var trimmedCombined: String {
        combined.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum ProcessRunnerError: Error, LocalizedError {
    case outputFile(String)
    case launch(String)

    var errorDescription: String? {
        switch self {
        case .outputFile(let detail): return "Could not create a temporary command output file: \(detail)"
        case .launch(let detail): return "Could not launch the command: \(detail)"
        }
    }
}

/// Runs host tools with stdout/stderr redirected to temporary files. Files avoid
/// pipe-buffer deadlocks while still allowing a long-running `adb logcat` process
/// to be stopped cleanly after a fixed window.
enum ProcessRunner {
    static func run(executablePath: String, arguments: [String]) -> ProcessResult {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("qpr-\(UUID().uuidString)", isDirectory: true)
        let outURL = tempDir.appendingPathComponent("stdout")
        let errURL = tempDir.appendingPathComponent("stderr")

        func cleanup() {
            try? fm.removeItem(at: tempDir)
        }

        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            guard fm.createFile(atPath: outURL.path, contents: nil),
                  fm.createFile(atPath: errURL.path, contents: nil) else {
                cleanup()
                return ProcessResult(exitCode: 127, stdout: "", stderr: "Could not create temporary output files.")
            }
        } catch {
            cleanup()
            return ProcessResult(exitCode: 127, stdout: "", stderr: error.localizedDescription)
        }

        guard let outHandle = try? FileHandle(forWritingTo: outURL),
              let errHandle = try? FileHandle(forWritingTo: errURL) else {
            cleanup()
            return ProcessResult(exitCode: 127, stdout: "", stderr: "Could not open temporary output files.")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outHandle
        process.standardError = errHandle

        do {
            try process.run()
        } catch {
            try? outHandle.close()
            try? errHandle.close()
            let message = "Could not launch \(executablePath): \(error.localizedDescription)"
            cleanup()
            return ProcessResult(exitCode: 127, stdout: "", stderr: message)
        }

        process.waitUntilExit()
        try? outHandle.close()
        try? errHandle.close()

        let stdout = readText(outURL)
        let stderr = readText(errURL)
        cleanup()
        return ProcessResult(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }

    static func start(executablePath: String, arguments: [String], stdoutURL: URL, stderrURL: URL) throws -> ManagedProcess {
        try ManagedProcess(
            executablePath: executablePath,
            arguments: arguments,
            stdoutURL: stdoutURL,
            stderrURL: stderrURL
        )
    }

    private static func readText(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Owns one long-running child process (used only for logcat). Stopping is
/// idempotent and waits for the process so the capture file is complete before
/// the caller restores the DeviceConfig gate.
final class ManagedProcess {
    let process: Process
    private let outHandle: FileHandle
    private let errHandle: FileHandle
    private var closed = false

    init(executablePath: String, arguments: [String], stdoutURL: URL, stderrURL: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: stdoutURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: stdoutURL.path) {
            guard fm.createFile(atPath: stdoutURL.path, contents: nil) else {
                throw ProcessRunnerError.outputFile(stdoutURL.path)
            }
        }
        if !fm.fileExists(atPath: stderrURL.path) {
            guard fm.createFile(atPath: stderrURL.path, contents: nil) else {
                throw ProcessRunnerError.outputFile(stderrURL.path)
            }
        }

        let outHandle = try FileHandle(forWritingTo: stdoutURL)
        let errHandle: FileHandle
        do {
            errHandle = try FileHandle(forWritingTo: stderrURL)
        } catch {
            try? outHandle.close()
            throw error
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outHandle
        process.standardError = errHandle

        do {
            try process.run()
            self.process = process
            self.outHandle = outHandle
            self.errHandle = errHandle
        } catch {
            try? outHandle.close()
            try? errHandle.close()
            throw ProcessRunnerError.launch(error.localizedDescription)
        }
    }

    var isRunning: Bool { process.isRunning }

    func stop() {
        if process.isRunning {
            process.terminate()

            let deadline = Date().addingTimeInterval(2)
            while process.isRunning && Date() < deadline {
                usleep(50_000)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        if !closed {
            // waitUntilExit is safe here: the process either exited or was killed above.
            process.waitUntilExit()
            try? outHandle.close()
            try? errHandle.close()
            closed = true
        }
    }

    deinit {
        if !closed {
            stop()
        }
    }
}
