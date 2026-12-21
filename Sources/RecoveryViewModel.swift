import Foundation
import SwiftUI
import AppKit

enum AppPhase: Equatable {
    case connect
    case consent
    case choose
    case diagnosis
    case ready
    case capturing
    case result
}

enum ConnectionReadiness: Equatable {
    case checking
    case noADB
    case noDevice
    case unauthorized
    case offline
    case adbError
    case ready
}

@MainActor
final class RecoveryViewModel: ObservableObject {
    static let shared = RecoveryViewModel()

    // Connection
    @Published var adbPath: String?
    @Published var adbVersion = ""
    @Published var devices: [ADBDevice] = []
    @Published var selectedSerial: String?
    @Published var hasProbedADB = false
    @Published var isRefreshingConnection = false
    @Published var isInstallingTools = false
    @Published var adbProbeError: String?

    // Session
    @Published var phase: AppPhase = .connect
    @Published var selectedSide: ControllerSide?
    @Published var overrideText = ""
    @Published var windowSeconds = RecoveryConstants.defaultPairingWindow
    @Published var isDiagnosing = false
    @Published var paths: RecoveryPaths?
    @Published var beforeText = ""
    @Published var beforeBlock = ""
    @Published var signature: SignatureCheck?

    // Recovery
    @Published var progressStage: RecoveryProgress?
    @Published var outcome: RecoveryOutcome?
    @Published var finalResult: FinalResult?
    @Published var lastError: String?

    // Crash-safe rollback record
    @Published var pendingGate: PendingGate?
    @Published var isRestoringPending = false
    @Published var pendingRestoreMessage: String?

    // Internal seams used by the synthetic end-to-end flow test.
    var pendingStore = PendingGateStore()
    var reportBaseDirectory: URL?

    private var didRunInitialCheck = false

    init() {
        pendingGate = pendingStore.load()
    }

    // MARK: - Derived UI state

    var authorizedDevices: [ADBDevice] {
        devices.filter(\.isAuthorized)
    }

    var selectedDevice: ADBDevice? {
        guard let selectedSerial else { return nil }
        return authorizedDevices.first { $0.serial == selectedSerial }
    }

    var readiness: ConnectionReadiness {
        if !hasProbedADB { return .checking }
        guard adbPath != nil else { return .noADB }
        if let adbProbeError, !adbProbeError.isEmpty, authorizedDevices.isEmpty { return .adbError }
        if !authorizedDevices.isEmpty { return .ready }
        if devices.contains(where: { $0.state == "unauthorized" }) { return .unauthorized }
        if devices.contains(where: { $0.state == "offline" }) { return .offline }
        return .noDevice
    }

    var stepIndex: Int {
        switch phase {
        case .connect: return 0
        case .consent, .choose, .diagnosis, .ready: return 1
        case .capturing: return 2
        case .result: return 3
        }
    }

    var canContinueFromConnection: Bool {
        readiness == .ready && selectedDevice != nil && pendingGate == nil && !isRefreshingConnection
    }

    var canRestorePendingNow: Bool {
        guard let pendingGate, let selectedDevice else { return false }
        return pendingGate.serial == selectedDevice.serial && !isRestoringPending
    }

    var needsTerminationGuard: Bool {
        phase == .capturing || isRestoringPending
    }

    var pendingSerialIsConnected: Bool {
        guard let pendingGate else { return false }
        return authorizedDevices.contains { $0.serial == pendingGate.serial }
    }

    var adbVersionShort: String {
        let lines = adbVersion.split(separator: "\n").map(String.init)
        if lines.count >= 2 {
            return lines[0] + " · " + lines[1].trimmingCharacters(in: .whitespaces)
        }
        return adbVersion.replacingOccurrences(of: "\n", with: " · ")
    }

    var captureRemaining: Int? {
        if case .capturing(let remaining) = progressStage { return remaining }
        return nil
    }

    func remainingFraction() -> Double {
        guard let remaining = captureRemaining, windowSeconds > 0 else { return 0 }
        let elapsed = max(0, min(windowSeconds, windowSeconds - remaining))
        return Double(elapsed) / Double(windowSeconds)
    }

    // MARK: - Connection

    func onAppear() {
        guard !didRunInitialCheck else { return }
        didRunInitialCheck = true
        pendingGate = pendingStore.load()
        refreshConnection()
    }

