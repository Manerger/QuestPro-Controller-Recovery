import SwiftUI
import AppKit

@main
struct QuestProRecoveryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = RecoveryViewModel.shared

    var body: some Scene {
        Window("Quest Pro Controller Recovery", id: "main") {
            RootView(model: model)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 960, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if RecoveryViewModel.shared.needsTerminationGuard {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Recovery is still in progress"
            alert.informativeText = "The pairing-recovery setting has been temporarily changed. Wait for the capture window to end and for the original value to be restored and verified before quitting. Closing the window is safe; the recovery keeps running in the background."
            alert.addButton(withTitle: "Keep Waiting")
            alert.runModal()
            return .terminateCancel
        }
        return .terminateNow
    }
}
