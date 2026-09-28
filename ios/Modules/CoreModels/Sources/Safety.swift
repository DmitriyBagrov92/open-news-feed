import Foundation

/// A store the views read from the SwiftUI environment. SwiftUI ends the app when an environment
/// object is missing (a view hosted outside the root's environment); the views read these stores
/// through `EnvironmentStore` (DesignSystem), which hands them this detached instance instead — a
/// missing injection costs that view its shared state, never the app.
@MainActor
public protocol DetachedFallback: AnyObject {
    static var detached: Self { get }
}

public extension BinaryFloatingPoint {
    /// `Int(self)` without the trap: `Int(Double.nan)` and `Int(Double.infinity)` end the app, so NaN
    /// becomes 0 and out-of-range values clamp to `Int`'s bounds.
    var clampedInt: Int {
        if isNaN { return 0 }
        if self >= Self(Int.max) { return .max }
        if self <= Self(Int.min) { return .min }
        return Int(self)
    }
}
