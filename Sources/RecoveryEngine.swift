import Foundation

enum RecoveryProgress: Equatable, Sendable {
    case readingGate
    case enablingGate
    case capturing(remaining: Int)
    case restoringGate
    case readingAfter
    case evaluating
}

struct RecoveryOutcome: Sendable {
    let finalResult: FinalResult
    let originalGate: String
    let restoredGate: String
    let gateRestored: Bool
    let gateError: String?
    let errorMessage: String?
    let pairSuccess: Bool
    let after: AfterCheck
}

/// The macOS equivalent of QuestPro_Controller_Recovery_v1.2_Beta.ps1.
///
/// The gate is changed only after:
///   1. the original value has been read successfully, and
///   2. a pending rollback record has been written to disk.
///
/// Once a change has been attempted, the original value is put back on every
/// path, including a logcat launch failure. The value is read back and checked
/// before a pending record is cleared.
final class RecoveryRunner {
    typealias Sleeper = (TimeInterval) -> Void
    typealias ProgressHandler = (RecoveryProgress) -> Void

    private let adb: RecoveryADB
    private let adbPath: String
    private let serial: String
    private let side: ControllerSide
    private let windowSeconds: Int
    private let paths: RecoveryPaths
    private let beforeText: String
    private let pendingStore: PendingGateStore
    private let sleep: Sleeper
    private let progress: ProgressHandler
    private let report: ReportWriter

    init(
        adb: RecoveryADB,
        adbPath: String,
        serial: String,
        side: ControllerSide,
        windowSeconds: Int,
        paths: RecoveryPaths,
        beforeText: String,
        pendingStore: PendingGateStore = PendingGateStore(),
        sleep: @escaping Sleeper = { Thread.sleep(forTimeInterval: $0) },
        progress: @escaping ProgressHandler
    ) throws {
        self.adb = adb
        self.adbPath = adbPath
        self.serial = serial
        self.side = side
        self.windowSeconds = max(0, windowSeconds)
        self.paths = paths
        self.beforeText = beforeText
        self.pendingStore = pendingStore
        self.sleep = sleep
        self.progress = progress
        self.report = try ReportWriter(url: paths.report)
    }

