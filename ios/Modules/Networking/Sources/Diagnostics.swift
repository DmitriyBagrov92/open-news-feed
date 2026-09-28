import Foundation

/// The body of `POST /api/diagnostics` (docs/ARCHITECTURE.md › Diagnostics).
public enum DiagnosticReport {
    /// One MetricKit diagnostic's JSON with its kind (`crash`, `hang`, `cpu`, `disk`, `launch`) and the
    /// app's version; `nil` when the JSON is not an object. No identifier of any kind goes in.
    public static func envelope(kind: String, diagnostic json: Data, appVersion: String, appBuild: String) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: json), object is [String: Any] else { return nil }
        let body: [String: Any] = ["kind": kind, "appVersion": appVersion, "appBuild": appBuild, "diagnostic": object]
        return try? JSONSerialization.data(withJSONObject: body)
    }
}

/// Crash and performance reports on their way to the server. Apple's MetricKit hands each one to the
/// app once (AppFeature `MetricKitReporter`), so it waits here as a file — surviving the next crash,
/// a missing network or a server that is down — until the server has it. Oldest first; at most
/// `capacity` wait, the oldest leave first when more arrive.
public actor DiagnosticsOutbox {
    public static let shared = DiagnosticsOutbox(
        directory: URL.applicationSupportDirectory.appending(path: "Meridian/Diagnostics", directoryHint: .isDirectory)
    )

    public static let capacity = 30
    /// The server takes up to 1 MB; a larger report could never be sent.
    public static let maximumSize = 900_000

    private let directory: URL
    private var isFlushing = false
    /// Orders reports written within one millisecond.
    private var sequence = 0

    public init(directory: URL) {
        self.directory = directory
    }

    /// Keeps a report for sending; false when it is too large to be accepted or cannot be written.
    @discardableResult
    public func enqueue(_ report: Data) -> Bool {
        guard report.count <= Self.maximumSize else { return false }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        sequence = (sequence + 1) % 1_000_000
        let name = Self.padded(Int64(Date().timeIntervalSince1970 * 1000), 14) + "-" + Self.padded(Int64(sequence), 6)
            + "-" + UUID().uuidString + ".json"
        do {
            try report.write(to: directory.appending(path: name), options: .atomic)
        } catch {
            return false
        }
        let waiting = files()
        for file in waiting.prefix(max(0, waiting.count - Self.capacity)) {
            try? FileManager.default.removeItem(at: file)
        }
        return true
    }

    /// How many reports wait.
    public var pendingCount: Int { files().count }

    /// Sends what waits, oldest first. A report the server took — or refused for good (a 4xx other than
    /// 404, 408, 429) — leaves the device; at the first failure that may pass (offline, 5xx, 429, a
    /// server without the endpoint yet) the rest waits for the next flush. Returns how many were sent.
    @discardableResult
    public func flush(_ send: @Sendable (Data) async throws -> Void) async -> Int {
        guard !isFlushing else { return 0 }
        isFlushing = true
        defer { isFlushing = false }
        var sent = 0
        for file in files() {
            guard let report = try? Data(contentsOf: file) else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            do {
                try await send(report)
                try? FileManager.default.removeItem(at: file)
                sent += 1
            } catch let error as APIError {
                guard let status = error.status, (400..<500).contains(status), ![404, 408, 429].contains(status) else { break }
                try? FileManager.default.removeItem(at: file)
            } catch {
                break
            }
        }
        return sent
    }

    private static func padded(_ number: Int64, _ width: Int) -> String {
        let digits = String(max(0, number))
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    private func files() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        return names.filter { $0.hasSuffix(".json") }.sorted().map { directory.appending(path: $0) }
    }
}
