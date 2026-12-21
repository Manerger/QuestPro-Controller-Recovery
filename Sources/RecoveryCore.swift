import Foundation

// Pure recovery logic shared by the app, the tests and the command-line test harness.
// The state names and report fields intentionally follow the upstream Windows v1.2 core.

enum RecoveryConstants {
    static let namespace = "oculus_shared_os_services"
    static let gateKey = "oculus_mobile_bypass_permissive_pairing"
    static let defaultPairingWindow = 60
    static let appName = "Quest Pro Controller Recovery"
}

enum ControllerSide: String, CaseIterable, Identifiable, Sendable {
    case left = "Left"
    case right = "Right"

    var id: String { rawValue }

    var cardTitle: String {
        switch self {
        case .left: return "Left Touch Pro"
        case .right: return "Right Touch Pro"
        }
    }

    var pairingInstructions: String {
        switch self {
        case .left: return "Hold Menu + Y on the LEFT controller until its status LED pulses."
        case .right: return "Hold Meta/Oculus + B on the RIGHT controller until its status LED pulses."
        }
    }

    var pairingShortcut: String {
        switch self {
        case .left: return "Menu + Y"
        case .right: return "Meta/Oculus + B"
        }
    }
}

enum FinalResult: String, Sendable {
    case pass = "PASS"
    case reviewRequired = "REVIEW_REQUIRED"
    case stoppedNoKnownSignature = "STOPPED_NO_KNOWN_SIGNATURE"

    var title: String {
        switch self {
        case .pass: return "Recovery PASS"
        case .reviewRequired: return "Review required"
        case .stoppedNoKnownSignature: return "Stopped — signature not found"
        }
    }
}

/// The flags used by the Windows core, plus small text helpers that mirror its
/// case-insensitive PowerShell `-match` checks.
enum RecoveryLogic {
    static func matches(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func normalizedLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
    }

    /// Extracts the selected controller's block from `dumpsys OVRRemoteService`.
    /// It starts at the matching `Paired device:` line, stops at another controller
    /// type, and reads at most 150 lines, as the Windows v1.2 core does.
    static func controllerBlock(in text: String, side: ControllerSide) -> String {
        let lines = normalizedLines(text)
        let sidePattern = "Paired device: .*Type:\\s+\(side.rawValue)"
        guard let start = lines.firstIndex(where: { matches(sidePattern, in: $0) }) else {
            return ""
        }

        var output: [String] = []
        let limit = min(lines.count, start + 150)
        for index in start..<limit {
            let line = lines[index]
            if index > start,
               matches("Paired device: .*Type:\\s+(Left|Right)", in: line),
               !matches("Type:\\s+\(side.rawValue)", in: line) {
                break
            }
            output.append(line)
        }
        return output.joined(separator: "\n")
    }

    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Mirrors the upstream PowerShell regexes for the currently reported gate value.
    static func isUnsetGateValue(_ value: String) -> Bool {
        let trimmed = trimmed(value)
        return trimmed.isEmpty || trimmed.lowercased() == "null"
    }

    /// Describes what to run in order to return the gate to the saved original value.
    static func restoreArguments(original: String) -> [String] {
        if isUnsetGateValue(original) {
            return ["shell", "device_config", "delete", RecoveryConstants.namespace, RecoveryConstants.gateKey]
        }
        return ["shell", "device_config", "put", RecoveryConstants.namespace, RecoveryConstants.gateKey, trimmed(original)]
    }

    static func gateRestored(original: String, restored: String) -> Bool {
        let original = trimmed(original)
        let restored = trimmed(restored)
        if isUnsetGateValue(original) {
            return isUnsetGateValue(restored)
        }
        return original == restored
    }

    /// Common failure text from `device_config` when a newer Horizon OS build
    /// rejects the key through its allowlist. The value is intentionally left
    /// generic because the exact exception wording differs by release.
    static func gateRejectionMessage(output: String) -> String? {
        let lower = output.lowercased()
        if lower.contains("securityexception") || lower.contains("permission denial") ||
            lower.contains("permission denied") || lower.contains("not in the allowlist") ||
            lower.contains("allowlist") {
            return "Horizon OS rejected the pairing-recovery setting. Your build likely enforces the DeviceConfig allowlist (upstream issue #3). The original setting was restored; no firmware was changed."
        }
        return nil
    }

    static func looksLikeCommandFailure(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("securityexception") || lower.contains("permission denial") ||
            lower.contains("permission denied") || lower.contains("allowlist") ||
            lower.contains("could not access the package manager") ||
            lower.contains("unknown command") || lower.contains("unknown service") ||
            lower.contains("can't find service") || lower.contains("cannot find service") ||
            lower.contains("exception:")
    }

