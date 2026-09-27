import Dependencies

/// Whether a story shows the publisher's text (extracted from its page) or the headline and the
/// description from its feed with the way to the page. The App Store build ships the excerpt
/// (Guideline 5.2: the publishers' full text is content the app holds no licence for); the reader
/// stays in the code for a licensed release. Unit and integration tests keep the reader on — they
/// test its machinery; UI tests choose with `FULL_TEXT`.
public struct ReaderPolicy: Sendable, Equatable {
    public var showsPublisherText: Bool

    public init(showsPublisherText: Bool) {
        self.showsPublisherText = showsPublisherText
    }

    /// The headline, the feed's description, "Read the full story at …".
    public static let excerpt = ReaderPolicy(showsPublisherText: false)
    /// The extracted text, its key points, kept for offline reading.
    public static let fullText = ReaderPolicy(showsPublisherText: true)
}

extension ReaderPolicy: DependencyKey {
    public static let liveValue = ReaderPolicy.excerpt
    public static let testValue = ReaderPolicy.fullText
}

public extension DependencyValues {
    var readerPolicy: ReaderPolicy {
        get { self[ReaderPolicy.self] }
        set { self[ReaderPolicy.self] = newValue }
    }
}
