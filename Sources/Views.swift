import SwiftUI
import AppKit

// MARK: - Design system

private extension Color {
    static let brandBlue = Color(red: 0.16, green: 0.42, blue: 0.91)
    static let goodGreen = Color(red: 0.10, green: 0.58, blue: 0.36)
    static let warnOrange = Color(red: 0.86, green: 0.46, blue: 0.04)
    static let dangerRed = Color(red: 0.80, green: 0.20, blue: 0.22)
    static let cardFill = Color(nsColor: .controlBackgroundColor)
    static let hairline = Color(nsColor: .separatorColor).opacity(0.55)
}

private enum BannerTone {
    case info, success, warning, danger

    var color: Color {
        switch self {
        case .info: return .brandBlue
        case .success: return .goodGreen
        case .warning: return .warnOrange
        case .danger: return .dangerRed
        }
    }

    var icon: String {
        switch self {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.seal.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .danger: return "xmark.octagon.fill"
        }
    }
}

private struct Callout: View {
    let tone: BannerTone
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: tone.icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(tone.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(tone.color.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tone.color.opacity(0.34), lineWidth: 1))
    }
}

private struct Card<Content: View>: View {
    let title: String?
    @ViewBuilder let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title).font(.headline)
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.035), radius: 5, y: 2)
    }
}

private struct NumberedRow: View {
    let number: Int
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.brandBlue))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct EvidenceRow: View {
    let title: String
    let detail: String
    let found: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: found ? "exclamationmark.triangle.fill" : "circle")
                .foregroundColor(found ? .warnOrange : .secondary)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundColor(.secondary)
            }
            Spacer(minLength: 8)
            Text(found ? "FOUND" : "not found")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(found ? .warnOrange : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill((found ? Color.warnOrange : Color.secondary).opacity(0.12)))
        }
    }
}

private struct CheckRow: View {
    let title: String
    let detail: String
    let ok: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundColor(ok ? .goodGreen : .dangerRed)
                .font(.system(size: 16, weight: .semibold))
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundColor(.secondary).textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Root and header

struct RootView: View {
    @ObservedObject var model: RecoveryViewModel

    var body: some View {
        VStack(spacing: 0) {
            HeaderView(step: model.stepIndex)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let error = model.lastError, !error.isEmpty {
                        Callout(tone: .danger, title: "Something went wrong", text: error)
                    }
                    phaseContent
                }
                .frame(maxWidth: 980, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            Divider()
            FooterBar()
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 860, idealWidth: 960, minHeight: 700, idealHeight: 880)
        .onAppear { model.onAppear() }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch model.phase {
        case .connect: ConnectionView(model: model)
        case .consent: ConsentView(model: model)
        case .choose: ChooseSideView(model: model)
        case .diagnosis: DiagnosisView(model: model)
        case .ready: ReadyView(model: model)
        case .capturing: CapturingView(model: model)
        case .result: ResultView(model: model)
        }
    }
}

private struct HeaderView: View {
    let step: Int
    private let labels = ["Connect", "Prepare", "Capture", "Result"]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.08, green: 0.17, blue: 0.42), Color(red: 0.13, green: 0.36, blue: 0.72)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            HStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.16))
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundColor(.white)
                }
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Quest Pro Controller Recovery")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text("Community pairing recovery · macOS port")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.78))
                }

                Spacer(minLength: 16)
                HStack(spacing: 7) {
                    ForEach(0..<labels.count, id: \.self) { index in
                        HStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .fill(index <= step ? Color.white : Color.white.opacity(0.2))
                                if index < step {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .heavy))
                                        .foregroundColor(Color(red: 0.12, green: 0.31, blue: 0.63))
                                } else {
                                    Text("\(index + 1)")
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .foregroundColor(index == step ? Color(red: 0.12, green: 0.31, blue: 0.63) : .white.opacity(0.8))
                                }
                            }
                            .frame(width: 22, height: 22)

                            Text(labels[index])
                                .font(.caption.weight(index == step ? .bold : .regular))
                                .foregroundColor(index == step ? .white : .white.opacity(0.70))
                        }
                        if index < labels.count - 1 {
                            Capsule()
                                .fill(Color.white.opacity(0.25))
                                .frame(width: 14, height: 1.5)
                        }
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 18)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 94)
    }
}