    /// Parses the lines emitted by `adb devices -l`.
    static func parseDevices(_ text: String) -> [ADBDevice] {
        var devices: [ADBDevice] = []
        let knownStates: Set<String> = [
            "device", "unauthorized", "offline", "recovery", "sideload",
            "bootloader", "authorizing", "connecting", "no", "host"
        ]

        for rawLine in normalizedLines(text) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("*"), !line.hasPrefix("List of devices"),
                  !line.hasPrefix("adb ") else { continue }
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard fields.count >= 2, knownStates.contains(fields[1]) else { continue }

            var state = fields[1]
            var rest = Array(fields.dropFirst(2))
            if state == "no", rest.first == "permissions" {
                state = "no permissions"
                rest.removeFirst()
            }

            var model: String?
            for field in rest where field.hasPrefix("model:") {
                model = field.dropFirst("model:".count)
                    .replacingOccurrences(of: "_", with: " ")
            }
            let details = rest.joined(separator: " ")
            devices.append(ADBDevice(
                serial: fields[0],
                state: state,
                model: model,
                details: details
            ))
        }
        return devices
    }

    /// An intentional tightening over the Windows core: the literal substring
    /// `Successfully paired` also appears in `Successfully paired?: false`.
    /// Do not let a negative line alone count as success.
    static func pairingSucceeded(log: String) -> Bool {
        if matches("cms_secure_pair_success", in: log) || matches("Secure pairing result:\\s*true\\b", in: log) {
            return true
        }
        for line in normalizedLines(log) {
            if matches("Successfully paired", in: line),
               !matches("Successfully paired\\?\\s*:\\s*false", in: line) {
                return true
            }
        }
        return false
    }

    static func signature(in block: String) -> SignatureCheck {
        SignatureCheck(
            securityRejection: matches("SECURITY_REJECTION", in: block),
            blocked: matches("Status:\\s*Blocked|ExternalStatus:\\s*BLOCKED", in: block),
            trackingNone: matches("TrackingStatus:\\s*NONE", in: block)
        )
    }

    static func afterCheck(in block: String, pairLog: String, gateRestored: Bool) -> AfterCheck {
        AfterCheck(
            pairSuccess: pairingSucceeded(log: pairLog),
            active: matches("Status:\\s*Active", in: block),
            connected: matches("ExternalStatus:\\s*CONNECTED_(ACTIVE|INACTIVE)", in: block),
            trackingPosition: matches("TrackingStatus:\\s*POSITION", in: block),
            running: matches("Current state:\\s*Running", in: block),
            securityRejection: matches("SECURITY_REJECTION", in: block),
            gateRestored: gateRestored
        )
    }
}

struct ADBDevice: Identifiable, Equatable, Sendable {
    let serial: String
    let state: String
    let model: String?
    let details: String

    var id: String { serial }
    var isAuthorized: Bool { state == "device" }
    var label: String {
        if let model, !model.isEmpty {
            return "\(model) — \(serial)"
        }
        return serial
    }
}

struct SignatureCheck: Equatable, Sendable {
    let securityRejection: Bool
    let blocked: Bool
    let trackingNone: Bool

    var matched: Bool { securityRejection && blocked && trackingNone }
}

struct AfterCheck: Equatable, Sendable {
    let pairSuccess: Bool
    let active: Bool
    let connected: Bool
    let trackingPosition: Bool
    let running: Bool
    let securityRejection: Bool
    let gateRestored: Bool

    var passed: Bool {
        pairSuccess && active && connected && trackingPosition && running && !securityRejection && gateRestored
    }
}

struct RecoveryPaths: Equatable, Sendable {
    let directory: URL
    let report: URL
    let before: URL
    let after: URL
    let pairing: URL
    let pairingError: URL
    let stamp: String

    static func make(baseDirectory: URL? = nil, date: Date = Date()) throws -> RecoveryPaths {
        let fm = FileManager.default
        let base: URL
        if let baseDirectory {
            base = baseDirectory
        } else {
            let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
            base = documents.appendingPathComponent("QuestPro Controller Recovery", isDirectory: true)
                .appendingPathComponent("Reports", isDirectory: true)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        var stamp = formatter.string(from: date)
        var directory = base.appendingPathComponent(stamp, isDirectory: true)

        if fm.fileExists(atPath: directory.path) {
            var suffix = 2
            while fm.fileExists(atPath: directory.path) {
                directory = base.appendingPathComponent("\(stamp)_\(suffix)", isDirectory: true)
                suffix += 1
            }
            stamp = directory.lastPathComponent
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        return RecoveryPaths(
            directory: directory,
            report: directory.appendingPathComponent("QuestPro_Recovery_Report_\(stamp).txt"),
            before: directory.appendingPathComponent("QuestPro_BEFORE_\(stamp).txt"),
            after: directory.appendingPathComponent("QuestPro_AFTER_\(stamp).txt"),
            pairing: directory.appendingPathComponent("QuestPro_PAIRING_\(stamp).txt"),
            pairingError: directory.appendingPathComponent("QuestPro_PAIRING_ERR_\(stamp).txt"),
            stamp: stamp
        )
    }
}

/// Append-only report writer so the important checkpoints exist on disk even if
/// a later step fails. This is the macOS equivalent of `Tee-Object -Append`.
final class ReportWriter {
    let url: URL

    init(url: URL) throws {
        self.url = url
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try Data().write(to: url)
        }
    }

    func line(_ text: String) {
        write(text + "\n")
    }

    func block(_ title: String, _ body: String) {
        line("")
        line("=== \(title) ===")
        write(body)
        if !body.hasSuffix("\n") { write("\n") }
    }

    private func write(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? handle.close()
        }
    }
}
