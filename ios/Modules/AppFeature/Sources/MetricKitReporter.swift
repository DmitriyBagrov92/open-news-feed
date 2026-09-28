import Dependencies
import Foundation
import MetricKit
import Networking

/// Apple's MetricKit hands the app the crash, hang, CPU, disk-write and slow-launch reports of its
/// earlier runs — at the next launch, and only on devices whose owner shares analytics with app
/// developers. Each one goes into the outbox and on to our server (`POST /api/diagnostics`), where
/// scripts/diagnostics.mjs reads it and symbolicates its stack with the build's dSYMs.
public final class MetricKitReporter: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    public static let shared = MetricKitReporter()

    private let outbox: DiagnosticsOutbox
    private let lock = NSLock()
    private var isStarted = false

    init(outbox: DiagnosticsOutbox = .shared) {
        self.outbox = outbox
    }

    /// Subscribes, and sends what still waits once the launch has settled (the feed goes first).
    public func start() {
        let first = lock.withLock {
            defer { isStarted = true }
            return !isStarted
        }
        guard first else { return }
        MXMetricManager.shared.add(self)
        Task.detached(priority: .utility) { [outbox] in
            try? await Task.sleep(for: .seconds(15))
            await Self.flush(outbox)
        }
    }

    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        var reports: [Data] = []
        for payload in payloads {
            var diagnostics: [(kind: String, diagnostic: MXDiagnostic)] = []
            diagnostics += (payload.crashDiagnostics ?? []).map { ("crash", $0) }
            diagnostics += (payload.hangDiagnostics ?? []).map { ("hang", $0) }
            diagnostics += (payload.cpuExceptionDiagnostics ?? []).map { ("cpu", $0) }
            diagnostics += (payload.diskWriteExceptionDiagnostics ?? []).map { ("disk", $0) }
            diagnostics += (payload.appLaunchDiagnostics ?? []).map { ("launch", $0) }
            for entry in diagnostics {
                let json = entry.diagnostic.jsonRepresentation()
                if let report = DiagnosticReport.envelope(kind: entry.kind, diagnostic: json, appVersion: version, appBuild: build) {
                    reports.append(report)
                }
            }
        }
        guard !reports.isEmpty else { return }
        Task.detached(priority: .utility) { [outbox] in
            for report in reports { await outbox.enqueue(report) }
            await Self.flush(outbox)
        }
    }

    private static func flush(_ outbox: DiagnosticsOutbox) async {
        @Dependency(\.meridianAPI) var api
        await outbox.flush { report in try await api.sendDiagnostic(report) }
    }
}
