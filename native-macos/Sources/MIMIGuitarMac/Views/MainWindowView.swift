import AppKit
import MIMICore
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("mimi.motion.preference") private var motionPreference = "system"
    @State private var isDropTargeted = false
    @State private var contentViewportHeight: CGFloat = 0
    @State private var navCoordinator = NavigationGestureCoordinator()
    @State private var showLaunchOverlay = LaunchOverlayGate.shouldPresent

    private var motionPolicy: MIMIMotionPolicy {
        .resolve(preference: motionPreference, reduceMotion: reduceMotion)
    }

    private func isPracticeRoute(_ route: NativeRoute) -> Bool {
        if case .practice = route { return true }
        return false
    }

    var body: some View {
        ZStack {
            // Keep the one audio host mounted at the window root behind background
            if let contentRoot = model.contentRoot, let store = model.personalStore {
                NativeAuditionHost(controller: model.auditionController, contentRoot: contentRoot, personalStore: store)
                    .frame(width: 320, height: 240)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            MIMIPalette.ground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                navigationChrome
                pageContainer
            }
        }
        .background {
            MainWindowBridge(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            AuditionStatusBar(controller: model.auditionController)
                .environmentObject(model)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: MIMIRadius.sheet)
                    .stroke(MIMIPalette.ink, lineWidth: 2)
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted, perform: receiveDroppedFiles)
        .onOpenURL(perform: handleOpenURL)
        .sheet(isPresented: $model.isCommandPalettePresented) {
            CommandPaletteView()
                .environmentObject(model)
                .frame(width: 736, height: 590)
        }
        .alert(model.alertTitle, isPresented: Binding(
            get: { model.isShowingAlert },
            set: { if !$0 { model.dismissAlert() } }
        )) {
            Button("好", role: .cancel) { model.dismissAlert() }
        } message: {
            Text(model.alertMessage)
        }
        .onAppear {
            if motionPolicy == .off {
                // Decorative motion is off for this launch: never show the overlay later in the session.
                showLaunchOverlay = false
                LaunchOverlayGate.hasPlayed = true
            }
            model.setRouteTransitionCaptureHandler { }
            navCoordinator.start(model: model)
        }
        .onDisappear {
            model.setRouteTransitionCaptureHandler(nil)
            navCoordinator.stop()
        }
        .onExitCommand { model.handleScoreFocusEscape() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MIMI.TogglePlayback"))) { _ in
            if !model.canToggleScoreFullscreen, model.auditionController.activeItem != nil {
                model.auditionController.toggleActive()
            }
        }
        .animation(motionPolicy.controlAnimation, value: isDropTargeted)
        .environment(\.mimiFooterNavigate) { route in model.navigate(route) }
        .tint(MIMIPalette.ink)
        .overlay {
            if showLaunchOverlay, motionPolicy != .off {
                LaunchOverlayView(motionPolicy: motionPolicy) {
                    showLaunchOverlay = false
                }
                .environmentObject(model)
            }
        }
    }

    private var pageContainer: some View {
        GeometryReader { viewport in
            ZStack {
                pageContent(for: model.route)
                    .id(model.route)
                    .transition(.opacity)
            }
            .frame(maxWidth: .infinity, minHeight: viewport.size.height, maxHeight: .infinity, alignment: .top)
            .environment(\.mimiViewportHeight, viewport.size.height)
            .onAppear {
                contentViewportHeight = viewport.size.height
            }
            .onChange(of: viewport.size.height) { newHeight in
                contentViewportHeight = newHeight
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(motionPolicy == .off ? nil : .easeInOut(duration: 0.10), value: model.route)
    }

    private var navigationChrome: some View {
        VStack(spacing: 0) {
            HStack {
                NativeNavigationBar()
                    .frame(maxWidth: 1240)
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) { Rectangle().fill(MIMIPalette.rule).frame(height: 1) }
            .opacity(model.isScoreFocused ? 0 : 1)
        }
        .frame(height: model.isScoreFocused ? 0 : nil, alignment: .top)
        .clipped()
        .allowsHitTesting(!model.isScoreFocused)
        .accessibilityHidden(model.isScoreFocused)
        .animation(motionPolicy.panelAnimation, value: model.isScoreFocused)
        .zIndex(5)
    }

    private func basePageTopPadding(for route: NativeRoute) -> CGFloat {
        switch route {
        case .catalog(_), .catalogQuery(_, _), .search(_, _): return 32
        case .practice, .library, .dataSettings: return 40
        case .articles, .article(_): return 32
        case .account(_): return 0
        default: return 24
        }
    }

    private func pageContentMaxWidth(for route: NativeRoute) -> CGFloat {
        switch route {
        case .library:
            return 1120
        case .dataSettings:
            return 960
        default:
            return 1240
        }
    }

    private var pageContentHorizontalPadding: CGFloat {
        return 24
    }

    @ViewBuilder
    private func pageContent(for route: NativeRoute) -> some View {
        switch route {
        case .home:
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    pageContentWithSiteFooter(for: route) { HomeView() }
                        .id("home-scroll-top")
                }
                    .scrollIndicators(.automatic)
                    .onReceive(NotificationCenter.default.publisher(for: .init("MIMI.ScrollToTop"))) { _ in
                        withAnimation(reduceMotion || motionPreference == "off" ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo("home-scroll-top", anchor: .top)
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .init("MIMI.ScrollToFooter"))) { _ in
                        withAnimation(reduceMotion || motionPreference == "off" ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo(MIMISiteFooter.anchor, anchor: .bottom)
                        }
                    }
            }
        case .catalog, .catalogQuery:
            ScrollView(.vertical) {
                pageContentWithSiteFooter(for: route) { CatalogListView() }
            }
                .scrollIndicators(.automatic)
        case .search(_, let domain):
            ScrollView(.vertical) {
                pageContentWithSiteFooter(for: route) {
                    Group {
                        if domain == .article { ArticleListView(isSearchResults: true) }
                        else { CatalogListView(isSearchResults: true) }
                    }
                }
            }
            .scrollIndicators(.automatic)
        case .score(let id):
            ScoreDetailView(explicitScoreID: id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .studio:
            studioWorkspacePane()
        case .studioClone(_):
            if let source = model.studioCloneSource, model.contentRoot != nil, model.personalStore != nil {
                studioWorkspacePane(cloneFrom: source)
            } else {
                studioRouteGate(
                    loadingMessage: "正在读取要改编的曲谱…",
                    missingMessage: "没有取得要改编的曲谱资料。",
                    backLabel: "返回工坊"
                )
            }
        case .studioScore(_):
            if let score = model.studioClonePersonalScore, model.contentRoot != nil, model.personalStore != nil {
                studioWorkspacePane(cloneFromScore: score)
            } else {
                studioRouteGate(
                    loadingMessage: "正在读取个人曲谱…",
                    missingMessage: "没有取得个人曲谱资料。",
                    backLabel: "返回工坊"
                )
            }
        case .studioProject(let projectID):
            if let project = model.studioProjectToOpen, model.contentRoot != nil, model.personalStore != nil {
                if project.id == projectID {
                    studioProjectPane(project)
                } else {
                    studioRouteGate(
                        loadingMessage: "正在读取所选工坊工程…",
                        missingMessage: "没有取得所选工坊工程资料。",
                        backLabel: "返回工坊"
                    )
                }
            } else {
                studioRouteGate(
                    loadingMessage: "正在读取所选工坊工程…",
                    missingMessage: "没有取得所选工坊工程资料。",
                    backLabel: "返回工坊"
                )
            }
        case .practice:
            GeometryReader { geometry in
                ScrollView {
                    pageContentWithSiteFooter(for: route) { PracticeView() }
                        .frame(minHeight: geometry.size.height, alignment: .top)
                }
                .scrollIndicators(.automatic)
                .scrollDisabled(model.isScoreFocused)
                .environment(\.mimiViewportHeight, geometry.size.height)
            }
        case .library:
            ScrollViewReader { proxy in
                ScrollView {
                    pageContentWithSiteFooter(for: route) {
                        PersonalLibraryView(onRequestScrollToSection: { target in
                            DispatchQueue.main.async {
                                withAnimation(reduceMotion || motionPreference == "off" ? nil : .easeInOut(duration: 0.22)) {
                                    proxy.scrollTo(target, anchor: .top)
                                }
                            }
                        })
                    }
                }
                .scrollIndicators(.automatic)
            }
        case .dataSettings:
            ScrollView { pageContentWithSiteFooter(for: route) { BackupSettingsView() } }.scrollIndicators(.automatic)
        case .articles:
            ArticlesPage { pageContentWithSiteFooter(for: route) { ArticleListView() } }
        case .article(let id):
            ScrollView { pageContentWithSiteFooter(for: route) { ArticleDetailView(articleID: id) } }.scrollIndicators(.automatic)
        case .publishArticle:
            ScrollView { pageContentWithSiteFooter(for: route) { PublishArticleView() } }.scrollIndicators(.automatic)
        case .account(let area):
            ScrollView { pageContentWithSiteFooter(for: route) { AccountView(area: area) } }.scrollIndicators(.automatic)
        case .login, .register, .authenticationReturn, .resetPassword:
            ScrollView { pageContentWithSiteFooter(for: route) { AccountAuthView() } }.scrollIndicators(.automatic)
        case .upload:
            ScrollView { pageContentWithSiteFooter(for: route) { PublicUploadDisabledView() } }.scrollIndicators(.automatic)
        case .document(let page):
            ScrollView { pageContentWithSiteFooter(for: route) { DocumentPageView(page: page) } }.scrollIndicators(.automatic)
        case .motion:
            ScrollView { pageContentWithSiteFooter(for: route) { MotionExperienceView() } }.scrollIndicators(.automatic)
        case .showcase:
            ScrollView { pageContentWithSiteFooter(for: route) { ShowcasePageView() } }.scrollIndicators(.automatic)
        }
    }

    private func pageContentWithSiteFooter<Content: View>(
        for route: NativeRoute,
        bottomPadding: CGFloat = 48,
        includeFooter: Bool = true,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            content()
                .padding(.horizontal, pageContentHorizontalPadding)
                .padding(.top, model.isScoreFocused && isPracticeRoute(route) ? 0 : basePageTopPadding(for: route))
                .padding(.bottom, bottomPadding)
                .frame(maxWidth: model.isScoreFocused && isPracticeRoute(route) ? .infinity : pageContentMaxWidth(for: route))
                .frame(maxWidth: .infinity, alignment: .top)
            if !model.isScoreFocused && includeFooter {
                Spacer(minLength: 32)
                MIMISiteFooter()
                    .id(MIMISiteFooter.anchor)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: contentViewportHeight > 0 ? contentViewportHeight : nil, alignment: .top)
        .background(
            RouteScrollPositionTracker(model: model, route: route)
                .frame(width: 0, height: 0),
            alignment: .topLeading
        )
    }

    @ViewBuilder
    private func studioWorkspacePane(cloneFrom: CatalogItem? = nil, cloneFromScore: PersonalScore? = nil) -> some View {
        if let contentRoot = model.contentRoot, let store = model.personalStore {
            NativeStudioPane(contentRoot: contentRoot, personalStore: store, onOpenPractice: { id in model.navigate(.practice(scoreID: id)) }, onPersonalDataChanged: model.personalDataDidChange, onStudioFileConsumed: { if let url = model.pendingStudioImportURL { model.consumeStudioImportURL(url) } }, cloneFrom: cloneFrom, cloneFromScore: cloneFromScore, importURL: model.pendingStudioImportURL)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.contentRoot == nil, model.bootstrapMessage == nil {
            VStack(spacing: 11) {
                ProgressView()
                Text("正在准备本地工坊资料…").font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.bootstrapMessage != nil {
            studioRouteGate(
                loadingMessage: "正在准备本地工坊资料…",
                missingMessage: "本地工坊资料尚未就绪。",
                backLabel: "返回工坊"
            )
        } else {
            WorkspaceUnavailableView(title: "工坊数据尚未就绪", message: model.bootstrapMessage ?? "正在准备本地工坊资料。")
        }
    }

    @ViewBuilder
    private func studioProjectPane(_ project: StudioProject) -> some View {
        if let contentRoot = model.contentRoot, let store = model.personalStore {
            NativeStudioPane(contentRoot: contentRoot, personalStore: store, onOpenPractice: { id in model.navigate(.practice(scoreID: id)) }, onPersonalDataChanged: model.personalDataDidChange, openProject: project)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            studioRouteGate(
                loadingMessage: "正在准备工坊资料…",
                missingMessage: "工坊本地资料尚未就绪。",
                backLabel: "返回工坊"
            )
        }
    }

    private func studioRouteGate(loadingMessage: String, missingMessage: String, backLabel: String) -> some View {
        Group {
            if model.studioLoadIsLoading || (model.contentRoot == nil && model.bootstrapMessage == nil) {
                VStack(spacing: 11) {
                    ProgressView()
                    Text(loadingMessage).font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.muted)
                }
            } else {
                let message = model.studioLoadMessage ?? model.bootstrapMessage ?? missingMessage
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 34)).foregroundStyle(MIMIPalette.soundingText)
                    Text("工坊内容无法载入").font(MIMITheme.displayFont(size: 24, weight: .semibold)).foregroundStyle(MIMIPalette.ink)
                    Text(message).font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.muted)
                        .multilineTextAlignment(.center).textSelection(.enabled).frame(maxWidth: 500)
                    HStack(spacing: 9) {
                        Button("重试") {
                            if model.bootstrapMessage != nil || model.contentRoot == nil { model.retryBootstrap() }
                            else { model.retryStudioRoute() }
                        }
                        .buttonStyle(PaperProminentButtonStyle())
                        Button(model.canNavigateBack ? "返回上一页" : backLabel) {
                            if model.canNavigateBack { model.navigateBack() }
                            else { model.navigate(.studio) }
                        }
                        .buttonStyle(PaperSecondaryButtonStyle())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handleOpenURL(_ url: URL) {
        if url.isFileURL {
            model.routeImportedFile(url)
        } else {
            model.openURL(url)
        }
    }

    private func receiveDroppedFiles(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            guard error == nil else { return }
            let url = (item as? URL) ?? (item as? NSURL).map { $0 as URL } ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            guard let url else { return }
            DispatchQueue.main.async { model.routeImportedFile(url) }
        }
        return true
    }
}

/// Scrolls to the score finder on request. The articles above it load asynchronously and push it
/// down, so a request made during loading is repeated once they are in place.
private struct ArticlesPage<Content: View>: View {
    @EnvironmentObject private var model: AppModel
    @ViewBuilder let content: () -> Content
    @State private var pendingScroll = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content() }
                .scrollIndicators(.automatic)
                .onReceive(NotificationCenter.default.publisher(for: .init("MIMI.ScrollToTheory"))) { _ in
                    pendingScroll = model.articleListIsLoading
                    proxy.scrollTo(ScoreFinderSection.anchor, anchor: .top)
                }
                .onChange(of: model.articleListIsLoading) { isLoading in
                    guard !isLoading, pendingScroll else { return }
                    pendingScroll = false
                    DispatchQueue.main.async { proxy.scrollTo(ScoreFinderSection.anchor, anchor: .top) }
                }
        }
    }
}

