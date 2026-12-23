import CoreModels
import DesignSystem
import SwiftUI

/// The columns of a feed for the space it has: even ones, or — on an open iPhone Duo — two that meet
/// at the fold.
public struct FeedColumns: Equatable, Sendable {
    public static let spacing: CGFloat = 32

    /// The side margin.
    public let gutter: CGFloat
    public let widths: [CGFloat]
    /// Between two columns.
    public let gap: CGFloat
    /// Columns a poster takes: one when the only gap is the fold.
    public let posterSpan: Int

    public var count: Int { widths.count }

    public init(width: CGFloat, cardMin: CGFloat, fold: VerticalFold? = nil) {
        let count = FeedLayout.columns(forWidth: width, cardMin: cardMin)
        guard count > 1 else {
            gutter = Tokens.Space.page
            widths = [max(0, width - Tokens.Space.page * 2)]
            gap = 0
            posterSpan = 1
            return
        }
        gutter = 24
        if let fold {
            // the gap is centred on the fold and never narrower than the usual one
            let gap = max(Self.spacing, fold.upper - fold.lower)
            let sides = [fold.middle - gap / 2 - gutter, width - fold.middle - gap / 2 - gutter]
            // a fold far off the middle (a pane beside the feed) is no place for a column gap
            if sides.allSatisfy({ $0 >= Self.minimumFoldedColumn }) {
                self.gap = gap
                widths = sides
                posterSpan = 1
                return
            }
        }
        gap = Self.spacing
        widths = Array(repeating: (width - gutter * 2 - Self.spacing * CGFloat(count - 1)) / CGFloat(count), count: count)
        posterSpan = 2
    }

    static let minimumFoldedColumn: CGFloat = 240
}

public extension FeedLayout {
    static func blocks(_ items: [FeedItem], columns: FeedColumns) -> [FeedBlock] {
        blocks(items, columns: columns.count, posterSpan: columns.posterSpan)
    }
}

/// One mosaic block: a row of cards, or a poster with cards stacked beside it.
public struct FeedBlockView: View {
    let block: FeedBlock
    let columns: FeedColumns
    @Environment(\.cardSizing) private var sizing

    public init(block: FeedBlock, columns: FeedColumns) {
        self.block = block
        self.columns = columns
    }

    public var body: some View {
        switch block {
        case .row(let items) where columns.count == 1:
            VStack(spacing: 0) {
                ArticleCard(items[0])
                Divider()
            }
            .padding(.horizontal, columns.gutter)
        case .row(let items):
            HStack(alignment: .top, spacing: columns.gap) {
                ForEach(Array(zip(items, columns.widths)), id: \.0.id) { item, width in
                    cell(item).frame(width: width)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, columns.gutter)
        case .poster(let item, _) where columns.count == 1:
            ArticleCard(item)
                .padding(.horizontal, columns.gutter)
                .padding(.vertical, 14)
        case .poster(let item, let side):
            let span = item.variant == .hero ? 3 : 2
            let posterWidth = columns.widths.prefix(columns.posterSpan).reduce(0, +) + columns.gap * CGFloat(columns.posterSpan - 1)
            HStack(alignment: .top, spacing: columns.gap) {
                ArticleCard(item, height: sizing.rowHeight * CGFloat(span) - 28)
                    .frame(width: posterWidth)
                    .padding(.vertical, 14)
                ForEach(Array(zip(side, columns.widths.dropFirst(columns.posterSpan)).enumerated()), id: \.offset) { _, column in
                    VStack(spacing: 0) {
                        ForEach(column.0) { cell($0) }
                    }
                    .frame(width: column.1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, columns.gutter)
        }
    }

    private func cell(_ item: FeedItem) -> some View {
        VStack(spacing: 0) {
            ArticleCard(item, swipes: false)
            Spacer(minLength: 0)
            Divider()
        }
        .frame(height: sizing.rowHeight, alignment: .top)
        .clipped()
    }
}

