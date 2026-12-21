import Foundation

// Build and run with:
//   bash build.sh
// or:
//   swiftc Sources/RecoveryCore.swift Sources/ProcessRunner.swift Sources/ADBClient.swift \
//     Sources/PendingGate.swift Sources/RecoveryEngine.swift Tests/RecoveryCoreTests.swift -o Build/recovery-tests
//
// All device text below is synthetic. No headset is needed.

final class FakeADB: RecoveryADB {
    var gateValue = "null"
    var afterText = ""
    var pairLog = ""
    var rejectGate = false
    var failLogcat = false
    var failRestoreVerification = false
    var failGateRead = false
    var calls: [[String]] = []

    func run(_ arguments: [String]) -> ProcessResult {
        calls.append(arguments)

        if arguments.starts(with: ["shell", "device_config", "get"]) {
            if failGateRead {
                return ProcessResult(exitCode: 1, stdout: "", stderr: "synthetic device_config failure")
            }
            return ProcessResult(exitCode: 0, stdout: gateValue + "\n", stderr: "")
        }
        if arguments == ["shell", "device_config", "put", RecoveryConstants.namespace, RecoveryConstants.gateKey, "true"] {
            if rejectGate {
                return ProcessResult(exitCode: 0, stdout: "", stderr: "java.lang.SecurityException: Permission denial for flag '\(RecoveryConstants.namespace)/\(RecoveryConstants.gateKey)'; allowlist permission granted, but must add flag to the allowlist.\n")
            }
            gateValue = "true"
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }
        if arguments == ["shell", "device_config", "delete", RecoveryConstants.namespace, RecoveryConstants.gateKey] {
            if !failRestoreVerification { gateValue = "null" }
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }
        if arguments.starts(with: ["shell", "device_config", "put", RecoveryConstants.namespace, RecoveryConstants.gateKey]) {
            if !failRestoreVerification { gateValue = arguments.last ?? gateValue }
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }
        if arguments == ["logcat", "-c"] {
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }
        if arguments == ["shell", "dumpsys", "OVRRemoteService"] {
            return ProcessResult(exitCode: 0, stdout: afterText, stderr: "")
        }
        return ProcessResult(exitCode: 0, stdout: "", stderr: "")
    }

    func startLogcat(outputURL: URL, errorURL: URL) throws -> LogcatCapture {
        calls.append(["START_LOGCAT"])
        if failLogcat {
            struct FakeError: Error, LocalizedError { var errorDescription: String? { "synthetic logcat failure" } }
            throw FakeError()
        }
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pairLog.write(to: outputURL, atomically: true, encoding: .utf8)
        try Data().write(to: errorURL)
        return FakeLogcatCapture()
    }
}

struct FakeLogcatCapture: LogcatCapture {
    func stop() {}
}

@main
struct RecoveryCoreTests {
    static func main() {
        do {
            let ok = try run()
            if !ok { exit(1) }
        } catch {
            print("Unexpected test error: \(error)")
            exit(1)
        }
    }

