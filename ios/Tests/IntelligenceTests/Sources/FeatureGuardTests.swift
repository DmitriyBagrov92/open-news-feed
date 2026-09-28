import Foundation
import Intelligence
import Testing

/// A feature that went down with the app stays off at the next launch; nothing else does.
@Suite("Feature guard")
struct FeatureGuardTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "FeatureGuardTests.\(UUID().uuidString)") ?? UserDefaults()
    }

    /// Starts a run of `feature` that stays open until the returned closure is called.
    private func openRun(_ features: FeatureGuard, _ feature: FeatureGuard.Feature) async -> @Sendable () async -> Void {
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let (release, releaseContinuation) = AsyncStream<Void>.makeStream()
        let task = Task {
            await features.run(feature) {
                startedContinuation.yield()
                for await _ in release { break }
                return 0
            }
        }
        for await _ in started { break }
        return {
            releaseContinuation.yield()
            _ = await task.value
        }
    }

    @Test("runs that end leave nothing behind")
    func finishedRuns() async throws {
        let store = defaults()
        let features = FeatureGuard(defaults: store, build: "1")
        let value = try await features.run(.languageModel) { 42 }
        #expect(value == 42)
        await #expect(throws: CancellationError.self) {
            try await features.run(.translation) { () throws -> Int in throw CancellationError() }
        }
        let next = FeatureGuard(defaults: store, build: "1")
        #expect(!next.isPaused(.languageModel) && !next.isPaused(.translation))
    }

    @Test("the feature the app ended in is paused at the next launch, the other one is not")
    func crashPauses() async {
        let store = defaults()
        let features = FeatureGuard(defaults: store, build: "1")
        let finish = await openRun(features, .languageModel)
        // the app ends here; the next launch reads what it left
        let next = FeatureGuard(defaults: store, build: "1")
        #expect(next.isPaused(.languageModel))
        #expect(!next.isPaused(.translation))
        let later = FeatureGuard(defaults: store, build: "1")
        #expect(later.isPaused(.languageModel), "the pause holds over further launches")
        await finish()
    }

    @Test("an update or the end of the pause brings the feature back")
    func pauseLifts() async {
        let store = defaults()
        let finish = await openRun(FeatureGuard(defaults: store, build: "1"), .translation)
        let now = Date()
        #expect(FeatureGuard(defaults: store, build: "1", now: now).isPaused(.translation))
        #expect(!FeatureGuard(defaults: store, build: "1", now: now.addingTimeInterval(FeatureGuard.pause + 1)).isPaused(.translation))
        #expect(!FeatureGuard(defaults: store, build: "1").isPaused(.translation), "an expired pause is gone for good")

        let store2 = defaults()
        let finish2 = await openRun(FeatureGuard(defaults: store2, build: "1"), .translation)
        #expect(!FeatureGuard(defaults: store2, build: "2").isPaused(.translation), "a new build or system tries again")
        await finish()
        await finish2()
    }

    @Test("a run the system suspends in the background is no crash; back in the foreground it counts again")
    func background() async {
        let store = defaults()
        let features = FeatureGuard(defaults: store, build: "1")
        let finish = await openRun(features, .languageModel)
        features.setForeground(false)
        let copy = defaults()
        for (key, value) in store.dictionaryRepresentation() where key.hasPrefix("featureGuard.") { copy.set(value, forKey: key) }
        #expect(!FeatureGuard(defaults: copy, build: "1").isPaused(.languageModel), "suspended: not marked")
        features.setForeground(true)
        #expect(FeatureGuard(defaults: store, build: "1").isPaused(.languageModel), "running again in the foreground")
        await finish()
    }
}
