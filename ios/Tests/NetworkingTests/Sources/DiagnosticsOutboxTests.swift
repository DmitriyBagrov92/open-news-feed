import Foundation
import Networking
import Testing

/// Crash reports wait on the device until the server has them — in order, bounded, and never
/// lost to a transient failure.
@Suite("Diagnostics outbox")
struct DiagnosticsOutboxTests {
    private func outbox() -> DiagnosticsOutbox {
        DiagnosticsOutbox(directory: FileManager.default.temporaryDirectory.appending(path: "outbox-\(UUID().uuidString)"))
    }

    private func report(_ number: Int) -> Data { Data(#"{"n":\#(number)}"#.utf8) }

    private func failure(_ status: Int) -> APIError {
        .server(status: status, code: "x", message: "", retryAfter: nil)
    }

    @Test("the envelope wraps one MetricKit diagnostic with its kind and the app's version — nothing else")
    func envelope() throws {
        let crash = try Fixtures.data("diagnostics/metrickit-crash.json")
        let data = try #require(DiagnosticReport.envelope(kind: "crash", diagnostic: crash, appVersion: "1.0", appBuild: "116"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["kind", "appVersion", "appBuild", "diagnostic"])
        #expect(object["kind"] as? String == "crash")
        #expect(object["appBuild"] as? String == "116")
        #expect((object["diagnostic"] as? [String: Any])?["diagnosticMetaData"] != nil)
        #expect(DiagnosticReport.envelope(kind: "crash", diagnostic: Data("[1]".utf8), appVersion: "1", appBuild: "1") == nil)
        #expect(DiagnosticReport.envelope(kind: "crash", diagnostic: Data("nope".utf8), appVersion: "1", appBuild: "1") == nil)
    }

    @Test("reports leave oldest first, and only once the server has them")
    func sendsInOrder() async {
        let box = outbox()
        for number in 1...3 { await box.enqueue(report(number)) }
        let sent = LockedValue([Data]())
        let count = await box.flush { data in sent.update { $0.append(data) } }
        #expect(count == 3)
        #expect(sent.value == [report(1), report(2), report(3)])
        #expect(await box.pendingCount == 0)
    }

    @Test("a failure that may pass keeps every report; a refusal for good drops only that one")
    func failures() async {
        let box = outbox()
        for number in 1...3 { await box.enqueue(report(number)) }
        #expect(await box.flush { _ in throw failure(503) } == 0, "the server is down")
        #expect(await box.flush { _ in throw failure(404) } == 0, "the endpoint is not deployed yet")
        #expect(await box.flush { _ in throw failure(429) } == 0, "slow down")
        #expect(await box.flush { _ in throw APIError.network(.notConnectedToInternet) } == 0, "offline")
        #expect(await box.pendingCount == 3)
        let calls = LockedValue(0)
        let sent = await box.flush { _ in
            let call = calls.update { count -> Int in
                count += 1
                return count
            }
            if call == 1 { throw failure(400) }
        }
        #expect(sent == 2, "the refused one is dropped, the others go through")
        #expect(await box.pendingCount == 0)
    }

    @Test("a report too large to be accepted is never kept; past capacity the oldest leave first")
    func limits() async {
        let box = outbox()
        #expect(await box.enqueue(Data(count: DiagnosticsOutbox.maximumSize + 1)) == false)
        for number in 1...(DiagnosticsOutbox.capacity + 5) { await box.enqueue(report(number)) }
        #expect(await box.pendingCount == DiagnosticsOutbox.capacity)
        let sent = LockedValue([Data]())
        await box.flush { data in sent.update { $0.append(data) } }
        #expect(sent.value.first == report(6), "the five oldest made room")
    }
}
