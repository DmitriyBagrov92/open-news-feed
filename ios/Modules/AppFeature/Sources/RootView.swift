import ArticleKit
import BattleFeature
import CoreModels
import Dependencies
import DesignSystem
import FeedFeature
import Intelligence
import Networking
import Observation
import Persistence
import SettingsFeature
import StoryFeature
import SwiftUI
import YourFeedFeature

/// Where the app is. One `TabView` adapts to both size classes: a floating tab bar with a search
/// island on iPhone, a sidebar (with the categories) on iPad and wide windows.
public enum AppTab: Hashable, Sendable {
    case today, yourFeed, battle, saved, search
    case category(NewsCategory)

    /// Persisted main tabs (category tabs fold into Today).
    var storageKey: String? {
        switch self {
        case .today: "today"
        case .yourFeed: "yourFeed"
        case .battle: "battle"
        case .saved: "saved"
        case .search, .category: nil
        }
    }

    init?(storageKey: String?) {
        switch storageKey {
        case "today": self = .today
        case "yourFeed": self = .yourFeed
        case "battle": self = .battle
        case "saved": self = .saved
        default: return nil
        }
    }
}

@MainActor
@Observable
public final class AppRouter {
    public var tab: AppTab
    /// Compact width: the story pushed on each tab's stack.
    public var paths: [AppTab: [StoryRoute]] = [:]
    /// Regular width: the story in the pane beside each tab's feed.
    public var panes: [AppTab: StoryRoute] = [:]
    /// Panes the system reports as hidden (see `paneChanged`).
    @ObservationIgnored private var closing: [AppTab: Task<Void, Never>] = [:]
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored @Dependency(\.continuousClock) private var clock

    public init(tab: AppTab = .today) {
        self.tab = tab
    }

    public func open(_ route: StoryRoute, on tab: AppTab, regular: Bool) {
        closing.removeValue(forKey: tab)?.cancel()
        if regular {
            paths[tab] = nil
            panes[tab] = route
        } else {
            paths[tab] = [route]
        }
    }

    /// The reader paged to another story: folding or rotating reopens that one, not the first.
    public func paged(to articleID: String, on tab: AppTab) {
        if let route = panes[tab] { panes[tab] = route.moved(to: articleID) }
        if let route = paths[tab]?.last { paths[tab] = [route.moved(to: articleID)] }
    }

    /// The system hid the pane, or shows it again. The reader closes a story with its ✕; the system
    /// hides the pane while an iPhone Duo unfolds (and shows it at once) and a moment before a window is
    /// known to be too narrow for it (`adapt` then pushes the story). Only a pane that stays hidden closes.
    public func paneChanged(isShown: Bool, on tab: AppTab) {
        closing.removeValue(forKey: tab)?.cancel()
        guard !isShown, panes[tab] != nil else { return }
        closing[tab] = Task { [weak self, clock] in
            guard (try? await clock.sleep(for: .seconds(3))) != nil, !Task.isCancelled else { return }
            self?.panes[tab] = nil
        }
    }

    /// The window became wide enough for a pane, or too narrow: the story moves once the window has
    /// settled. While an iPhone Duo switches displays the system hides a new pane for good, and lays a
    /// newly pushed story out for the display that is going away.
    public func windowChanged(isWide: Bool) {
        closing.values.forEach { $0.cancel() }
        closing = [:]
        settling?.cancel()
        settling = Task { [weak self, clock] in
            guard (try? await clock.sleep(for: .milliseconds(700))) != nil, !Task.isCancelled else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = !isWide
            withTransaction(transaction) { self?.adapt(regular: isWide) }
        }
    }

    /// The window changed size class: the pane becomes a pushed story, and back.
    public func adapt(regular: Bool) {
        closing.values.forEach { $0.cancel() }
        closing = [:]
        if regular {
            for (tab, path) in paths {
                if let route = path.last { panes[tab] = route }
            }
            paths = [:]
        } else {
            for (tab, route) in panes { paths[tab] = [route] }
            panes = [:]
        }
    }
}

/// "Now" for every dateline, ticking every 30 s (web `refreshTimes`); pinned in UI tests.
@MainActor
@Observable
public final class AppClock {
    public private(set) var now: Int64
    @ObservationIgnored @Dependency(\.date) private var date
    @ObservationIgnored @Dependency(\.continuousClock) private var clock

    public init() {
        @Dependency(\.date) var date
        now = Int64(date.now.timeIntervalSince1970 * 1000)
    }