private struct FooterBar: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundColor(.goodGreen)
                .accessibilityHidden(true)
            Text("No firmware or certificates are flashed. The original DeviceConfig value is restored automatically.")
                .foregroundColor(.secondary)
            Spacer()
            Text("Unofficial community tool")
                .foregroundColor(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - 1. Connection

private final class ConnectionUIState: ObservableObject {
    @Published var showingInstallConfirmation = false
}

private struct ConnectionView: View {
    @ObservedObject var model: RecoveryViewModel
    @StateObject private var ui = ConnectionUIState()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Connect your Quest").font(.title2.weight(.bold))
                Text("The recovery runs through Android Debug Bridge (ADB) on your Mac. Your headset does the pairing; this app only reads its state and temporarily changes one pairing setting.")
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let pending = model.pendingGate {
                pendingGateCard(pending)
            }

            Card("1 · Android Platform Tools") {
                platformToolsRow
            }

            Card("2 · USB debugging connection") {
                connectionRow
                HStack(spacing: 12) {
                    Button {
                        model.refreshConnection()
                    } label: {
                        Label("Check again", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isRefreshingConnection || model.isInstallingTools)

                    if model.isRefreshingConnection {
                        ProgressView().controlSize(.small)
                    }
                }
            }

            Card("What this recovery does") {
                VStack(alignment: .leading, spacing: 10) {
                    feature("Saves an untouched BEFORE snapshot of the headset's controller state.", icon: "doc.text.fill")
                    feature("Temporarily enables the pairing-recovery DeviceConfig gate only after recording its exact original value.", icon: "switch.2")
                    feature("Captures logcat while you start the controller pairing attempt in the Meta Horizon phone app.", icon: "waveform")
                    feature("Restores and verifies the original value, then saves an AFTER snapshot and a plain-text report.", icon: "arrow.uturn.backward.circle.fill")
                    Divider().padding(.vertical, 2)
                    Text("It does not flash firmware, copy certificates or controller IDs, patch Meta apps, or modify the Quest OS image.")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.secondary)
                }
            }

            Callout(
                tone: .warning,
                title: "Newer Horizon OS builds may reject this key",
                text: "Meta's DeviceConfig allowlist can return a SecurityException on newer builds. The app reports that and still restores the original value. This is the upstream issue #3 limitation, not a firmware problem in your controller."
            )

            HStack {
                Link("Read upstream issue #3", destination: URL(string: "https://github.com/moneymag14/QuestPro-Controller-Recovery/issues/3")!)
                    .font(.subheadline)
                Spacer()
                Button("Continue") {
                    model.beginConsent()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canContinueFromConnection)
                .help(model.pendingGate == nil ? "Continue to the recovery steps" : "Restore the pending DeviceConfig value before continuing.")
            }
        }
        .alert("Download Android Platform Tools?", isPresented: $ui.showingInstallConfirmation) {
            Button("Download") { model.installPlatformTools() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This downloads Google's official macOS Platform Tools ZIP into Application Support. It does not require Homebrew and does not change PATH.")
        }
    }

    private func feature(_ text: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundColor(.brandBlue)
                .frame(width: 19)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var platformToolsRow: some View {
        if let adbPath = model.adbPath {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.goodGreen)
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("ADB is available").font(.subheadline.weight(.semibold))
                    if !model.adbVersion.isEmpty {
                        Text(model.adbVersionShort)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                    Text(adbPath)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }
            if let probeError = model.adbProbeError, !probeError.isEmpty {
                Callout(tone: .danger, title: "ADB did not respond correctly", text: probeError)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundColor(.warnOrange)
                        .font(.system(size: 16, weight: .semibold))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.hasProbedADB ? "Android Platform Tools were not found" : "Looking for Android Platform Tools…")
                            .font(.subheadline.weight(.semibold))
                        Text("You can download Google's official macOS Platform Tools into Application Support. No administrator password or Homebrew is needed.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                HStack {
                    Button("Download official Platform Tools…") {
                        ui.showingInstallConfirmation = true
                    }
                    .disabled(model.isInstallingTools)
                    if model.isInstallingTools {
                        ProgressView().controlSize(.small)
                        Text("Downloading…").font(.caption).foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var connectionRow: some View {
        switch model.readiness {
        case .checking:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Checking USB debugging and connected headsets…").foregroundColor(.secondary)
            }
        case .noADB:
            Text("Install Android Platform Tools above, then check again.").foregroundColor(.secondary)
        case .adbError:
            Callout(tone: .danger, title: "Could not query devices", text: model.adbProbeError ?? "ADB returned an error.")
        case .noDevice:
            VStack(alignment: .leading, spacing: 8) {
                Text("No Quest detected").font(.subheadline.weight(.semibold))
                Text("Connect the headset by a data-capable USB cable, unlock it, and approve the USB debugging prompt on the headset. Then choose Check again.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .unauthorized:
            Callout(
                tone: .warning,
                title: "USB debugging permission is needed",
                text: "The Quest is connected but unauthorized. Put on the headset, approve the USB debugging prompt (choose Always allow from this computer), then choose Check again."
            )
        case .offline:
            Callout(tone: .warning, title: "Quest is offline", text: "Reconnect the USB cable, unlock the headset, and choose Check again.")
        case .ready:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.goodGreen)
                        .font(.system(size: 16, weight: .semibold))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.authorizedDevices.count == 1 ? "Authorized Quest connected" : "\(model.authorizedDevices.count) authorized Quests connected")
                            .font(.subheadline.weight(.semibold))
                        if let device = model.selectedDevice {
                            Text(device.label).font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if model.authorizedDevices.count > 1 {
                    Picker("Headset", selection: Binding(
                        get: { model.selectedSerial ?? model.authorizedDevices.first?.serial ?? "" },
                        set: { model.selectedSerial = $0 }
                    )) {
                        ForEach(model.authorizedDevices) { device in
                            Text(device.label).tag(device.serial)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 420)
                }
            }
        }
    }

    private func pendingGateCard(_ pending: PendingGate) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Callout(
                tone: .warning,
                title: "Interrupted recovery needs attention",
                text: "A previous run for \(pending.serial) saved the original DeviceConfig value [\(pending.originalGate)] but did not verify that it was put back. Continue is locked until this is restored."
            )
            HStack {
                if model.canRestorePendingNow {
                    Button("Restore original value") { model.restorePendingGate() }
                        .buttonStyle(.borderedProminent)
                } else if model.isRestoringPending {
                    ProgressView().controlSize(.small)
                    Text("Restoring and verifying…").font(.subheadline).foregroundColor(.secondary)
                } else {
                    Image(systemName: "cable.connector")
                        .foregroundColor(.secondary)
                    Text("Reconnect and select headset \(pending.serial) to restore it.")
                        .font(.subheadline).foregroundColor(.secondary).textSelection(.enabled)
                }
                Spacer()
            }
            if let message = model.pendingRestoreMessage {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(message.hasPrefix("Original") ? .goodGreen : .dangerRed)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }
}

// MARK: - 2. Consent

private struct ConsentView: View {
    @ObservedObject var model: RecoveryViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Before you begin").font(.title2.weight(.bold))
                Text("This is a community workaround for a specific controller pairing failure. It changes one headset setting temporarily — it does not reinstall or flash your controller.")
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Card("The exact sequence") {
                VStack(alignment: .leading, spacing: 14) {
                    NumberedRow(number: 1, title: "Take a BEFORE snapshot", text: "Read the headset's controller state for the side you select. Nothing is changed in this step.")
                    NumberedRow(number: 2, title: "Check the known failure signature", text: "The expected pattern includes SECURITY_REJECTION, a blocked controller, and TrackingStatus: NONE. The Windows tool lets you type RECOVER to proceed when it is absent.")
                    NumberedRow(number: 3, title: "Record the original gate, then enable it temporarily", text: "The gate is oculus_shared_os_services / oculus_mobile_bypass_permissive_pairing. Its exact value is saved first, and a crash-safe rollback record is written.")
                    NumberedRow(number: 4, title: "Capture your pairing attempt", text: "After the gate is enabled and logcat is running, you start the pairing attempt in the Meta Horizon phone app. The capture window is 60 seconds by default.")
                    NumberedRow(number: 5, title: "Restore, verify, and report", text: "The original value is put back automatically, read back for verification, and an AFTER snapshot plus report are saved.")
                }
            }

            Card("Keep these conditions while it runs") {
                VStack(alignment: .leading, spacing: 9) {
                    condition("Keep the Quest connected by USB and stay in Developer Mode with USB debugging authorized.", icon: "cable.connector")
                    condition("Do not quit this app, disconnect the headset, or let the Mac sleep during the capture.", icon: "moon.zzz.fill")
                    condition("If Meta Horizon offers an official controller update, let it finish. Do not interrupt it.", icon: "arrow.down.circle.fill")
                    condition("Do not deliberately unpair or reset a working controller to test this.", icon: "hand.raised.fill")
                    condition("Recent Horizon OS builds may block the DeviceConfig key with a SecurityException. The app will stop cleanly in that case.", icon: "exclamationmark.triangle.fill")
                }
            }

            Callout(tone: .info, title: "Nothing is flashed", text: "There is no firmware image, certificate, serial, APK, bootloader, or OS image installation in this workflow. The only mutation is the temporary DeviceConfig value, which is restored and checked.")

            HStack {
                Button("Back") { model.backToConnection() }
                    .controlSize(.large)
                Spacer()
                Button("I understand — choose controller") { model.beginChoosingSide() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }

    private func condition(_ text: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundColor(.brandBlue)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 3. Controller side and BEFORE snapshot

private struct ChooseSideView: View {
    @ObservedObject var model: RecoveryViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Which controller is failing?").font(.title2.weight(.bold))
                Text("Choose the Touch Pro controller you want the headset to pair. The app reads that controller's block from OVRRemoteService and does not unpair the other side.")
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 16) {
                ForEach(ControllerSide.allCases) { side in
                    sideCard(side)
                }
            }

            if let selected = model.selectedSide {
                Callout(tone: .info, title: "\(selected.cardTitle) selected", text: selected.pairingInstructions)
            }

            HStack {
                Button("Back") { model.backToConsent() }
                    .controlSize(.large)
                    .disabled(model.isDiagnosing)
                Spacer()
                if model.isDiagnosing {
                    ProgressView().controlSize(.small)
                    Text("Reading headset state…").foregroundColor(.secondary)
                }
                Button("Take BEFORE snapshot") { model.runDiagnosis() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.selectedSide == nil || model.isDiagnosing)
            }
        }
    }

    private func sideCard(_ side: ControllerSide) -> some View {
        let isSelected = model.selectedSide == side
        return Button {
            model.selectSide(side)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(side == .left ? "L" : "R")
                        .font(.system(size: 32, weight: .heavy, design: .rounded))
                        .foregroundColor(isSelected ? .white : .brandBlue)
                        .frame(width: 58, height: 58)
                        .background(RoundedRectangle(cornerRadius: 14).fill(isSelected ? Color.brandBlue : Color.brandBlue.opacity(0.10)))
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(isSelected ? .brandBlue : .secondary.opacity(0.5))
                }
                Text(side.cardTitle).font(.headline)
                Text("Pairing shortcut: \(side.pairingShortcut)")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 164, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.cardFill))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isSelected ? Color.brandBlue : Color.hairline, lineWidth: isSelected ? 2 : 1)
            )
            .shadow(color: .black.opacity(0.03), radius: 5, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(side.cardTitle), pairing shortcut \(side.pairingShortcut)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private final class DiagnosisUIState: ObservableObject {
    @Published var showingBlock = false
}

private struct DiagnosisView: View {
    @ObservedObject var model: RecoveryViewModel
    @StateObject private var ui = DiagnosisUIState()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.isDiagnosing || model.signature == nil {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.regular)
                    Text("Reading the BEFORE snapshot").font(.headline)
                    Text("Running dumpsys OVRRemoteService on the selected headset…")
                        .font(.subheadline).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 70)
            } else {
                diagnosisContent
            }
        }
    }

    @ViewBuilder
    private var diagnosisContent: some View {
        let signature = model.signature!
        let sideTitle = model.selectedSide?.cardTitle ?? "Controller"

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("Diagnostic snapshot").font(.title2.weight(.bold))
                Text(sideTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.brandBlue)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.brandBlue.opacity(0.12)))
            }
            Text("This reads only the selected controller's block. It is saved as the untouched BEFORE state.")
                .foregroundColor(.secondary)
        }

        Card("Evidence for the known failure signature") {
            VStack(alignment: .leading, spacing: 12) {
                EvidenceRow(title: "SECURITY_REJECTION", detail: "The controller block contains this error text.", found: signature.securityRejection)
                Divider()
                EvidenceRow(title: "Blocked controller", detail: "Status: Blocked or ExternalStatus: BLOCKED", found: signature.blocked)
                Divider()
                EvidenceRow(title: "TrackingStatus: NONE", detail: "The controller is not tracking.", found: signature.trackingNone)
            }
        }

        if signature.matched {
            Callout(tone: .success, title: "Validated failure signature detected", text: "All three expected signals are present. This controller matches the community recovery case. Continue to prepare the pairing capture.")
        } else {
            Callout(tone: .warning, title: "The exact failure signature was not found", text: "The original Windows utility lets a tester continue anyway by typing RECOVER. The workaround may not help, but it still does not flash firmware. Only continue if you understand that.")
        }

        if let paths = model.paths {
            Text("BEFORE saved to \(paths.before.path)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(.secondary)
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
        }

        if !signature.matched {
            Card("Override the signature check") {
                Text("Type RECOVER exactly as shown. This is the macOS equivalent of the upstream safety prompt, not a recommendation.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    TextField("RECOVER", text: $model.overrideText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onSubmit { model.continueFromDiagnosis() }
                    Text(model.overrideText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "RECOVER" ? "Override accepted" : "Not yet accepted")
                        .font(.caption)
                        .foregroundColor(model.overrideText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "RECOVER" ? .goodGreen : .secondary)
                }
            }
        }

        DisclosureGroup("View the extracted controller block", isExpanded: $ui.showingBlock) {
            ScrollView {
                Text(model.beforeBlock.isEmpty ? "(No matching controller block was found in the BEFORE output.)" : model.beforeBlock)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxHeight: 220)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.05)))
            .padding(.top, 8)
        }

        HStack {
            Button("Back to controller choice") { model.backToChoose() }
                .controlSize(.large)
            Spacer()
            Button(signature.matched ? "Continue to recovery" : "Continue anyway") {
                model.continueFromDiagnosis()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!signature.matched && model.overrideText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != "RECOVER")
        }
    }
}

