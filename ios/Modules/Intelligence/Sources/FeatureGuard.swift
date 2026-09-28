import Dependencies
import Foundation

/// Apple's on-device frameworks run inside the app's process. Should Apple Intelligence or the
/// on-device translator ever bring the app down, the next launch finds that feature still marked as
/// running and switches it off — the ladders fall through to the server and local rungs — until the
/// app or the system is updated, or `pause` has passed. A run the system suspends in the background
/// is no crash: leaving the foreground lifts the marks, coming back restores those still running.
public final class FeatureGuard: @unchecked Sendable {
    public enum Feature: String, Sendable, CaseIterable {
        case languageModel
        case translation
    }

    /// How long a feature stays off after it went down with the app (unless an update comes first).
    public static let pause: TimeInterval = 3 * 24 * 60 * 60

    private let defaults: UserDefaults
    private let build: String
    private let lock = NSLock()
    private var running: [Feature: Int] = [:]
    private var paused: Set<Feature> = []
    private var inForeground = true

    /// Reads what the previous launch left behind: a feature still marked as running ended with the app.
    /// - Parameters:
    ///   - defaults: where the marks outlive a crash.
    ///   - build: the app and system versions — the pause holds only for the build it happened on.
    public init(defaults: UserDefaults, build: String, now: Date = Date()) {
        self.defaults = defaults
        self.build = build
        for feature in Feature.allCases {
            if let crashedBuild = defaults.string(forKey: Self.key(feature, "running")) {
                defaults.set(now.addingTimeInterval(Self.pause).timeIntervalSince1970, forKey: Self.key(feature, "pausedUntil"))
                defaults.set(crashedBuild, forKey: Self.key(feature, "pausedBuild"))
                defaults.removeObject(forKey: Self.key(feature, "running"))
            }
            let until = defaults.double(forKey: Self.key(feature, "pausedUntil"))
            if until > now.timeIntervalSince1970, defaults.string(forKey: Self.key(feature, "pausedBuild")) == build {
                paused.insert(feature)
            } else if until > 0 {
                defaults.removeObject(forKey: Self.key(feature, "pausedUntil"))
                defaults.removeObject(forKey: Self.key(feature, "pausedBuild"))
            }
        }
    }

    /// True while the feature is off after a crash: the app does without it.
    public func isPaused(_ feature: Feature) -> Bool {
        lock.withLock { paused.contains(feature) }
    }

    /// Runs `work` marked as `feature`: should the app end inside it, the next launch pauses the feature.
    public func run<T: Sendable>(_ feature: Feature, _ work: @Sendable () async throws -> T) async rethrows -> T {
        begin(feature)
        defer { end(feature) }
        return try await work()
    }

    /// The scene entered or left the foreground: a run the system suspends in the background is no crash.
    public func setForeground(_ foreground: Bool) {
        lock.withLock {
            inForeground = foreground
            for feature in Feature.allCases {
                mark(feature, foreground && running[feature, default: 0] > 0)
            }
        }
    }

    private func begin(_ feature: Feature) {
        lock.withLock {
            running[feature, default: 0] += 1
            if inForeground { mark(feature, true) }
        }
    }

    private func end(_ feature: Feature) {
        lock.withLock {
            let left = max(0, running[feature, default: 1] - 1)
            running[feature] = left
            if left == 0 { mark(feature, false) }
        }
    }

    private func mark(_ feature: Feature, _ on: Bool) {
        if on {
            defaults.set(build, forKey: Self.key(feature, "running"))
        } else {
            defaults.removeObject(forKey: Self.key(feature, "running"))
        }
    }

    private static func key(_ feature: Feature, _ field: String) -> String {
        "featureGuard.\(feature.rawValue).\(field)"
    }

    /// The installed app and the system it runs on.
    public static var currentBuild: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let number = info["CFBundleVersion"] as? String ?? ""
        return "\(version) (\(number)) · \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }
}

extension FeatureGuard: DependencyKey {
    public static let liveValue = FeatureGuard(defaults: .standard, build: FeatureGuard.currentBuild)

    public static var testValue: FeatureGuard {
        FeatureGuard(defaults: UserDefaults(suiteName: "FeatureGuard.\(UUID().uuidString)") ?? UserDefaults(), build: "test")
    }
}

public extension DependencyValues {
    var featureGuard: FeatureGuard {
        get { self[FeatureGuard.self] }
        set { self[FeatureGuard.self] = newValue }
    }
}