    public func run() async {
        while !Task.isCancelled {
            try? await clock.sleep(for: .seconds(30))
            now = Int64(date.now.timeIntervalSince1970 * 1000)
        }
    }
}

/// The app-wide objects, created once and shared through the environment.
@MainActor
final class AppModel {
    let preferences = PreferencesStore()
    let library = LibraryModel()
    let toasts = ToastCenter()
    let sources = SourcesModel()
    let connectivity = ConnectivityModel()
    let clock = AppClock()
    let forecast = ForecastStore()
    let states: ArticleStateStore
    let today: FeedStore
    let search: FeedStore
    let categories: [NewsCategory: FeedStore]
    let yourFeed: YourFeedStore
    let battle: BattleStore

    init() {
        states = ArticleStateStore(library: library, preferences: preferences, toasts: toasts)
        let initial = NewsCategory(rawValue: preferences.value.category) ?? .all
        today = FeedStore(category: initial, preferences: preferences, sources: sources, states: states, toasts: toasts)
        search = FeedStore(search: true, preferences: preferences, sources: sources, states: states, toasts: toasts)
        let (preferences, sources, states, toasts) = (preferences, sources, states, toasts)
        categories = Dictionary(NewsCategory.feed.map {
            ($0, FeedStore(category: $0, locked: true, preferences: preferences, sources: sources, states: states, toasts: toasts))
        }, uniquingKeysWith: { first, _ in first })
        yourFeed = YourFeedStore(preferences: preferences, library: library, sources: sources, states: states, toasts: toasts)
        battle = BattleStore(preferences: preferences, states: states)
    }

    var feeds: [FeedStore] { [today, search] + Array(categories.values) }
}