// MARK: - 4. Ready to capture

private struct ReadyView: View {
    @ObservedObject var model: RecoveryViewModel

    var body: some View {
        let side = model.selectedSide ?? .right

        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Ready to capture the pairing attempt").font(.title2.weight(.bold))
                Text("The next button is the point of no return: it temporarily enables the pairing-recovery gate and starts logcat. You will start pairing only after the capture is running.")
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Card("Set up in this order") {
                VStack(alignment: .leading, spacing: 14) {
                    NumberedRow(number: 1, title: "Put only the \(side.rawValue.lowercased()) controller in pairing mode", text: side.pairingInstructions + " Do this close to the next step.")
                    NumberedRow(number: 2, title: "Get the Meta Horizon phone app ready — do NOT start pairing yet", text: "On your phone, open Meta Horizon → Menu → Devices → your headset → Headset settings → Controllers. Do not tap Pair new controller until the Mac timer is running.")
                    NumberedRow(number: 3, title: "Start the recovery capture here", text: "The app reads and records the original DeviceConfig value, temporarily enables it, clears old logcat, and starts capturing.")
                    NumberedRow(number: 4, title: "Start pairing in the Meta Horizon phone app immediately", text: "When the large timer is shown, tap Pair new controller, choose Right, then hold Meta/Oculus + B until the controller LED blinks. Keep the headset connected until the app restores and reads back the original gate.")
                }
            }

            Card("Capture settings") {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pairing capture window").font(.subheadline.weight(.semibold))
                        Text("The upstream default is 60 seconds. The gate is restored as soon as this window ends.")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Stepper(value: $model.windowSeconds, in: 30...120, step: 15) {
                        Text("\(model.windowSeconds) seconds")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .frame(minWidth: 92, alignment: .trailing)
                    }
                    .fixedSize()
                }
            }

