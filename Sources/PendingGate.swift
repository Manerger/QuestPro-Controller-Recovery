import Foundation

struct PendingGate: Codable, Equatable, Sendable {
    let serial: String
    let originalGate: String
    let savedAt: Date
}

/// A tiny write-ahead record. It is written before the temporary DeviceConfig
/// value is changed and removed only after the original value has been read
/// back successfully. If the app is force-quit or the Mac loses power mid-run,
/// the next launch can offer a restore instead of silently forgetting the value.
struct PendingGateStore: Sendable {
    let url: URL

    init(url: URL = PendingGateStore.defaultURL) {
        self.url = url
    }

    static var defaultURL: URL {
        AppPaths.applicationSupport.appendingPathComponent("pending-gate.json")
    }

    func load() -> PendingGate? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PendingGate.self, from: data)
    }

    func save(_ pending: PendingGate) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(pending)
        try data.write(to: url, options: .atomic)
    }

    func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
