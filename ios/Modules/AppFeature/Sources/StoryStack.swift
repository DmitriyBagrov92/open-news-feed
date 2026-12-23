import ArticleKit
import CoreModels
import DesignSystem
import StoryFeature
import SwiftUI

/// One tab's navigation. On compact width a story is pushed, zooming out of its card; on regular
/// width it opens in the pane beside the feed (web: a full-screen layer on phones, a pane from
/// 860 px). Everything inside gets the `openStory` action.
struct StoryStack<Root: View>: View {
    let tab: AppTab
    let router: AppRouter
    let root: Root
    @Namespace private var zoom
    @Environment(\.opensStoriesInPane) private var opensStoriesInPane
    /// iPhone Duo: the pane's width (without the bars beside it) that puts its edge on the fold.
    @State private var paneWidthAtFold: CGFloat?

    init(_ tab: AppTab, router: AppRouter, @ViewBuilder root: () -> Root) {
        self.tab = tab
        self.router = router
        self.root = root()
    }

    var body: some View {
        let (tab, router) = (tab, router)
        let regular = opensStoriesInPane
        NavigationStack(path: Binding(get: { router.paths[tab] ?? [] }, set: { router.paths[tab] = $0 })) {
            root
                // iPadOS 27 leaves the inspector split's content column "not appeared" (InspectorAppearance)
                .background {
                    if #available(iOS 27.0, *), regular { InspectorAppearanceProbe().frame(width: 0, height: 0) }
                }
                .navigationDestination(for: StoryRoute.self) { route in
                    StoryPager(route: route, presentation: .push) { router.paged(to: $0, on: tab) }
                        .navigationTransition(.zoom(sourceID: route.articleID, in: zoom))
                }
        }
        .environment(\.storyZoomNamespace, regular ? nil : zoom)
        .environment(\.openStory, OpenStoryAction(id: [AnyHashable(tab), AnyHashable(regular)]) { article, context in
            router.open(StoryRoute(article: article, context: context), on: tab, regular: regular)
        })
        .inspector(isPresented: Binding(
            get: { regular && router.panes[tab] != nil },
            set: { if regular { router.paneChanged(isShown: $0, on: tab) } }
        )) {
            if let route = router.panes[tab] {
                NavigationStack {
                    StoryPager(route: route, presentation: .pane(close: { router.panes[tab] = nil })) { router.paged(to: $0, on: tab) }
                }
                .id(route.id)
                .inspectorColumnWidth(min: paneWidthAtFold ?? 360, ideal: paneWidthAtFold ?? 460, max: paneWidthAtFold ?? 640)
            }
        }
        .onGeometryChange(for: CGFloat?.self) { proxy in
            proxy.verticalFold.map { proxy.size.width - $0.middle }
        } action: { width in
            paneWidthAtFold = width
        }
    }
}
