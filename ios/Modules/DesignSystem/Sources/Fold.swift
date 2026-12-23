import SwiftUI

/// The fold of an iPhone Duo where it runs top to bottom through a view, in the view's own
/// coordinates: the strip the system wants free of controls around the hinge (40 pt on the open inner
/// display, iOS 27.2). Layouts put a gap between two columns there whether the device is flat or half
/// folded, so nothing jumps when the reader folds it.
public struct VerticalFold: Equatable, Hashable, Sendable {
    public let lower: CGFloat
    public let upper: CGFloat
    /// The hinge itself.
    public var middle: CGFloat { (lower + upper) / 2 }

    /// `nil` unless the fold really divides a view of this width.
    public init?(lower: CGFloat, upper: CGFloat, in width: CGFloat) {
        guard lower.isFinite, upper.isFinite, width.isFinite, lower > 0, upper >= lower, upper < width else { return nil }
        self.lower = lower
        self.upper = upper
    }
}

public extension GeometryProxy {
    /// `nil` on devices without a hinge, before iOS 27.1, and while the fold runs side to side.
    var verticalFold: VerticalFold? {
        guard #available(iOS 27.1, *) else { return nil }
        // physical left to right: the layouts below mirror nothing themselves
        for region in reservedRegions(kind: .division, options: .includeInactive) where region.frame.height > region.frame.width {
            if let fold = VerticalFold(lower: region.frame.minX, upper: region.frame.maxX, in: size.width) { return fold }
        }
        return nil
    }
}

public extension EnvironmentValues {
    /// The system lays the bars out in a column at the side of the screen (iPhone Duo).
    var hasVerticalBars: Bool {
        guard #available(iOS 27.1, *) else { return false }
        return toolbarVerticalEdge != nil
    }

    /// Stories open in a pane beside the feed (wide windows) instead of over it.
    @Entry var opensStoriesInPane = false
}