    private static func run() throws -> Bool {
        var count = 0
        var failures: [String] = []
        func check(_ value: @autoclosure () -> Bool, _ label: String, line: Int = #line) {
            count += 1
            if !value() { failures.append("line \(line): \(label)") }
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("qpr-tests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // ---- controller block extraction ----
        let beforeText = [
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
            "  second right block"
        ].joined(separator: "\r\n")
        let rightBlock = RecoveryLogic.controllerBlock(in: beforeText, side: .right)
        check(rightBlock.contains("AAAA") && rightBlock.contains("extra right detail"), "right block includes its own lines")
        check(!rightBlock.contains("BBBB") && !rightBlock.contains("second right block"), "right block stops at another controller type")
        check(RecoveryLogic.controllerBlock(in: beforeText, side: .left).contains("BBBB"), "left block extraction")
        check(RecoveryLogic.controllerBlock(in: "no controller here", side: .right).isEmpty, "missing block is empty")

        let manyLines = (["Paired device: MANY Type: Right"] + Array(repeating: "filler", count: 200)).joined(separator: "\n")
        let limited = RecoveryLogic.controllerBlock(in: manyLines, side: .right)
        check(limited.split(separator: "\n").count == 150, "150 line limit matches upstream")

        let signature = RecoveryLogic.signature(in: rightBlock)
        check(signature.securityRejection && signature.blocked && signature.trackingNone && signature.matched, "known failure signature")
        check(!RecoveryLogic.signature(in: "Status: Active\nTrackingStatus: POSITION").matched, "active controller is not the failure signature")
        check(!RecoveryLogic.signature(in: "Status: Blocked\nTrackingStatus: NONE").matched, "all three signature flags required")

        // ---- after-state and success logic ----
        let goodAfter = [
            "Paired device: AAAA Type: Right",
            "  Status: Active",
            "  ExternalStatus: CONNECTED_ACTIVE",
            "  TrackingStatus: POSITION",
            "  Current state: Running"
        ].joined(separator: "\n")
        let goodLog = "D ControllerManagement: cms_secure_pair_success (numAttempts=1)"
        let goodAfterCheck = RecoveryLogic.afterCheck(in: goodAfter, pairLog: goodLog, gateRestored: true)
        check(goodAfterCheck.passed, "complete after snapshot passes")
        check(RecoveryLogic.afterCheck(in: goodAfter, pairLog: "Successfully paired?: false", gateRestored: true).pairSuccess == false,
              "negative Successfully paired?: false is not success")
        check(RecoveryLogic.pairingSucceeded(log: "Successfully paired?: true"), "positive Successfully paired?: true is success")
        check(RecoveryLogic.pairingSucceeded(log: "Successfully paired device: X"), "paired-device message is success")
        check(RecoveryLogic.pairingSucceeded(log: "Secure pairing result: true, Successfully paired?: true"), "secure pairing true is success")
        check(!RecoveryLogic.pairingSucceeded(log: "Secure pairing result: false, Successfully paired?: false"), "failure log is not success")
        check(RecoveryLogic.afterCheck(in: goodAfter.replacingOccurrences(of: "CONNECTED_ACTIVE", with: "CONNECTED_INACTIVE"),
                                         pairLog: goodLog, gateRestored: true).connected, "connected inactive is accepted")
        check(!RecoveryLogic.afterCheck(in: goodAfter + "\nSECURITY_REJECTION", pairLog: goodLog, gateRestored: true).passed,
              "rejection in after block forces review")
        check(!RecoveryLogic.afterCheck(in: goodAfter, pairLog: goodLog, gateRestored: false).passed, "gate restore is required")
        check(!RecoveryLogic.afterCheck(in: goodAfter.replacingOccurrences(of: "Running", with: "VersionCheck"),
                                        pairLog: goodLog, gateRestored: true).running, "running state is required")
        check(!RecoveryLogic.afterCheck(in: goodAfter.replacingOccurrences(of: "Status: Active", with: "Status: Blocked"),
                                        pairLog: goodLog, gateRestored: true).active, "active state is required")
        check(!RecoveryLogic.afterCheck(in: goodAfter.replacingOccurrences(of: "TrackingStatus: POSITION", with: "TrackingStatus: NONE"),
                                        pairLog: goodLog, gateRestored: true).trackingPosition, "position tracking is required")

        // ---- DeviceConfig gate planning ----
        check(RecoveryLogic.isUnsetGateValue("null") && RecoveryLogic.isUnsetGateValue("") && !RecoveryLogic.isUnsetGateValue("true"), "unset gate values")
        check(RecoveryLogic.gateRestored(original: "null", restored: "null"), "null gate restored as null")
        check(RecoveryLogic.gateRestored(original: "", restored: "null"), "empty gate counts as unset")
        check(RecoveryLogic.gateRestored(original: "false", restored: "false"), "explicit false restored")
        check(!RecoveryLogic.gateRestored(original: "false", restored: "true"), "changed gate is not restored")
        check(RecoveryLogic.restoreArguments(original: "null") == ["shell", "device_config", "delete", RecoveryConstants.namespace, RecoveryConstants.gateKey],
              "null restoration deletes the key")
        check(RecoveryLogic.restoreArguments(original: "false") == ["shell", "device_config", "put", RecoveryConstants.namespace, RecoveryConstants.gateKey, "false"],
              "explicit original is put back")
        check(RecoveryLogic.gateRejectionMessage(output: "java.lang.SecurityException: Permission denial for flag ... allowlist ...")?.contains("Horizon OS rejected") == true,
              "allowlist exception has a clear diagnosis")
        check(RecoveryLogic.gateRejectionMessage(output: "true") == nil, "successful read is not an exception")

        // ---- adb devices parsing ----
        let deviceText = """
        * daemon not running; starting now at tcp:5037
        * daemon started successfully
        List of devices attached
        1WMHH8377Q1032          device product:hollywood model:Quest_Pro device:hollywood transport_id:1
        ABC123                  unauthorized transport_id:2
        OFFLINE1                 offline transport_id:3
        """
        let parsedDevices = RecoveryLogic.parseDevices(deviceText)
        check(parsedDevices.count == 3, "three device rows parsed")
        check(parsedDevices.first?.serial == "1WMHH8377Q1032" && parsedDevices.first?.isAuthorized == true, "authorized device parsed")
        check(parsedDevices.first?.model == "Quest Pro", "model underscores are display-friendly")
        check(parsedDevices[1].state == "unauthorized" && !parsedDevices[1].isAuthorized, "unauthorized device parsed")
        check(parsedDevices[2].state == "offline", "offline device parsed")

        // ---- report and path helpers ----
        let paths1 = try RecoveryPaths.make(baseDirectory: root, date: Date(timeIntervalSince1970: 1_700_000_000))
        let paths2 = try RecoveryPaths.make(baseDirectory: root, date: Date(timeIntervalSince1970: 1_700_000_000))
        check(paths1.stamp != paths2.stamp, "same-second report directories get a unique suffix")
        check(fm.fileExists(atPath: paths1.directory.path) && fm.fileExists(atPath: paths2.directory.path), "report directories exist")
        let writer = try ReportWriter(url: paths1.report)
        writer.line("FINAL_RESULT=PASS")
        writer.block("AFTER", "line one\nline two")
        let written = try String(contentsOf: paths1.report, encoding: .utf8)
        check(written.contains("FINAL_RESULT=PASS") && written.contains("=== AFTER ===") && written.contains("line two"), "report writer appends checkpoints")

        // ---- process runner ----
        let echo = ProcessRunner.run(executablePath: "/bin/echo", arguments: ["hello"])
        check(echo.exitCode == 0 && echo.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "hello", "echo process output")
        let failed = ProcessRunner.run(executablePath: "/bin/sh", arguments: ["-c", "echo err >&2; exit 7"])
        check(failed.exitCode == 7 && failed.stderr.contains("err"), "process exit code and stderr")
        let missing = ProcessRunner.run(executablePath: "/definitely/missing/adb", arguments: [])
        check(missing.exitCode != 0 && !missing.stderr.isEmpty, "missing executable reports an error")
        let captureOut = root.appendingPathComponent("capture.out")
        let captureErr = root.appendingPathComponent("capture.err")
        let managed = try ProcessRunner.start(
            executablePath: "/bin/sh",
            arguments: ["-c", "printf data; exec sleep 30"],
            stdoutURL: captureOut,
            stderrURL: captureErr
        )
        Thread.sleep(forTimeInterval: 0.15)
        managed.stop()
        check(!managed.isRunning, "managed long-running process is stopped")
        let captured = (try? String(contentsOf: captureOut, encoding: .utf8)) ?? ""
        check(captured == "data", "log capture file is complete after stop")

        // ---- full synthetic recovery runs ----
        func makePaths(_ name: String) throws -> RecoveryPaths {
            let base = root.appendingPathComponent(name, isDirectory: true)
            return try RecoveryPaths.make(baseDirectory: base, date: Date(timeIntervalSince1970: 1_700_000_000))
        }
        func makeRunner(adb: FakeADB, paths: RecoveryPaths, side: ControllerSide = .right,
                        window: Int = 2, progress: @escaping (RecoveryProgress) -> Void = { _ in }) throws -> RecoveryRunner {
            let pendingURL = paths.directory.appendingPathComponent("pending.json")
            return try RecoveryRunner(
                adb: adb, adbPath: "/synthetic/adb", serial: "SYNTHETIC", side: side,
                windowSeconds: window, paths: paths, beforeText: beforeText,
                pendingStore: PendingGateStore(url: pendingURL),
                sleep: { _ in }, progress: progress
            )
        }
        let successAfter = goodAfter
        let baseReport = "Quest Pro Controller Recovery\n"
        func hasNoPending(_ paths: RecoveryPaths) -> Bool {
            PendingGateStore(url: paths.directory.appendingPathComponent("pending.json")).load() == nil
        }

        let adbSuccess = FakeADB()
        adbSuccess.afterText = successAfter
        adbSuccess.pairLog = goodLog
        let successPaths = try makePaths("success")
        try baseReport.write(to: successPaths.report, atomically: true, encoding: .utf8)
        var seenProgress: [RecoveryProgress] = []
        let successRunner = try makeRunner(adb: adbSuccess, paths: successPaths) { seenProgress.append($0) }
        let success = successRunner.run()
        check(success.finalResult == .pass && success.after.passed, "synthetic recovery passes with all criteria")
        check(success.gateRestored && success.gateError == nil && success.errorMessage == nil, "successful gate restoration has no errors")
        check(adbSuccess.gateValue == "null", "success run restores null gate")
        check(adbSuccess.calls.contains(["shell", "device_config", "delete", RecoveryConstants.namespace, RecoveryConstants.gateKey]), "restore uses delete for unset original")
        check(seenProgress.contains(.capturing(remaining: 2)) && seenProgress.contains(.capturing(remaining: 1)), "capture countdown reports progress")
        check(seenProgress.contains(.restoringGate) && seenProgress.contains(.readingAfter), "restoration and after capture stages reported")
        check(hasNoPending(successPaths), "pending record cleared after verified restore")
        let successReport = try String(contentsOf: successPaths.report, encoding: .utf8)
        check(successReport.contains("ORIGINAL_GATE=[null]") && successReport.contains("TEMP_GATE=[true]") &&
              successReport.contains("RESTORED_GATE=[null]") && successReport.contains("FINAL_RESULT=PASS"), "report records gate and result")
        check(successReport.contains("CMS_SECURE_PAIR_SUCCESS=true") && successReport.contains("GATE_RESTORED=true"), "report records outcome checks")
        let savedAfter = try String(contentsOf: successPaths.after, encoding: .utf8)
        check(savedAfter.contains("Status: Active"), "AFTER dump is saved")

        let adbRejected = FakeADB()
        adbRejected.afterText = successAfter
        adbRejected.pairLog = goodLog
        adbRejected.rejectGate = true
        let rejectedPaths = try makePaths("rejected")
        try baseReport.write(to: rejectedPaths.report, atomically: true, encoding: .utf8)
        let rejected = try makeRunner(adb: adbRejected, paths: rejectedPaths).run()
        check(rejected.finalResult == .reviewRequired && rejected.gateError?.contains("Horizon OS rejected") == true, "allowlist denial is explained")
        check(!adbRejected.calls.contains(["START_LOGCAT"]), "no capture starts after gate rejection")
        check(adbRejected.gateValue == "null" && rejected.gateRestored, "gate rejection path still restores original")
        check(hasNoPending(rejectedPaths), "pending record cleared after rejected enable but verified restore")

        let adbLogFail = FakeADB()
        adbLogFail.afterText = successAfter
        adbLogFail.failLogcat = true
        let logFailPaths = try makePaths("logfail")
        try baseReport.write(to: logFailPaths.report, atomically: true, encoding: .utf8)
        let logFail = try makeRunner(adb: adbLogFail, paths: logFailPaths).run()
        check(logFail.finalResult == .reviewRequired && logFail.errorMessage?.contains("logcat") == true, "logcat launch failure is reported")
        check(adbLogFail.gateValue == "null" && logFail.gateRestored, "gate is restored after logcat launch failure")
        check(hasNoPending(logFailPaths), "pending record cleared after logcat failure restore")

        let adbRestoreFail = FakeADB()
        adbRestoreFail.afterText = successAfter
        adbRestoreFail.pairLog = goodLog
        adbRestoreFail.failRestoreVerification = true
        let restoreFailPaths = try makePaths("restorefail")
        try baseReport.write(to: restoreFailPaths.report, atomically: true, encoding: .utf8)
        let restoreFail = try makeRunner(adb: adbRestoreFail, paths: restoreFailPaths).run()
        check(restoreFail.finalResult == .reviewRequired && !restoreFail.gateRestored, "restore verification failure forces review")
        check(adbRestoreFail.gateValue == "true", "synthetic restore failure leaves gate changed")
        check(PendingGateStore(url: restoreFailPaths.directory.appendingPathComponent("pending.json")).load() != nil, "pending record survives a restore verification failure")

        let adbFalse = FakeADB()
        adbFalse.gateValue = "false"
        adbFalse.afterText = successAfter
        adbFalse.pairLog = goodLog
        let falsePaths = try makePaths("false")
        try baseReport.write(to: falsePaths.report, atomically: true, encoding: .utf8)
        let falseRun = try makeRunner(adb: adbFalse, paths: falsePaths).run()
        check(falseRun.finalResult == .pass && adbFalse.gateValue == "false", "explicit original false is put back")


        let adbFalsePair = FakeADB()
        adbFalsePair.afterText = successAfter
        adbFalsePair.pairLog = "D ControllerManagement: Secure pairing result: false, Successfully paired?: false"
        let falsePairPaths = try makePaths("falsepair")
        try baseReport.write(to: falsePairPaths.report, atomically: true, encoding: .utf8)
        let falsePair = try makeRunner(adb: adbFalsePair, paths: falsePairPaths).run()
        check(falsePair.finalResult == .reviewRequired && !falsePair.pairSuccess && falsePair.gateRestored, "negative paired?: false does not pass despite healthy after state")

        let adbReadFail = FakeADB()
        adbReadFail.afterText = successAfter
        adbReadFail.pairLog = goodLog
        adbReadFail.failGateRead = true
        let readFailPaths = try makePaths("readfail")
        try baseReport.write(to: readFailPaths.report, atomically: true, encoding: .utf8)
        let readFail = try makeRunner(adb: adbReadFail, paths: readFailPaths).run()
        check(readFail.finalResult == .reviewRequired && readFail.errorMessage?.contains("Could not safely read") == true, "failed original gate read is explained")
        check(!adbReadFail.calls.contains(where: { $0.contains("put") || $0.contains("delete") || $0 == ["START_LOGCAT"] }), "failed original gate read never changes the gate or starts capture")
        check(hasNoPending(readFailPaths), "failed original gate read never writes a pending record")

        let adbPending = FakeADB()
        adbPending.afterText = successAfter
        adbPending.pairLog = goodLog
        let pendingPaths = try makePaths("existingpending")
        try baseReport.write(to: pendingPaths.report, atomically: true, encoding: .utf8)
        let pendingURL = pendingPaths.directory.appendingPathComponent("pending.json")
        try PendingGateStore(url: pendingURL).save(PendingGate(serial: "SYNTHETIC", originalGate: "null", savedAt: Date()))
        let pendingOutcome = try makeRunner(adb: adbPending, paths: pendingPaths).run()
        check(pendingOutcome.finalResult == .reviewRequired && pendingOutcome.errorMessage?.contains("pending") == true, "existing unresolved rollback blocks a new attempt")
        check(adbPending.calls.isEmpty, "existing pending record prevents all new ADB changes")

        let passing = failures.isEmpty
        print("Recovery core tests: \(count) checks, \(failures.count) failure(s)")
        for failure in failures { print("FAIL: \(failure)") }
        print(passing ? "PASS" : "FAIL")
        return passing
    }
}