/// Passes the navigation content only what it shows, so typing in a search field or other model
/// changes do not rebuild the bar and its menu.
private struct NativeNavigationBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationBarContent(
            model: model,
            route: model.route,
            canNavigateBack: model.canNavigateBack,
            canNavigateForward: model.canNavigateForward,
            isSignedIn: model.remoteUser != nil
        )
        .equatable()
    }
}

private struct NavigationBarContent: View, Equatable {
    /// Not observed: used for actions only. Everything displayed is passed in below.
    let model: AppModel
    let route: NativeRoute
    let canNavigateBack: Bool
    let canNavigateForward: Bool
    let isSignedIn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("mimi.motion.preference") private var motionPreference = "system"
    @Namespace private var selection

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.route == rhs.route && lhs.canNavigateBack == rhs.canNavigateBack
            && lhs.canNavigateForward == rhs.canNavigateForward && lhs.isSignedIn == rhs.isSignedIn
    }

    private var motionPolicy: MIMIMotionPolicy {
        .resolve(preference: motionPreference, reduceMotion: reduceMotion)
    }

    private let links: [(String, NativeRoute)] = [
        ("曲库", .catalog(.all)),
        ("练习", .practice(scoreID: nil)),
        ("工坊", .studio),
        ("专栏", .articles),
        ("我的谱", .library),
    ]

    var body: some View {
        HStack(spacing: 20) {
            Button { open(.home, isCurrent: route == .home) } label: {
                HStack(spacing: 8) {
                    MIMILogoView(size: 26)
                    Text("MIMI Guitar")
                        .font(MIMITheme.displayFont(size: MIMITypeSize.subheading, weight: .bold))
                        .foregroundStyle(MIMIPalette.ink)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("首页（⌘0）")

            HStack(spacing: 2) {
                historyButton("chevron.left", label: "返回上一页", shortcut: "⌘[", isEnabled: canNavigateBack, action: { model.navigateBack() })
                historyButton("chevron.right", label: "前往下一页", shortcut: "⌘]", isEnabled: canNavigateForward, action: { model.navigateForward() })
            }

            Spacer(minLength: 12)

            HStack(spacing: 26) {
                ForEach(links, id: \.0) { title, target in link(title, target) }
            }

            Spacer(minLength: 12)

            Button { model.presentCommandPalette() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text("搜索")
                    Text("⌘K").foregroundStyle(MIMIPalette.muted)
                }
                .font(.system(size: MIMITypeSize.body))
                .foregroundStyle(MIMIPalette.ink)
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("k", modifiers: .command)
            .help("搜索曲谱、歌手和文章（⌘K）")

            Menu {
                Button("上传曲谱") { model.navigate(.upload) }
                Button("数据与备份") { model.navigate(.dataSettings) }
                Section("账号") {
                    ForEach(AccountArea.allCases) { area in
                        Button(area.title) { model.navigate(.account(area)) }
                    }
                    if isSignedIn {
                        Button("退出登录") { model.logout() }
                    } else {
                        Button("登录") { model.navigate(.login) }
                        Button("注册") { model.navigate(.register) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15))
                    .foregroundStyle(MIMIPalette.ink)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("上传、备份与账号")
            .accessibilityLabel("更多")
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .frame(height: 48)
        .animation(motionPolicy.navigationAnimation, value: route)
    }

    @MainActor private func open(_ target: NativeRoute, isCurrent: Bool) {
        if isCurrent {
            NotificationCenter.default.post(name: Notification.Name("MIMI.ScrollToTop"), object: nil)
        } else {
            model.navigate(target)
        }
    }

    private func historyButton(_ symbol: String, label: String, shortcut: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MIMIPalette.ink.opacity(isEnabled ? 1 : 0.3))
                .frame(width: 26, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help("\(label)（\(shortcut)）")
        .accessibilityLabel(label)
    }

    @MainActor private func link(_ title: String, _ target: NativeRoute) -> some View {
        let isCurrent = isActive(target)
        return Button { open(target, isCurrent: route == target) } label: {
            Text(title)
                .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(MIMIPalette.ink)
                .frame(minHeight: 48)
                .overlay(alignment: .bottom) {
                    if isCurrent {
                        // A short length of wound string marks the current page.
                        let mark = Rectangle().fill(MIMIPalette.wound).frame(height: 3).padding(.bottom, 7)
                        if motionPolicy.allowsSpatialMotion {
                            mark.matchedGeometryEffect(id: "current", in: selection)
                        } else {
                            mark
                        }
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func isActive(_ target: NativeRoute) -> Bool {
        switch (route, target) {
        case (.catalog, .catalog), (.catalogQuery, .catalog), (.score, .catalog): return true
        case (.search(_, let domain), .catalog): return domain != .article
        case (.search(_, let domain), .articles): return domain == .article
        case (.practice, .practice): return true
        case (.library, .library), (.dataSettings, .library): return true
        case (.articles, .articles), (.article, .articles), (.publishArticle, .articles): return true
        case (.studio, .studio), (.studioClone, .studio), (.studioScore, .studio), (.studioProject, .studio): return true
        default: return false
        }
    }
}

private struct AuditionStatusBar: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("mimi.motion.preference") private var motionPreference = "system"
    let controller: NativeAuditionController
    @StateObject private var auditionState: AuditionItemViewState

    private var playback: AuditionPlaybackSnapshot { auditionState.snapshot }
    private var clock: AuditionPlaybackClock { auditionState.clock }
    private var motionPolicy: MIMIMotionPolicy {
        .resolve(preference: motionPreference, reduceMotion: reduceMotion)
    }
    private var shouldShow: Bool {
        guard playback.isActive, controller.activeItem != nil, !model.isScoreFocused else { return false }
        switch model.route {
        case .score, .practice, .studio, .studioClone, .studioScore, .studioProject:
            return false
        default:
            return true
        }
    }

    init(controller: NativeAuditionController) {
        self.controller = controller
        _auditionState = StateObject(wrappedValue: controller.viewState(tracksClock: true))
    }

    private func formatMilliseconds(_ ms: Double) -> String {
        guard ms.isFinite, ms > 0 else { return "0:00" }
        let totalSeconds = max(0, Int((ms / 1000.0).rounded()))
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    var body: some View {
        Group {
            if shouldShow, let item = controller.activeItem {
                HStack(spacing: 14) {
                    Button { controller.toggle(item: item) } label: {
                        Group {
                            if playback.isLoading {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(playback.isPlaying ? MIMIPalette.soundingText : MIMIPalette.ink)
                            }
                        }
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(playback.isPlaying ? "暂停试听" : "继续试听")
                    .accessibilityLabel(playback.isPlaying ? "暂停试听" : "继续试听")

                    Button {
                        model.navigate(.score(id: item.id))
                        model.openCatalogItem(item)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(playback.activeItemTitle)
                                .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                                .foregroundStyle(MIMIPalette.ink)
                            Text(playback.activeItemArtist)
                                .font(.system(size: MIMITypeSize.body))
                                .foregroundStyle(MIMIPalette.muted)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: 260, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("打开曲谱")

                    Text(formatMilliseconds(clock.currentTime))
                        .frame(minWidth: 34, alignment: .trailing)
                    StringSeekBar(
                        progress: clock.endTime > 0 ? min(1, max(0, clock.currentTime / clock.endTime)) : 0,
                        isPlaying: playback.isPlaying,
                        isEnabled: playback.canPlay && clock.endTime > 0,
                        allowsMotion: motionPolicy.allowsSpatialMotion,
                        onSeek: { controller.seek(toRatio: $0) }
                    )
                    Text(formatMilliseconds(clock.endTime))
                        .frame(minWidth: 34, alignment: .leading)
                    Text("♩ \(Int(controller.tempo))")
                        .help("当前速度（每分钟拍数）")

                    Button { controller.pause() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("停止试听")
                    .accessibilityLabel("停止试听")
                }
                .font(.system(size: MIMITypeSize.body).monospacedDigit())
                .foregroundStyle(MIMIPalette.muted)
                .padding(.horizontal, 24)
                .frame(maxWidth: 1240)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background(MIMIPalette.surface)
                .overlay(alignment: .top) { Rectangle().fill(MIMIPalette.rule).frame(height: 1) }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: shouldShow ? 56 : 0, alignment: .bottom)
        .opacity(shouldShow ? 1 : 0)
        .animation(motionPolicy.allowsSpatialMotion ? motionPolicy.panelAnimation : nil, value: shouldShow)
        .allowsHitTesting(shouldShow)
        .accessibilityHidden(!shouldShow)
    }
}

struct WorkspaceUnavailableView: View {
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "externaldrive.badge.exclamationmark").font(.system(size: 34)).foregroundStyle(MIMIPalette.wound)
            Text(title).font(MIMITheme.displayFont(size: 24, weight: .semibold)).foregroundStyle(MIMIPalette.ink)
            Text(message).font(MIMITheme.bodyFont(size: 15)).foregroundStyle(MIMIPalette.muted).multilineTextAlignment(.center)
            Button("重试") { NotificationCenter.default.post(name: .init("MIMI.RetryBootstrap"), object: nil) }
                .buttonStyle(PaperProminentButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .mimiCard()
    }
}

@MainActor
private final class NavigationGestureCoordinator {
    private var accumulatedDeltaX: CGFloat = 0
    private var accumulatedDeltaY: CGFloat = 0
    private var lastSwipeUptime: TimeInterval = 0
    private var monitor: Any?

    func start(model: AppModel) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .otherMouseUp]) { [weak self, weak model] event in
            guard let self, let model else { return event }

            if event.type == .otherMouseUp {
                if event.buttonNumber == 3 && model.canNavigateBack {
                    DispatchQueue.main.async { model.navigateBack() }
                    return nil
                } else if event.buttonNumber == 4 && model.canNavigateForward {
                    DispatchQueue.main.async { model.navigateForward() }
                    return nil
                }
                return event
            }

            if event.type == .scrollWheel && event.hasPreciseScrollingDeltas {
                let now = ProcessInfo.processInfo.systemUptime
                if now - self.lastSwipeUptime < 0.45 { return event }

                switch event.phase {
                case .began:
                    self.accumulatedDeltaX = 0
                    self.accumulatedDeltaY = 0
                case .changed:
                    self.accumulatedDeltaX += event.scrollingDeltaX
                    self.accumulatedDeltaY += event.scrollingDeltaY

                    let absX = abs(self.accumulatedDeltaX)
                    let absY = abs(self.accumulatedDeltaY)
                    let threshold: CGFloat = 65

                    if absX > threshold && absX > absY * 1.8 {
                        if self.accumulatedDeltaX > 0 && model.canNavigateBack {
                            self.lastSwipeUptime = now
                            self.accumulatedDeltaX = 0
                            self.accumulatedDeltaY = 0
                            DispatchQueue.main.async { model.navigateBack() }
                        } else if self.accumulatedDeltaX < 0 && model.canNavigateForward {
                            self.lastSwipeUptime = now
                            self.accumulatedDeltaX = 0
                            self.accumulatedDeltaY = 0
                            DispatchQueue.main.async { model.navigateForward() }
                        }
                    }
                case .ended, .cancelled:
                    self.accumulatedDeltaX = 0
                    self.accumulatedDeltaY = 0
                default:
                    break
                }
            }

            return event
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