    func refreshConnection() {
        guard !isRefreshingConnection, !isInstallingTools, phase == .connect else { return }
        lastError = nil

        guard let path = ADBLocator.find() else {
            adbPath = nil
            adbVersion = ""
            devices = []
            selectedSerial = nil
            adbProbeError = nil
            hasProbedADB = true
            isRefreshingConnection = false
            pendingGate = pendingStore.load()
            return
        }

        isRefreshingConnection = true
        let requestedPath = path
        Task.detached(priority: .userInitiated) {
            let version = ADBLocator.version(at: requestedPath)
            let result = ADBClient.runGlobal(adbPath: requestedPath, arguments: ["devices", "-l"])
            let parsed = RecoveryLogic.parseDevices(result.combined)
            await MainActor.run { [weak self] in
                self?.applyConnection(path: requestedPath, version: version, result: result, devices: parsed)
            }
        }
    }

    private func applyConnection(path: String, version: String, result: ProcessResult, devices: [ADBDevice]) {
        adbPath = path
        adbVersion = version
        self.devices = devices
        hasProbedADB = true
        isRefreshingConnection = false

        if version.isEmpty {
            adbProbeError = "ADB was found at \(path), but `adb version` failed."
        } else if result.exitCode != 0 {
            adbProbeError = "`adb devices -l` failed: \(result.trimmedCombined)"
        } else {
            adbProbeError = nil
        }

        let authorized = devices.filter(\.isAuthorized)
        if let selectedSerial, !authorized.contains(where: { $0.serial == selectedSerial }) {
            self.selectedSerial = nil
        }
        if selectedSerial == nil {
            selectedSerial = authorized.first?.serial
        }
        pendingGate = pendingStore.load()
    }

