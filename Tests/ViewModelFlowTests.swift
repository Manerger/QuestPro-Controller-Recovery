import Foundation

// A synthetic end-to-end exercise of RecoveryViewModel through real child
// processes. A plain shell script stands in for adb; no headset is used.
//
// Build manually with:
//   swiftc -swift-version 5 Sources/RecoveryCore.swift Sources/ProcessRunner.swift \
//     Sources/ADBClient.swift Sources/PendingGate.swift Sources/RecoveryEngine.swift \
//     Sources/RecoveryViewModel.swift Tests/ViewModelFlowTests.swift -o Build/viewmodel-flow-tests
//   Build/viewmodel-flow-tests

@main
struct ViewModelFlowTests {
    @MainActor
    static func main() async {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("qpr-flow-\(UUID().uuidString)", isDirectory: true)
        let state = root.appendingPathComponent("state", isDirectory: true)
        let reports = root.appendingPathComponent("reports", isDirectory: true)
        let adbURL = root.appendingPathComponent("fake-adb")
        defer { try? fm.removeItem(at: root) }

        var failures: [String] = []
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ label: String, line: Int = #line) {
            checks += 1
            if !value() { failures.append("line \(line): \(label)") }
        }

        do {
            try fm.createDirectory(at: state, withIntermediateDirectories: true)
            let before = """
            noise
            Paired device: SYNTHETIC Type: Right
              Status: Blocked
              ExternalStatus: BLOCKED
              TrackingStatus: NONE
              Current state: KeyExchangeInitiated
              Error: SECURITY_REJECTION
            Paired device: OTHER Type: Left
              Status: Active
            """
            let after = """
            Paired device: SYNTHETIC Type: Right
              Status: Active
              ExternalStatus: CONNECTED_ACTIVE
              TrackingStatus: POSITION
              Current state: Running
            """
            let pairing = "01-01 00:00:00.000  1  1 D ControllerManagement: Secure pairing result: true, Successfully paired?: true\n"
            try before.write(to: state.appendingPathComponent("before.txt"), atomically: true, encoding: .utf8)
            try after.write(to: state.appendingPathComponent("after.txt"), atomically: true, encoding: .utf8)
            try pairing.write(to: state.appendingPathComponent("pair.txt"), atomically: true, encoding: .utf8)
            try "null\n".write(to: state.appendingPathComponent("gate.txt"), atomically: true, encoding: .utf8)

            let q = "'"
            let script = """
            #!/bin/sh
            if [ "$1" = "-s" ]; then shift 2; fi
            STATE=\(q)\(state.path)\(q)
            case "$1 $2" in
              "shell dumpsys")
                if [ -f "$STATE/after_ready" ]; then cat "$STATE/after.txt"; else cat "$STATE/before.txt"; fi
                ;;
              "shell device_config")
                case "$3" in
                  get) cat "$STATE/gate.txt" ;;
                  delete) printf 'null\\n' > "$STATE/gate.txt"; touch "$STATE/after_ready" ;;
                  put) printf '%s\\n' "$6" > "$STATE/gate.txt"; if [ "$6" != "true" ]; then touch "$STATE/after_ready"; fi ;;
                  *) exit 2 ;;
                esac
                ;;
              "logcat -c")
                ;;
              "logcat -v")
                cat "$STATE/pair.txt"
                exec sleep 30
                ;;
              "version ")
                echo "Android Debug Bridge version 1.0.41"
                ;;
              *)
                echo "fake adb: unhandled $*" >&2
                exit 2
                ;;
            esac
            """
            try script.write(to: adbURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adbURL.path)

            let model = RecoveryViewModel()
            model.adbPath = adbURL.path
            model.adbVersion = "Android Debug Bridge version 1.0.41 (synthetic)"
            let device = ADBDevice(serial: "SYNTHETIC", state: "device", model: "Quest Pro", details: "")
            model.devices = [device]
            model.selectedSerial = device.serial
            model.hasProbedADB = true
            model.phase = .choose
            model.selectedSide = .right
            model.windowSeconds = 1
            model.reportBaseDirectory = reports
            model.pendingStore = PendingGateStore(url: root.appendingPathComponent("pending.json"))

            func wait(_ condition: @escaping @MainActor () -> Bool, seconds: TimeInterval = 10) async -> Bool {
                let deadline = Date().addingTimeInterval(seconds)
                while Date() < deadline {
                    if condition() { return true }
                    try? await Task.sleep(nanoseconds: 40_000_000)
                }
                return condition()
            }

            model.runDiagnosis()
            let diagnosed = await wait({ !model.isDiagnosing && model.phase == .diagnosis })
            check(diagnosed, "diagnosis completes and changes phase")
            check(model.signature?.matched == true, "synthetic BEFORE has the known signature")
            check(model.beforeBlock.contains("SYNTHETIC"), "synthetic BEFORE block retained")

            model.continueFromDiagnosis()
            check(model.phase == .ready, "continue goes to ready")

            model.startRecovery()
            let finished = await wait({ model.phase == .result }, seconds: 15)
            check(finished, "recovery completes and reaches the result screen")
            check(model.finalResult == .pass, "complete synthetic flow returns PASS")
            check(model.outcome?.pairSuccess == true, "pairing log success is wired through")
            check(model.outcome?.after.active == true, "AFTER active check is wired through")
            check(model.outcome?.after.running == true, "AFTER running check is wired through")
            check(model.outcome?.gateRestored == true, "restore verification reaches the result")
            check(model.pendingGate == nil, "pending record is cleared after successful flow")

            let gate = try String(contentsOf: state.appendingPathComponent("gate.txt"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            check(gate == "null", "fake headset gate is back to null")

            if let paths = model.paths {
                check(fm.fileExists(atPath: paths.before.path), "BEFORE file exists")
                check(fm.fileExists(atPath: paths.after.path), "AFTER file exists")
                check(fm.fileExists(atPath: paths.pairing.path), "PAIRING file exists")
                let report = try String(contentsOf: paths.report, encoding: .utf8)
                check(report.contains("FINAL_RESULT=PASS"), "report has FINAL_RESULT=PASS")
                check(report.contains("GATE_RESTORED=true"), "report records gate restoration")
                let savedAfter = try String(contentsOf: paths.after, encoding: .utf8)
                check(savedAfter.contains("TrackingStatus: POSITION"), "AFTER file has the active controller")
            } else {
                check(false, "recovery produced report paths")
            }

            check(model.lastError == nil, "no lastError in successful flow")

            // Simulate a crash that left the gate at true and a rollback record on disk.
            try "true\n".write(to: state.appendingPathComponent("gate.txt"), atomically: true, encoding: .utf8)
            let pending = PendingGate(serial: "SYNTHETIC", originalGate: "null", savedAt: Date())
            try model.pendingStore.save(pending)
            model.pendingGate = pending
            model.restorePendingGate()
            let restored = await wait({ !model.isRestoringPending })
            check(restored, "pending restore completes")
            check(model.pendingGate == nil, "pending record is cleared after ViewModel restore")
            check(model.pendingRestoreMessage?.contains("restored") == true, "pending restore reports success")
            let restoredGate = try String(contentsOf: state.appendingPathComponent("gate.txt"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            check(restoredGate == "null", "pending restore puts the original gate back")
        } catch {
            failures.append("Unexpected error: \(error)")
        }

        print("ViewModel synthetic flow: \(checks) checks, \(failures.count) failure(s)")
        for failure in failures { print("FAIL: \(failure)") }
        print(failures.isEmpty ? "PASS" : "FAIL")
        if !failures.isEmpty { exit(1) }
    }
}
