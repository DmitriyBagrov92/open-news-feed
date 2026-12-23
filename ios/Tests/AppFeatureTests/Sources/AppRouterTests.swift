import AppFeature
import ArticleKit
import Clocks
import CoreModels
import Dependencies
import Foundation
import Testing

@MainActor
@Suite("Story navigation")
struct AppRouterTests {
    private func article(_ id: String) -> Article {
        Article(id: id, title: "Story \(id)", description: "", url: URL(string: "https://example.com/\(id)")!, image: nil,
                source: ArticleSource(id: "bbc-world", name: "BBC World", provenance: .unknown), category: "world",
                publishedAt: Timestamp(milliseconds: 0))
    }

    @Test("a story is pushed on compact width and shown in the pane on regular width")
    func open() {
        let router = AppRouter()
        let a = article("a")
        router.open(StoryRoute(article: a, context: [a]), on: .today, regular: false)
        #expect(router.paths[.today]?.map(\.articleID) == ["a"])
        #expect(router.panes.isEmpty)
        let b = article("b")
        router.open(StoryRoute(article: b, context: [a, b]), on: .saved, regular: true)
        #expect(router.panes[.saved]?.articleID == "b")
        #expect(router.paths[.saved] == nil)
    }

    @Test("the pane and the pushed story follow the window across size classes")
    func adapt() {
        let router = AppRouter()
        let a = article("a")
        let route = StoryRoute(article: a, context: [a])
        router.open(route, on: .today, regular: true)
        router.adapt(regular: false)
        #expect(router.panes.isEmpty)
        #expect(router.paths[.today] == [route])
        router.adapt(regular: true)
        #expect(router.paths.isEmpty)
        #expect(router.panes[.today] == route)
    }

    @Test("folding and unfolding keep the story the reader paged to")
    func paged() {
        let router = AppRouter()
        let list = ["a", "b", "c"].map { article($0) }
        router.open(StoryRoute(article: list[0], context: list), on: .today, regular: false)
        let opened = router.paths[.today]
        router.paged(to: "c", on: .today)
        #expect(router.paths[.today] == opened, "the same opening: nothing is pushed again")
        router.adapt(regular: true)
        #expect(router.panes[.today]?.articleID == "c")
        router.paged(to: "b", on: .today)
        router.paged(to: "unknown", on: .today)
        router.adapt(regular: false)
        #expect(router.paths[.today]?.map(\.articleID) == ["b"])
    }

    @Test("a pane the system hides for a moment keeps its story; one that stays hidden closes")
    func hiddenPane() async {
        let clock = TestClock()
        let router = withDependencies { $0.continuousClock = clock } operation: { AppRouter() }
        let a = article("a")
        router.open(StoryRoute(article: a, context: [a]), on: .today, regular: true)

        router.paneChanged(isShown: false, on: .today)
        router.paneChanged(isShown: true, on: .today)
        await clock.advance(by: .seconds(5))
        #expect(router.panes[.today]?.articleID == "a", "an iPhone Duo unfolding")

        router.paneChanged(isShown: false, on: .today)
        router.adapt(regular: false)
        await clock.advance(by: .seconds(5))
        #expect(router.paths[.today]?.map(\.articleID) == ["a"], "a narrowed window pushes it")

        router.adapt(regular: true)
        router.paneChanged(isShown: false, on: .today)
        await clock.advance(by: .seconds(5))
        #expect(router.panes[.today] == nil)
    }

    @Test("the story moves between pane and stack once the window has settled")
    func settling() async {
        let clock = TestClock()
        let router = withDependencies { $0.continuousClock = clock } operation: { AppRouter() }
        let a = article("a")
        router.open(StoryRoute(article: a, context: [a]), on: .today, regular: false)

        router.windowChanged(isWide: true)
        await clock.advance(by: .milliseconds(300))
        #expect(router.panes[.today] == nil)
        router.windowChanged(isWide: false)
        await clock.advance(by: .seconds(2))
        #expect(router.paths[.today]?.map(\.articleID) == ["a"], "folded again before it settled")

        router.windowChanged(isWide: true)
        await clock.advance(by: .seconds(1))
        #expect(router.panes[.today]?.articleID == "a")
        #expect(router.paths[.today] == nil)

        router.windowChanged(isWide: false)
        #expect(router.panes[.today]?.articleID == "a")
        await clock.advance(by: .seconds(1))
        #expect(router.paths[.today]?.map(\.articleID) == ["a"])
    }

    @Test("a route falls back to the story alone when the context lacks it")
    func route() {
        let a = article("a")
        let b = article("b")
        let route = StoryRoute(article: a, context: [b])
        #expect(route.context.map(\.id) == ["a"])
        #expect(route.article?.id == "a")
        #expect(StoryRoute(article: a, context: [a, b]) != StoryRoute(article: a, context: [a, b]), "every opening is its own route")
    }
}