public struct RootView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.hasVerticalBars) private var hasVerticalBars
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Dependency(\.featureGuard) private var features
    @State private var model = AppModel()
    @State private var router: AppRouter
    /// The feed whose Ahead sheet is open.
    @State private var forecastFeed: FeedStore?
    @State private var showsSettings = false
    @State private var hasRoomForPane = true
    private let initialStoryID: String?
    private let opensAhead: Bool
    private let opensSettings: Bool
    /// UI tests pin the appearance; otherwise the reader's theme applies.
    private let appearance: ColorScheme?

    /// - Parameter initialRoute: UI tests / screenshots (`LaunchContract.Env.initialRoute`):
    ///   `today`, `yourFeed`, `battle`, `saved`, `search`, `settings`, `story/<articleID>` (a Today
    ///   story, opened once it loads) or `ahead` (Today's forecast, once the feed is in).
    /// - Parameter appearance: a pinned appearance (UI tests); otherwise the reader's theme.
    public init(initialRoute: String? = nil, appearance: ColorScheme? = nil) {
        self.appearance = appearance
        let parts = (initialRoute ?? "").split(separator: "/", maxSplits: 1).map(String.init)
        let tab: AppTab = switch parts.first {
        case "yourFeed": .yourFeed
        case "settings": .today
        case "battle": .battle
        case "saved": .saved
        case "search": .search
        default: .today
        }
        _router = State(initialValue: AppRouter(tab: tab))
        initialStoryID = parts.first == "story" && parts.count == 2 ? parts[1] : nil
        opensAhead = parts.first == "ahead"
        opensSettings = parts.first == "settings"
    }

    public var body: some View {
        let model = model
        let preferences = model.preferences
        tabs
            .sheet(isPresented: Binding(get: { forecastFeed != nil }, set: { if !$0 { forecastFeed = nil } })) {
                if let feed = forecastFeed {
                    ForecastSheet(store: model.forecast, feed: feed, isRegular: horizontalSizeClass == .regular) { article in
                        // the REAL story the forecast builds on, where stories open on this tab
                        router.open(StoryRoute(article: article, context: feed.storyList), on: router.tab,
                                    regular: opensStoriesInPane)
                    }
                }
            }
            .sheet(isPresented: $showsSettings) {
                SettingsView(forecastAvailable: model.forecast.isSupported)
            }
            .modifier(TimeAccessory(
                // the chip belongs to the feed: not over a pushed story's dock, nor for the moment in which a
                // folding iPhone Duo turns the pane into one (its glass would stay behind)
                isEnabled: router.tab == .today && horizontalSizeClass != .regular && (router.paths[.today] ?? []).isEmpty
                    && router.panes[.today] == nil,
                store: model.today
            ))
            .overlay(alignment: .bottom) {
                ToastOverlay().padding(.bottom, horizontalSizeClass == .regular || hasVerticalBars ? 32 : 104)
            }
            .environment(model.preferences)
            .environment(model.library)
            .environment(model.toasts)
            .environment(model.sources)
            .environment(model.connectivity)
            .environment(model.states)
            .environment(\.clockNow, model.clock.now)
            .environment(\.opensStoriesInPane, opensStoriesInPane)
            .environment(\.provenanceRegistry, model.sources.registry)
            .environment(\.cardSizing, CardSizing(level: preferences.value.gridSize))
            .environment(\.cardActions, cardActions)
            .task { await model.clock.run() }
            .task { await model.connectivity.run() }
            .task { await model.sources.load() }
            .task {
                await model.library.load()
                model.states.syncSaved()
            }
            .task { await openInitialStory() }
            .task {
                // a story pane's column restored by UIKit without its story (see OrphanedInspector) — the
                // restore can land after the first look (1 launch in 12 with the iOS 27 SDK): look 3 times
                for pause in [250, 500, 1000] {
                    try? await Task.sleep(for: .milliseconds(pause))
                    guard horizontalSizeClass == .regular, router.panes.isEmpty else { return }
                    if await OrphanedInspector.repair(stillClosed: { router.panes.isEmpty }) > 0 { return }
                }
            }
            .task { await openInitialForecast() }
            .task { if opensSettings { showsSettings = true } }
            .preferredColorScheme(appearance ?? preferences.value.theme.colorScheme)
            .onAppear {
                guard initialStoryID == nil else { return }
                if let saved = AppTab(storageKey: preferences.value.lastTab), router.tab == .today { router.tab = saved }
            }
            .onChange(of: router.tab) { _, tab in
                if let key = tab.storageKey { model.preferences.value.lastTab = key }
            }
            .onChange(of: model.today.category) { _, category in
                model.preferences.value.category = category.rawValue
            }
            .onChange(of: preferences.value.targetLang) { _, _ in
                model.states.languageChanged()
                model.forecast.languageChanged()
                model.battle.languageChanged()
                // the language decides the `lang` parameter when it has native feeds (web setLanguage);
                // a reload re-runs the brief, otherwise the brief alone follows the language
                if !model.sources.nativeLanguages.isEmpty {
                    model.feeds.forEach { $0.invalidate() }
                    model.yourFeed.invalidate()
                } else {
                    model.feeds.forEach { $0.languageChanged() }
                }
            }
            .onChange(of: preferences.value.autoTranslate) { _, _ in
                model.states.autoTranslateChanged()
                model.battle.languageChanged()
            }
            .onChange(of: preferences.value.hiddenSources) { _, _ in
                model.feeds.forEach { $0.invalidate() }
                model.yourFeed.invalidate()
                model.battle.invalidate()
            }
            .onChange(of: model.sources.nativeLanguages) { _, _ in
                // native feeds for the chosen language became known: the `lang` parameter changes
                if preferences.value.targetLang != "en" {
                    model.feeds.forEach { $0.invalidate() }
                    model.yourFeed.invalidate()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                // a model or translator run the system suspends in the background is no crash
                features.setForeground(phase != .background)
                // Apple Intelligence may have been switched on in Settings meanwhile
                if phase == .active { model.forecast.refreshAvailability() }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { hasRoomForPane = $0 }
            .onChange(of: opensStoriesInPane) { _, pane in router.windowChanged(isWide: pane) }
            .onChange(of: showsCategoryTabs) { _, shown in
                // a category tab only exists in the sidebar: fold it into Today when the window goes compact
                if !shown, case .category(let category) = router.tab {
                    model.today.select(category)
                    router.tab = .today
                }
            }
    }

    /// An iPhone Duo held tall (and a narrow iPad window) is regular but too narrow for feed and pane:
    /// the system then drops the pane, and the open story with it.
    private var opensStoriesInPane: Bool { horizontalSizeClass == .regular && hasRoomForPane }

    /// The sidebar lists the categories; an iPhone Duo's column of tabs has no room for them (they
    /// push Search and the rest into "More") and keeps Today's chips.
    private var showsCategoryTabs: Bool { horizontalSizeClass == .regular && !hasVerticalBars }

    private var tabs: some View {
        TabView(selection: $router.tab) {
            Tab(L10n.t("nav.today"), systemImage: "newspaper", value: AppTab.today) {
                StoryStack(.today, router: router) { TodayView(store: model.today).toolbar { toolbar(model.today) } }
            }

            Tab(L10n.t("cat.saved"), systemImage: "person.crop.circle", value: AppTab.yourFeed) {
                StoryStack(.yourFeed, router: router) { YourFeedView(store: model.yourFeed).toolbar { toolbar(nil) } }
            }

            Tab(L10n.t("nav.battle"), systemImage: "bubbles.and.sparkles", value: AppTab.battle) {
                StoryStack(.battle, router: router) { BattleView(store: model.battle).toolbar { toolbar(nil) } }
            }

            Tab(L10n.t("nav.saved"), systemImage: "bookmark", value: AppTab.saved) {
                StoryStack(.saved, router: router) { SavedView().toolbar { toolbar(nil) } }
            }

            if showsCategoryTabs {
                TabSection(L10n.t("ios.sidebar.categories")) {
                    ForEach(NewsCategory.feed) { category in
                        Tab(category.label, systemImage: category.symbol, value: AppTab.category(category)) {
                            StoryStack(.category(category), router: router) {
                                if let store = model.categories[category] {
                                    TodayView(store: store).toolbar { toolbar(store) }
                                }
                            }
                        }
                    }
                }
                .defaultVisibility(.hidden, for: .tabBar)
            }

            Tab(value: AppTab.search, role: .search) {
                StoryStack(.search, router: router) { SearchView(store: model.search) }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
    }

    private func openInitialForecast() async {
        guard opensAhead else { return }
        for _ in 0..<200 where model.today.phase != .loaded {
            try? await Task.sleep(for: .milliseconds(100))
        }
        model.forecast.open(model.today)
        forecastFeed = model.today
    }

    private func openInitialStory() async {
        guard let id = initialStoryID else { return }
        for _ in 0..<200 {
            let articles = model.today.items.map(\.article)
            if let article = articles.first(where: { $0.id == id }) {
                router.open(StoryRoute(article: article, context: articles), on: .today, regular: opensStoriesInPane)
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// The original article opens in the in-app browser (stories open through `openStory`).
    private var cardActions: CardActions {
        var actions = CardActions(id: "app")
        let open = openURL
        actions.openOriginal = { article in open(article.url, prefersInApp: true) }
        return actions
    }

    /// ✦ Ahead (feeds only, where Apple Intelligence exists and the reader has not switched it
    /// off), then the language and Settings.
    @ToolbarContentBuilder
    private func toolbar(_ feed: FeedStore?) -> some ToolbarContent {
        if let feed, model.forecast.isSupported, model.preferences.value.forecast {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.forecast.open(feed)
                    forecastFeed = feed
                } label: {
                    Image(systemName: "sparkles")
                }
                .tint(Tokens.Palette.ai)
                .accessibilityLabel(L10n.t("ios.ahead.open"))
                .accessibilityIdentifier("forecast-open")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            LanguageMenu()
            Button {
                showsSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel(L10n.t("settings.open"))
            .accessibilityIdentifier("settings-open")
        }
    }
}

/// The globe: THE language (translation target, AI output) and auto-translate (web popover,
/// index.html:146-162, `setLanguage` app.js:915-938).
struct LanguageMenu: View {
    @EnvironmentStore private var preferences: PreferencesStore

    var body: some View {
        @Bindable var preferences = preferences
        Menu {
            Picker(L10n.t("lang.target"), selection: Binding(
                get: { preferences.value.targetLang },
                set: { next in
                    guard next != preferences.value.targetLang else { return }
                    preferences.value.targetLang = next
                    // picking a language counts as asking for translation (web)
                    if next != "en" { preferences.value.autoTranslate = true }
                }
            )) {
                ForEach(Language.all) { language in
                    Text(language.name).tag(language.code)
                }
            }
            Toggle(L10n.t("lang.auto"), isOn: $preferences.value.autoTranslate)
        } label: {
            Image(systemName: "globe")
        }
        .accessibilityLabel(L10n.t("lang.title"))
        .accessibilityIdentifier("language-menu")
    }
}

/// The time chip in the tab bar's bottom accessory (iOS 26.1+ can switch it off per tab).
struct TimeAccessory: ViewModifier {
    let isEnabled: Bool
    let store: FeedStore

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: isEnabled) { TimeChip(store: store) }
        } else {
            content
        }
    }
}

/// Temporary stand-in for tabs built in later phases.
struct Placeholder: View {
    let title: String
    let symbol: String
    let text: String

    var body: some View {
        ContentUnavailableView(L10n.t("ios.soon.title"), systemImage: symbol, description: Text(text))
            .navigationTitle(title)
            .background { AmbientBackground(hues: AmbientPalette.defaults) }
    }
}

extension Preferences.Theme {
    /// Auto follows the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .auto: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