    func run() -> RecoveryOutcome {
        var originalGate = ""
        var restoredGate = ""
        var gateWasTouched = false
        var gateRestored = false
        var gateError: String?
        var errorMessage: String?
        var pairSuccess = false
        var originalOK = false

        // Do not overwrite an older unresolved rollback record.
        if let pending = pendingStore.load() {
            let message = "An earlier recovery for \(pending.serial) was interrupted before its original gate value was verified. Restore that pending setting before starting another recovery."
            report.line("ERROR=\(message)")
            let after = RecoveryLogic.afterCheck(in: "", pairLog: "", gateRestored: false)
            report.line("AFTER_ACTIVE=\(after.active)")
            report.line("AFTER_CONNECTED=\(after.connected)")
            report.line("AFTER_POSITION=\(after.trackingPosition)")
            report.line("AFTER_RUNNING=\(after.running)")
            report.line("AFTER_SECURITY_REJECTION=\(after.securityRejection)")
            report.line("GATE_RESTORED=false")
            report.line("FINAL_RESULT=\(FinalResult.reviewRequired.rawValue)")
            return RecoveryOutcome(
                finalResult: .reviewRequired,
                originalGate: "",
                restoredGate: "",
                gateRestored: false,
                gateError: nil,
                errorMessage: message,
                pairSuccess: false,
                after: after
            )
        }

        progress(.readingGate)
        let originalRead = adb.run(["shell", "device_config", "get", RecoveryConstants.namespace, RecoveryConstants.gateKey])
        let originalValue = originalRead.trimmedCombined
        report.line("ORIGINAL_GATE_READ_EXIT=\(originalRead.exitCode)")
        if originalRead.exitCode != 0 || RecoveryLogic.looksLikeCommandFailure(originalValue) {
            errorMessage = "Could not safely read the original pairing-recovery setting, so no change was attempted. \(short(originalValue))"
            report.line("ERROR=\(errorMessage!)")
        } else {
            originalGate = originalValue
            originalOK = true
            report.line("ORIGINAL_GATE=[\(originalGate)]")
        }

        if originalOK {
            do {
                try pendingStore.save(PendingGate(serial: serial, originalGate: originalGate, savedAt: Date()))
            } catch {
                originalOK = false
                errorMessage = "Could not write the rollback record; the headset was not modified. \(error.localizedDescription)"
                report.line("ERROR=\(errorMessage!)")
            }
        }

        if originalOK {
            progress(.enablingGate)
            gateWasTouched = true
            let put = adb.run(["shell", "device_config", "put", RecoveryConstants.namespace, RecoveryConstants.gateKey, "true"])
            report.line("GATE_PUT_EXIT=\(put.exitCode)")

            let temporaryRead = adb.run(["shell", "device_config", "get", RecoveryConstants.namespace, RecoveryConstants.gateKey])
            let temporaryGate = temporaryRead.trimmedCombined
            report.line("TEMP_GATE=[\(temporaryGate)]")

            let combinedOutput = put.combined + "\n" + temporaryRead.combined
            if let rejection = RecoveryLogic.gateRejectionMessage(output: combinedOutput) {
                gateError = rejection
                errorMessage = rejection
                report.line("GATE_ERROR=\(rejection)")
            } else if temporaryRead.exitCode != 0 || temporaryGate != "true" {
                let message = "The recovery gate did not report true after it was enabled. \(short(temporaryGate))"
                gateError = message
                errorMessage = message
                report.line("GATE_ERROR=\(message)")
            } else {
                let clear = adb.run(["logcat", "-c"])
                report.line("LOGCAT_CLEAR_EXIT=\(clear.exitCode)")

                do {
                    let capture = try adb.startLogcat(outputURL: paths.pairing, errorURL: paths.pairingError)
                    report.line("CAPTURE_STARTED=1")

                    var remaining = windowSeconds
                    while remaining > 0 {
                        progress(.capturing(remaining: remaining))
                        sleep(1)
                        remaining -= 1
                    }
                    capture.stop()
                    report.line("CAPTURE_STOPPED=1")
                } catch {
                    errorMessage = "Could not start logcat: \(error.localizedDescription)"
                    report.line("ERROR=\(errorMessage!)")
                }
            }
        }

        // Evaluate what was captured before restoring the gate. The pairing file
        // is already closed by LogcatCapture.stop().
        let pairText = readTextIfPresent(paths.pairing)
        pairSuccess = RecoveryLogic.pairingSucceeded(log: pairText)
        report.line("CMS_SECURE_PAIR_SUCCESS=\(pairSuccess)")
        reportPairingLines(pairText)

        if gateWasTouched {
            progress(.restoringGate)
            let restore = adb.run(RecoveryLogic.restoreArguments(original: originalGate))
            report.line("RESTORE_EXIT=\(restore.exitCode)")
            if restore.exitCode != 0 {
                report.line("RESTORE_OUTPUT=\(short(restore.trimmedCombined))")
            }

            let restoredRead = adb.run(["shell", "device_config", "get", RecoveryConstants.namespace, RecoveryConstants.gateKey])
            restoredGate = restoredRead.trimmedCombined
            let restoredReadOK = restoredRead.exitCode == 0 && !RecoveryLogic.looksLikeCommandFailure(restoredGate)
            gateRestored = restoredReadOK && RecoveryLogic.gateRestored(original: originalGate, restored: restoredGate)
            report.line("RESTORED_GATE=[\(restoredGate)]")

            if gateRestored {
                pendingStore.clear()
            } else {
                if errorMessage == nil {
                    errorMessage = "The original pairing-recovery setting could not be verified after restoration. The pending rollback record was kept."
                }
                report.line("RESTORE_ERROR=\(errorMessage!)")
            }
        }

        // Upstream waits three seconds for the controller state to settle, then
        // records a fresh OVRRemoteService dump for the final decision.
        progress(.readingAfter)
        sleep(3)
        let afterRead = adb.run(["shell", "dumpsys", "OVRRemoteService"])
        let afterText = afterRead.combined
        do {
            try afterText.write(to: paths.after, atomically: true, encoding: .utf8)
        } catch {
            if errorMessage == nil { errorMessage = "Could not save the AFTER dump: \(error.localizedDescription)" }
            report.line("ERROR=\(error.localizedDescription)")
        }
        let afterBlock = RecoveryLogic.controllerBlock(in: afterText, side: side)

        progress(.evaluating)
        let after = RecoveryLogic.afterCheck(in: afterBlock, pairLog: pairText, gateRestored: gateRestored)
        report.block("AFTER", afterBlock)
        report.line("AFTER_ACTIVE=\(after.active)")
        report.line("AFTER_CONNECTED=\(after.connected)")
        report.line("AFTER_POSITION=\(after.trackingPosition)")
        report.line("AFTER_RUNNING=\(after.running)")
        report.line("AFTER_SECURITY_REJECTION=\(after.securityRejection)")
        report.line("GATE_RESTORED=\(after.gateRestored)")

        let final: FinalResult = after.passed ? .pass : .reviewRequired
        report.line("FINAL_RESULT=\(final.rawValue)")
        if let errorMessage {
            report.line("ERROR_DETAIL=\(errorMessage)")
        }

        return RecoveryOutcome(
            finalResult: final,
            originalGate: originalGate,
            restoredGate: restoredGate,
            gateRestored: gateRestored,
            gateError: gateError,
            errorMessage: errorMessage,
            pairSuccess: after.pairSuccess,
            after: after
        )
    }

    private func readTextIfPresent(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private func short(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: "\n", with: " | ")
        if cleaned.count <= 350 { return cleaned }
        return String(cleaned.prefix(350)) + "…"
    }

    /// Mirrors the focused lines tee'd into the upstream report, without
    /// dumping the whole logcat capture.
    private func reportPairingLines(_ text: String) {
        let patterns = [
            "Found 1 advertising controllers",
            "Trying to pair with controller",
            "cms_secure_pair_success",
            "cms_secure_pair_rejection",
            "Successfully paired",
            "Peer cert valid",
            "Nonce valid",
            "Controller update status",
            "otaRequired",
            "Updating controller"
        ]
        for line in RecoveryLogic.normalizedLines(text) where patterns.contains(where: { line.range(of: $0, options: .caseInsensitive) != nil }) {
            report.line(line)
        }
    }
}