            Callout(tone: .warning, title: "Keep this app open while it runs", text: "Quit is blocked during the capture and restoration. If the app is interrupted, the pending rollback record lets it offer a restore on the next launch.")

            HStack {
                Button("Back") { model.backToDiagnosis() }
                    .controlSize(.large)
                Spacer()
                Button("Enable gate & start \(model.windowSeconds)s capture") { model.startRecovery() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }
}

// MARK: - 5. Capture in progress

private struct CapturingView: View {
    @ObservedObject var model: RecoveryViewModel

    var body: some View {
        let side = model.selectedSide ?? .right
        let remaining = model.captureRemaining
        let capturing = remaining != nil

        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text(capturing ? "CAPTURE IS RUNNING NOW" : "Recovery in progress").font(.title2.weight(.bold))
                Text("Keep the USB cable connected and do not quit the app. The original DeviceConfig value will be restored automatically when this window ends.")
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Card {
                VStack(spacing: 20) {
                    if let remaining {
                        HStack(spacing: 24) {
                            ZStack {
                                Circle()
                                    .stroke(Color.brandBlue.opacity(0.15), lineWidth: 10)
                                Circle()
                                    .trim(from: 0, to: max(0.002, model.remainingFraction()))
                                    .stroke(Color.brandBlue, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                VStack(spacing: 1) {
                                    Text(String(format: "%02d:%02d", remaining / 60, remaining % 60))
                                        .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                                    Text("remaining")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }
                            .frame(width: 128, height: 128)
                            .accessibilityLabel("\(remaining) seconds remaining")

                            VStack(alignment: .leading, spacing: 8) {
                                Text("Start the pairing attempt in the Meta Horizon phone app now.").font(.title3.weight(.semibold))
                                Text(side.pairingInstructions)
                                    .font(.subheadline.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("If Meta starts an official controller update, let it finish and do not interrupt it.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                    } else {
                        ProgressView().controlSize(.regular)
                    }

                    VStack(spacing: 5) {
                        Text(stageTitle).font(.headline)
                        Text(stageDetail)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 14)
            }

            if capturing {
                Callout(tone: .warning, title: "Pair now", text: "The pairing-recovery gate is enabled and logcat is recording. Start the pairing attempt immediately; the app restores the original setting when the timer reaches zero.")
            } else {
                Callout(tone: .info, title: "Please wait", text: "This step is automatic. Do not close the app or disconnect the headset while the gate is being read, changed, or restored.")
            }
        }
    }

    private var stageTitle: String {
        switch model.progressStage {
        case .readingGate: return "Reading the original DeviceConfig value"
        case .enablingGate: return "Temporarily enabling the pairing-recovery gate"
        case .capturing: return "CAPTURE IS RUNNING NOW"
        case .restoringGate: return "Restoring the original DeviceConfig value"
        case .readingAfter: return "Reading the controller's updated state"
        case .evaluating: return "Evaluating the evidence and writing the report"
        case .none: return "Preparing the recovery"
        }
    }

    private var stageDetail: String {
        switch model.progressStage {
        case .readingGate:
            return "The value is recorded before anything is changed so it can be restored exactly."
        case .enablingGate:
            return "This should only take a moment. If Horizon blocks the key, the app reports it and puts the original value back."
        case .capturing:
            return "Logcat on the headset is recording the pairing exchange."
        case .restoringGate:
            return "The pairing window has ended. The original value is being put back and read back for verification."
        case .readingAfter:
            return "Waiting a few seconds for the controller state to settle, then requesting a fresh OVRRemoteService dump."
        case .evaluating:
            return "Checking pairing success, connection, tracking, running state, rejection status, and gate restoration."
        case .none:
            return "Preparing the report."
        }
    }
}

// MARK: - 6. Result

private struct ResultView: View {
    @ObservedObject var model: RecoveryViewModel

    var body: some View {
        if let outcome = model.outcome, let result = model.finalResult {
            VStack(alignment: .leading, spacing: 18) {
                resultHeader(result: result)

                if let gateError = outcome.gateError, !gateError.isEmpty {
                    Callout(tone: .danger, title: "Horizon rejected the pairing-recovery gate", text: gateError)
                } else if let error = outcome.errorMessage, !error.isEmpty {
                    Callout(tone: .warning, title: "Recovery note", text: error)
                }

                if !outcome.gateRestored && model.pendingGate != nil {
                    Callout(tone: .danger, title: "The original setting is not verified", text: "A rollback record was kept. Use Go to Connection and choose Restore original value before trying another recovery.")
                }

                Card("What the evidence says") {
                    VStack(alignment: .leading, spacing: 12) {
                        CheckRow(title: "Pairing succeeded in the captured log", detail: "cms_secure_pair_success, Secure pairing result: true, or a positive Successfully paired line", ok: outcome.after.pairSuccess)
                        Divider()
                        CheckRow(title: "Controller is Active", detail: "Status: Active", ok: outcome.after.active)
                        Divider()
                        CheckRow(title: "Controller is connected", detail: "ExternalStatus: CONNECTED_ACTIVE or CONNECTED_INACTIVE", ok: outcome.after.connected)
                        Divider()
                        CheckRow(title: "Controller is tracking in position", detail: "TrackingStatus: POSITION", ok: outcome.after.trackingPosition)
                        Divider()
                        CheckRow(title: "Controller state is Running", detail: "Current state: Running", ok: outcome.after.running)
                        Divider()
                        CheckRow(title: "No SECURITY_REJECTION in AFTER", detail: "The selected controller block no longer contains this rejection", ok: !outcome.after.securityRejection)
                        Divider()
                        CheckRow(title: "Original DeviceConfig value restored", detail: "Original [\(outcome.originalGate)] → read back [\(outcome.restoredGate)]", ok: outcome.gateRestored)
                    }
                }

                if let paths = model.paths {
                    Card("Saved files") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(paths.directory.path)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .truncationMode(.middle)
                            HStack(spacing: 12) {
                                fileChip("Report", paths.report.lastPathComponent)
                                fileChip("BEFORE", paths.before.lastPathComponent)
                                fileChip("AFTER", paths.after.lastPathComponent)
                                fileChip("PAIRING", paths.pairing.lastPathComponent)
                            }
                        }
                    }
                }

                HStack(spacing: 12) {
                    if let paths = model.paths {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([paths.report])
                        } label: {
                            Label("Show saved files in Finder", systemImage: "folder.fill")
                        }
                        .controlSize(.large)
                    }
                    Spacer()
                    if model.pendingGate != nil {
                        Button("Go to Connection to restore") { model.backToConnection() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    } else {
                        Button("Run again") { model.startAnotherRun() }
                            .controlSize(.large)
                    }
                }

                Text("Share the report and logs privately. They can contain device IDs or serial numbers. After a PASS, if Meta offers an official controller update, let it finish and do not interrupt it.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("No result is available.").foregroundColor(.secondary)
        }
    }

    private func resultHeader(result: FinalResult) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: result == .pass ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 36, weight: .semibold))
                .foregroundColor(result == .pass ? .goodGreen : .warnOrange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(result.title).font(.title.weight(.bold))
                Text(result == .pass
                     ? "The pairing log showed success and every AFTER check passed. The original DeviceConfig value was restored and verified. Your controller should now be paired; check it in the headset."
                     : "Not every PASS criterion was met. Your files were kept for review. Do not assume the controller is fixed just because the run finished.")
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func fileChip(_ label: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundColor(.secondary)
            Text(name)
                .font(.system(size: 10, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.brandBlue.opacity(0.07)))
    }
}
