import CoreModels
import Observation
import os
import SwiftUI

/// `@Environment(Store.self)` that never ends the app. SwiftUI's own lookup stops the process when
/// the object is missing (a view hosted outside the root's environment); this one hands the view the
/// store's detached instance and logs a fault once per type.
@MainActor
@propertyWrapper
public struct EnvironmentStore<Store: AnyObject & Observable & DetachedFallback>: DynamicProperty {
    @Environment(Store.self) private var injected: Store?

    public init() {}

    public var wrappedValue: Store {
        if let injected { return injected }
        MissingEnvironment.report(Store.self)
        return Store.detached
    }
}

@MainActor
enum MissingEnvironment {
    private static var reported: Set<ObjectIdentifier> = []
    private static let log = Logger(subsystem: "info.meridi.app", category: "safety")

    static func report(_ type: Any.Type) {
        guard reported.insert(ObjectIdentifier(type)).inserted else { return }
        log.fault("\(String(describing: type), privacy: .public) is missing from the environment — a detached instance stands in")
    }
}