    func installPlatformTools() {
        guard !isInstallingTools else { return }
        lastError = nil
        isInstallingTools = true
        Task {
            do {
                _ = try await PlatformToolsInstaller.install()
                isInstallingTools = false
                refreshConnection()
            } catch {
                isInstallingTools = false
                lastError = "Android Platform Tools could not be installed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Navigation

    func beginConsent() {
        guard canContinueFromConnection else { return }
        lastError = nil
        phase = .consent
    }

    func backToConnection() {
        guard phase != .capturing else { return }
        lastError = nil
        pendingRestoreMessage = nil
        phase = .connect
        refreshConnection()
    }

    func beginChoosingSide() {
        guard pendingGate == nil else { return }
        lastError = nil
        phase = .choose
    }

    func backToConsent() {
        guard phase != .capturing else { return }
        lastError = nil
        phase = .consent
    }

    func selectSide(_ side: ControllerSide) {
        selectedSide = side
        overrideText = ""
        lastError = nil
    }

    func backToChoose() {
        guard phase != .capturing else { return }
        lastError = nil
        phase = .choose
    }

    func continueFromDiagnosis() {
        guard let signature else { return }
        if !signature.matched && overrideText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != "RECOVER" {
            return
        }
        if let paths, let report = try? ReportWriter(url: paths.report) {
            if !signature.matched {
                report.line("OVERRIDE_ACCEPTED=RECOVER")
            }
        }
        lastError = nil
        phase = .ready
    }

    func backToDiagnosis() {
        guard phase != .capturing, signature != nil else { return }
        lastError = nil
        phase = .diagnosis
    }

    // MARK: - BEFORE snapshot

    func runDiagnosis() {
        guard !isDiagnosing, phase == .choose,
              let adbPath, let device = selectedDevice, let side = selectedSide else { return }
        lastError = nil
        signature = nil
        paths = nil
        beforeText = ""
        beforeBlock = ""
        overrideText = ""
        outcome = nil
        finalResult = nil
        progressStage = nil
        isDiagnosing = true
        phase = .diagnosis

        let serial = device.serial
        let reportBase = reportBaseDirectory
        Task.detached(priority: .userInitiated) {
            do {
                let paths = try RecoveryPaths.make(baseDirectory: reportBase)
                let adb = ADBClient(adbPath: adbPath, serial: serial)
                let beforeResult = adb.run(["shell", "dumpsys", "OVRRemoteService"])
                let beforeText = beforeResult.combined
                try beforeText.write(to: paths.before, atomically: true, encoding: .utf8)

                let block = RecoveryLogic.controllerBlock(in: beforeText, side: side)
                let signature = RecoveryLogic.signature(in: block)

                let report = try ReportWriter(url: paths.report)
                report.line("Quest Pro Controller Recovery — macOS port 1.0")
                report.line("STARTED=\(Date())")
                report.line("ADB=\(adbPath)")
                report.line("DEVICE=\(serial)")
                report.line("SIDE=\(side.rawValue)")
                report.line("BEFORE_EXIT=\(beforeResult.exitCode)")
                report.block("BEFORE", block)
                report.line("BEFORE_SECURITY_REJECTION=\(signature.securityRejection)")
                report.line("BEFORE_BLOCKED=\(signature.blocked)")
                report.line("BEFORE_TRACKING_NONE=\(signature.trackingNone)")
                report.line("KNOWN_FAILURE_SIGNATURE=\(signature.matched)")

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.paths = paths
                    self.beforeText = beforeText
                    self.beforeBlock = block
                    self.signature = signature
                    self.isDiagnosing = false
                    self.phase = .diagnosis
                    self.lastError = beforeResult.exitCode == 0 ? nil : "The BEFORE dump exited with code \(beforeResult.exitCode). Review the snapshot before continuing."
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isDiagnosing = false
                    self.phase = .choose
                    self.lastError = "Could not take the BEFORE snapshot: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Recovery

    func startRecovery() {
        guard phase == .ready,
              let adbPath, let device = selectedDevice, let side = selectedSide,
              let paths, pendingGate == nil else { return }

        lastError = nil
        outcome = nil
        finalResult = nil
        progressStage = .readingGate
        phase = .capturing

        let runner: RecoveryRunner
        do {
            runner = try RecoveryRunner(
                adb: ADBClient(adbPath: adbPath, serial: device.serial),
                adbPath: adbPath,
                serial: device.serial,
                side: side,
                windowSeconds: windowSeconds,
                paths: paths,
                beforeText: beforeText,
                pendingStore: pendingStore,
                progress: { [weak self] stage in
                    Task { @MainActor [weak self] in
                        guard let self, self.phase == .capturing else { return }
                        self.progressStage = stage
                    }
                }
            )
        } catch {
            phase = .ready
            progressStage = nil
            lastError = "Could not open the recovery report: \(error.localizedDescription)"
            return
        }

        Task.detached(priority: .userInitiated) {
            let result = runner.run()
            await MainActor.run { [weak self] in
                self?.finishRecovery(result)
            }
        }
    }

    private func finishRecovery(_ result: RecoveryOutcome) {
        outcome = result
        finalResult = result.finalResult
        progressStage = nil
        phase = .result
        pendingGate = pendingStore.load()
    }

    // MARK: - Recover a pending rollback (after a crash or failed verification)

    func restorePendingGate() {
        guard !isRestoringPending, let pending = pendingGate else { return }
        guard let adbPath, let device = selectedDevice, device.serial == pending.serial else {
            pendingRestoreMessage = "Reconnect the headset from the interrupted recovery (\(pending.serial)) and select it above first."
            return
        }

        isRestoringPending = true
        pendingRestoreMessage = nil
        lastError = nil
        let store = pendingStore
        let adb = ADBClient(adbPath: adbPath, serial: device.serial)

        Task.detached(priority: .userInitiated) {
            let restore = adb.run(RecoveryLogic.restoreArguments(original: pending.originalGate))
            let read = adb.run(["shell", "device_config", "get", RecoveryConstants.namespace, RecoveryConstants.gateKey])
            let value = read.trimmedCombined
            let restored = read.exitCode == 0
                && !RecoveryLogic.looksLikeCommandFailure(value)
                && RecoveryLogic.gateRestored(original: pending.originalGate, restored: value)

            if restored {
                store.clear()
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isRestoringPending = false
                self.pendingGate = store.load()
                if restored {
                    self.pendingRestoreMessage = "Original pairing-recovery setting restored: [\(value)]"
                } else {
                    let detail = restore.trimmedCombined.isEmpty ? "value read back: [\(value)]" : restore.trimmedCombined
                    self.pendingRestoreMessage = "Restoration could not be verified. Keep the headset connected and try again. \(detail)"
                }
            }
        }
    }

    // MARK: - Reset

    func startAnotherRun() {
        guard phase != .capturing else { return }
        if pendingGate != nil {
            phase = .connect
            refreshConnection()
            return
        }
        outcome = nil
        finalResult = nil
        signature = nil
        paths = nil
        beforeText = ""
        beforeBlock = ""
        overrideText = ""
        progressStage = nil
        lastError = nil
        phase = .choose
    }
}
