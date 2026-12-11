import SwiftUI

private struct MangaScrollTopOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// 漫画 home: source switch, category chips, cover grid, search, 继续阅读 / 收藏.
struct MangaHomeView: View {
    var embedded = false
    @State private var source: MangaSourceID? = nil
    @State private var category: MangaCategory?
    @State private var items: [MangaItem] = []
    @State private var page = 1
    @State private var hasMore = true
    @State private var loading = false
    @State private var error: String?
    @State private var query = ""
    @State private var searching: String?
    /// Refreshed on plugin / gate changes; walking every comic plugin used to happen several times per body.
    @State private var sources: [MangaSourceID] = []
    @State private var showBackToTop = false
    @StateObject private var metadataPageTranslation: NovelMetadataTranslationPageModel = NovelMetadataTranslationPageModel()
    @Environment(\.layoutMetrics) private var layout

    private var activeProvider: MangaProvider? { MangaFixtures.provider ?? source?.provider }
    /// Enabled comic plugins only; adult ones only behind the 成人漫画 switch.
    private static func visibleSources() -> [MangaSourceID] {
        MangaSourceID.allCases.filter { !$0.isAdult || SourceGate.shared.showAdultManga }
    }

    var body: some View {
        let list = ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Color.clear.frame(height: 1)
                        .background(GeometryReader { geo in
                            Color.clear.preference(key: MangaScrollTopOffsetKey.self, value: geo.frame(in: .named("manga.scroll")).minY)
                        })
                        .id("manga.top")
                if embedded && !sources.isEmpty { sourceRow }
                if let src = source, let prov = activeProvider {
                    SearchField(text: $query, placeholder: "搜索\(src.label)", onSubmit: { searching = query.isEmpty ? nil : query; reload() },
                                onCancel: searching == nil ? nil : { query = ""; searching = nil; reload() })
                        .padding(.horizontal, 16)
                    if searching == nil { categoryRow(prov) }
                    if searching == nil { MangaContinueRow() }
                    if let error { Text(error).dsFont(13, relativeTo: .footnote).foregroundStyle(STVTheme.accentWarm).padding(.horizontal, 16) }
                    LazyVGrid(columns: layout.posterGridItems(spacing: 10), spacing: 16) {
                        ForEach(items) { m in
                            MangaCatalogEntry(item: m, metadataTranslation: metadataPageTranslation)
                                .onAppear { if hasMore, !loading, m.id == items.last?.id { Task { await load(more: true) } } }
                        }
                        if loading && items.isEmpty {
                            ForEach(0..<9, id: \.self) { _ in
                                VStack(alignment: .leading, spacing: 6) { ShimmerBlock(corner: 10).aspectRatio(3 / 4, contentMode: .fit); ShimmerBlock(corner: 5).frame(height: 12) }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    if loading && !items.isEmpty { DSLoading() }
                    if !loading && items.isEmpty && error == nil { DSEmptyState("没有找到漫画", systemImage: "book.closed") }
                    Text("来源：\(src.note)").dsFont(11, relativeTo: .caption2).foregroundStyle(STVTheme.tertiary).padding(.horizontal, 16)
                } else if let prov = MangaFixtures.provider {
                    categoryRow(prov)
                    LazyVGrid(columns: layout.posterGridItems(spacing: 10), spacing: 16) {
                        ForEach(items) { m in
                            MangaCatalogEntry(item: m, metadataTranslation: metadataPageTranslation)
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    MangaContinueRow()
                    VStack(spacing: 18) {
                        DSEmptyState(
                            "暂未安装漫画插件",
                            systemImage: "book.closed",
                            message: "App 保持纯净，不内置第三方漫画源。请前往「插件管理」导入外部漫画插件（.idjplugin）或添加订阅。"
                        )
                        HStack(spacing: 12) {
                            NavigationLink(value: Route.plugins) {
                                PillButtonLabel(title: "前往安装插件")
                            }
                            .buttonStyle(PressScale())
                            NavigationLink(value: Route.mangaLibrary) {
                                PillButtonPlain(title: "漫画书架")
                            }
                            .buttonStyle(PressScale())
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 36)
                    .padding(.horizontal, 24)
                }
            }
            .padding(.top, 4).padding(.bottom, 24)
            .compatScrollContent()
        }
            .coordinateSpace(name: "manga.scroll")
            .onPreferenceChange(MangaScrollTopOffsetKey.self) { minY in
                let next = minY < -360 ? true : (minY > -160 ? false : showBackToTop)
                if next != showBackToTop {
                    withAnimation(DS.select) { showBackToTop = next }
                }
            }
            .scrollIndicators(.hidden)
            .refreshable { await load(more: false) }
            .overlay(alignment: .bottomTrailing) {
                if showBackToTop {
                    Button {
                        DS.tick()
                        withAnimation(.easeOut(duration: 0.28)) { proxy.scrollTo("manga.top", anchor: .top) }
                    } label: {
                        Image(systemName: "arrow.up.to.line")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(STVTheme.text)
                            .frame(width: 48, height: 48)
                            .liquidGlass(Circle(), interactive: true)
                            .contentShape(Circle())
                    }
                    .buttonStyle(GlassPress())
                    .padding(.trailing, 18).padding(.bottom, 24)
                    .accessibilityLabel("返回顶部")
                    .accessibilityIdentifier("manga.backToTop")
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
                }
            }
        }
        Group {
            if embedded { list.homePageInset() }
            else { list.liquidTopBar { VStack(spacing: 0) { MangaNavBar(); if !sources.isEmpty { sourceRow.padding(.bottom, 8) } } }.background(STVTheme.bg.ignoresSafeArea()).toolbar(.hidden, for: .navigationBar) }
        }
        .task(id: "\(source?.rawValue ?? "")|\(category?.id ?? "")") { await load(more: false) }
        .onAppear { refreshSources() }
        .onReceive(PluginStore.shared.objectWillChange.receive(on: DispatchQueue.main)) { _ in refreshSources() }
        .onReceive(SourceGate.shared.objectWillChange.receive(on: DispatchQueue.main)) { _ in refreshSources() }
        .overlay(alignment: .bottomTrailing) {
            if !items.isEmpty {
                NovelMetadataTranslationPageButton(entries: items.map { item in
                    NovelMetadataTranslationEntry(sourceID: item.id, title: item.title, intro: "")
                }, model: metadataPageTranslation)
                .padding(.trailing, 18).padding(.bottom, 84)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("manga.home")
    }

    private struct MangaNavBar: View {
        @Environment(\.dismiss) private var dismiss
        var body: some View { DSNavBar(title: "漫画") { DSBackButton { dismiss() } } }
    }

    private func refreshSources() {
        let now = Self.visibleSources()
        if now != sources { sources = now }
        if let s = source, now.contains(s) { return }
        category = nil
        items = []
        source = now.first
    }

    private var sourceRow: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sources) { s in
                        GlassChip(title: s.label, selected: s == source) { if s != source { category = nil; items = []; source = s } }
                            .accessibilityIdentifier("manga.source.\(s.rawValue)")
                    }
                }
                .padding(.leading, 16)
            }
            .compatScrollBounceBasedOnSize(axes: .horizontal)
            NavigationLink(value: Route.mangaLibrary) { DSBarLabel(systemName: "books.vertical") }
                .buttonStyle(GlassPress())
                .padding(.trailing, 16)
                .accessibilityIdentifier("manga.library").accessibilityLabel("书架")
        }
    }

    private func categoryRow(_ provider: MangaProvider) -> some View {
        let cats = provider.categories
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(cats) { c in GlassChip(title: c.title, selected: c.id == (category ?? cats.first)?.id) { category = c } }
            }.padding(.horizontal, 16)
        }
        .frame(height: 34)
        .compatScrollBounceBasedOnSize(axes: .horizontal)
    }

    private func reload() { Task { await load(more: false) } }

    private func load(more: Bool) async {
        guard let provider = activeProvider else { items = []; loading = false; hasMore = false; return }
        if more && (loading || !hasMore) { return }
        loading = true; error = nil
        let p = more ? page + 1 : 1
        do {
            let r: MangaPage
            if let q = searching { r = try await provider.search(q, page: p) }
            else {
                guard let first = category ?? provider.categories.first else { loading = false; return }
                r = try await provider.list(first, page: p)
            }
            if more { let seen = Set(items.map(\.id)); items += r.items.filter { !seen.contains($0.id) } } else { items = r.items }
            page = p; hasMore = r.hasMore
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription; if !more { items = [] } }
        loading = false
    }
}

/// Own view: reading progress is written on every page turn.
private struct MangaContinueRow: View {
    @Environment(\.zoomNS) private var ns
    @ObservedObject private var store = MangaStore.shared
    @State private var managing = false
    @State private var confirmClear = false
    var body: some View {
        let visibleAll = store.recent.filter { !$0.item.source.isAdult || SourceGate.shared.showAdultManga }
        let recent = Array(visibleAll.prefix(10))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                DSSectionHeader(title: "继续阅读") {
                    HStack(spacing: 12) {
                        if managing {
                            Button("清空") { confirmClear = true }
                                .dsFont(13, .medium, relativeTo: .footnote)
                                .foregroundStyle(DSTone.danger)
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("manga.history.clear")
                        }
                        Button(managing ? "完成" : "管理") {
                            DS.tick()
                            withAnimation(DS.select) { managing.toggle() }
                        }
                        .dsFont(13, .medium, relativeTo: .footnote)
                        .foregroundStyle(managing ? STVTheme.accent : STVTheme.secondary)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("manga.history.manage")
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(recent, id: \.item.id) { p in
                            ZStack(alignment: .topTrailing) {
                                NavigationLink(value: Route.manga(p.item)) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        CoverView(url: p.item.cover, headers: p.item.source.provider.imageHeaders, corner: 10, maxPixelSize: CoverPixels.poster).frame(width: 84, height: 112)
                                            .zoomSource("manga:" + p.item.id, ns)
                                        Text(p.item.title).font(.caption.weight(.medium)).lineLimit(1).foregroundStyle(STVTheme.text)
                                        Text(p.chapterTitle).font(.caption2).lineLimit(1).foregroundStyle(STVTheme.secondary)
                                    }
                                    .frame(width: 84, alignment: .leading).contentShape(Rectangle())
                                }
                                .buttonStyle(PressScale(scale: 0.97))
                                .contextMenu {
                                    Button("删除观看历史", systemImage: "trash", role: .destructive) {
                                        withAnimation(DS.select) { store.removeProgress(p.item) }
                                    }
                                }
                                if managing {
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        withAnimation(DS.select) {
                                            store.removeProgress(p.item)
                                            if visibleAll.count <= 1 { managing = false }
                                        }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 22, height: 22)
                                            .background(Color.black.opacity(0.68), in: Circle())
                                            .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                                            .padding(4)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(PressScale())
                                    .accessibilityLabel("删除 \(p.item.title) 观看历史")
                                    .accessibilityIdentifier("manga.history.delete.\(p.item.mangaId)")
                                }
                            }
                        }
                    }.padding(.horizontal, 16)
                }
                .compatScrollBounceBasedOnSize(axes: .horizontal)
            }
            .dsConfirm("清空漫画观看历史？", isPresented: $confirmClear, message: "只删除本机的漫画观看记录，收藏与已下载章节不受影响。", confirm: "清空 \(visibleAll.count) 条记录") {
                withAnimation(DS.select) {
                    store.clearProgress(ids: visibleAll.map(\.item.id))
                    managing = false
                }
            }
        }
    }
}

private struct MangaMetadataTranslationControl: View {
    @ObservedObject var model: NovelMetadataTranslationModel
    @State private var showingSettings = false
    @State private var longPressTriggered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if longPressTriggered || showingSettings { longPressTriggered = false }
                else { model.translateOrToggle() }
            } label: {
                Label(model.isShowingTranslation ? "显示原文" : "翻译作品信息", systemImage: "character.book.closed")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(STVTheme.accent)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(STVTheme.accent.opacity(0.10)))
                    .translationProgressRing(progress: model.currentProgress, inset: 1, isActive: model.isTranslating, shape: .roundedRectangle(10))
            }
            .buttonStyle(PressScale(scale: 0.96))
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                longPressTriggered = true
                showingSettings = true
            })
            .accessibilityLabel("翻译作品标题与简介")
            .accessibilityIdentifier("manga.metadata.translation")
            if let message = model.message {
                Text(message).font(.caption2).foregroundStyle(STVTheme.accentWarm)
            }
        }
        .sheet(isPresented: $showingSettings, onDismiss: {
            longPressTriggered = false
            model.refreshConfiguration()
        }) { NovelTranslationSettingsView() }
    }
}

private struct MangaCatalogEntry: View {
    let item: MangaItem
    var metadataTranslation: NovelMetadataTranslationPageModel? = nil

    var body: some View {
        NavigationLink(value: Route.manga(item)) {
            MangaCell(item: item, metadataTranslation: metadataTranslation)
        }
        .buttonStyle(PressScale(scale: 0.97))
        .accessibilityIdentifier("manga.cell.\(item.mangaId)")
    }
}

struct MangaCell: View {
    @Environment(\.zoomNS) private var ns
    let item: MangaItem
    var displayedTitle: String? = nil
    var metadataTranslation: NovelMetadataTranslationPageModel? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.aspectRatio(3 / 4, contentMode: .fit)
                .overlay { CoverView(url: item.cover, headers: item.source.provider.imageHeaders, corner: 12, maxPixelSize: CoverPixels.poster) }
                .zoomSource("manga:" + item.id, ns)
            Group {
                if let metadataTranslation: NovelMetadataTranslationPageModel = metadataTranslation {
                    NovelMetadataTranslationText(entry: NovelMetadataTranslationEntry(sourceID: item.id, title: item.title, intro: ""), field: .title, override: displayedTitle, model: metadataTranslation)
                } else {
                    Text(displayedTitle ?? item.title)
                }
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(STVTheme.text).lineLimit(1).padding(.top, 3)
            Text(item.tags.prefix(2).joined(separator: " · ").isEmpty ? item.author : item.tags.prefix(2).joined(separator: " · "))
                .font(.system(size: 11.5)).foregroundStyle(STVTheme.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// 书架: favorites + reading history + offline chapters.
struct MangaLibraryView: View {
    @Environment(\.layoutMetrics) private var layout
    @ObservedObject private var store = MangaStore.shared
    @State private var deleting: MangaOffline?
    @State private var confirmClearHistory = false
    var body: some View {
        let favorites = store.favorites.filter { !$0.source.isAdult || SourceGate.shared.showAdultManga }
        let recent = store.recent.filter { !$0.item.source.isAdult || SourceGate.shared.showAdultManga }
        let offline = store.offlineList.filter { !$0.item.source.isAdult || SourceGate.shared.showAdultManga }
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if favorites.isEmpty && recent.isEmpty && offline.isEmpty {
                    DSEmptyState("书架是空的", systemImage: "books.vertical", message: "收藏漫画、浏览漫画或下载章节后会出现在这里。").padding(.top, 40)
                }
                if !favorites.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        DSSectionHeader(title: "收藏", note: "\(favorites.count)")
                        LazyVGrid(columns: layout.posterGridItems(spacing: 10), spacing: 16) {
                            ForEach(favorites) { m in MangaCatalogEntry(item: m) }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        DSSectionHeader(title: "观看历史", note: "\(recent.count)") {
                            Button("清空") { confirmClearHistory = true }
                                .dsFont(13, .medium, relativeTo: .footnote)
                                .foregroundStyle(DSTone.danger)
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("manga.library.history.clear")
                        }
                        VStack(spacing: 0) {
                            ForEach(recent, id: \.item.id) { p in
                                HStack(spacing: 12) {
                                    NavigationLink(value: Route.manga(p.item)) {
                                        HStack(spacing: 12) {
                                            CoverView(url: p.item.cover, headers: p.item.source.provider.imageHeaders, corner: 8, maxPixelSize: CoverPixels.thumb)
                                                .frame(width: 48, height: 64)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(p.item.title).dsFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(STVTheme.text).lineLimit(1)
                                                Text(p.pageCount > 0 ? "\(p.chapterTitle) · 第 \(p.page + 1)/\(p.pageCount) 页" : p.chapterTitle)
                                                    .dsFont(12.5, relativeTo: .footnote).foregroundStyle(STVTheme.secondary).lineLimit(1)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(DSRowPress())
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        withAnimation(DS.select) { store.removeProgress(p.item) }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(STVTheme.tertiary)
                                            .frame(width: 36, height: 40)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(PressScale())
                                    .accessibilityLabel("删除 \(p.item.title) 观看历史")
                                }
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .contextMenu {
                                    Button("删除观看历史", systemImage: "trash", role: .destructive) {
                                        withAnimation(DS.select) { store.removeProgress(p.item) }
                                    }
                                }
                                if p.item.id != recent.last?.item.id {
                                    Hairline().padding(.leading, 74)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .dsCard(16)
                        .padding(.horizontal, 16)
                    }
                }
                if !offline.isEmpty {
                    DSSection("已下载章节（\(offline.count)）") {
                        ForEach(offline, id: \.chapter.id) { o in
                            DSRow(title: o.item.title, subtitle: o.chapter.title + " · " + (o.state == .done ? "\(o.files.count) 页" : o.state == .running ? "下载中 \(o.files.count)/\(o.total)" : (o.error ?? "失败"))) {
                                Button { deleting = o } label: {
                                    Image(systemName: "trash").font(.system(size: 15, weight: .medium)).foregroundStyle(DSTone.danger).frame(width: 40, height: 40).contentShape(Rectangle())
                                }
                                .buttonStyle(PressScale()).accessibilityLabel("删除 \(o.chapter.title)")
                            }
                        }
                    }
                }
            }
            .padding(.top, 8).padding(.bottom, 32)
        }
        .dsNavigation("书架")
        .dsConfirm("删除已下载的章节？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), message: deleting.map { "\($0.item.title) · \($0.chapter.title)" }, confirm: "删除") {
            if let o = deleting { store.deleteOffline(o.item, o.chapter) }
            deleting = nil
        }
        .dsConfirm("清空漫画观看历史？", isPresented: $confirmClearHistory, message: "只删除本机的漫画观看记录，收藏与已下载章节不受影响。", confirm: "清空 \(recent.count) 条记录") {
            withAnimation(DS.select) { store.clearProgress(ids: recent.map(\.item.id)) }
        }
    }
}

struct MangaDetailView: View {
    @Environment(\.zoomNS) private var ns
    let item: MangaItem
    @State private var detail: MangaDetail?
    @State private var error: String?
    @State private var ascending = true
    @State private var descOpen = false
    @State private var reader: ReaderTarget?
    @StateObject private var metadataTranslation = NovelMetadataTranslationModel()
    @ObservedObject private var store = MangaStore.shared
    private var provider: MangaProvider { MangaFixtures.provider ?? item.source.provider }

    private var metadataTitle: String { detail?.item.title ?? item.title }
    private var metadataIntro: String { detail?.desc ?? "" }
    private var metadataIdentity: String { [item.id, metadataTitle, metadataIntro].joined(separator: "\u{1F}") }

    struct ReaderTarget: Identifiable { let chapters: [MangaChapter]; let index: Int; let page: Int; var id: Int { index } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                actions
                MangaMetadataTranslationControl(model: metadataTranslation)
                    .padding(.horizontal, 20)
                if let d = detail, !d.desc.isEmpty {
                    Text(metadataTranslation.isShowingTranslation ? metadataTranslation.translatedIntro ?? d.desc : d.desc).dsFont(14, relativeTo: .subheadline).foregroundStyle(STVTheme.secondary).lineSpacing(4).lineLimit(descOpen ? nil : 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle()).onTapGesture { withAnimation(DS.panel) { descOpen.toggle() } }
                        .padding(.horizontal, 20)
                }
                if let error { Text(error).dsFont(13, relativeTo: .footnote).foregroundStyle(STVTheme.accentWarm).padding(.horizontal, 20) }
                if let d = detail {
                    DSSectionHeader(title: "章节", note: "共 \(d.chapters.count) 话", inset: 20) { DSOrderToggle(ascending: $ascending) }
                    let list = ascending ? d.chapters : d.chapters.reversed()
                    LazyVStack(spacing: 0) {
                        ForEach(list) { c in
                            chapterRow(d, c)
                            Hairline()
                        }
                    }
                    .padding(.horizontal, 20)
                } else if error == nil {
                    DSLoading().padding(.top, 24)
                }
            }
            .padding(.bottom, 32)
        }
        .dsNavigation("")
        .zoomDestination("manga:" + item.id, ns)
        .task {
            do { detail = try await provider.detail(item) } catch { self.error = error.localizedDescription }
        }
        .onAppear { metadataTranslation.updateInput(sourceID: item.id, title: metadataTitle, intro: metadataIntro) }
        .compatOnChange(of: metadataIdentity) { _ in metadataTranslation.updateInput(sourceID: item.id, title: metadataTitle, intro: metadataIntro) }
        .onDisappear { metadataTranslation.cancel() }
        .fullScreenCover(item: $reader) { r in MangaReaderView(item: detail?.item ?? item, chapters: r.chapters, index: r.index, startPage: r.page) }
    }

    private var hero: some View {
        HStack(alignment: .top, spacing: 16) {
            CoverView(url: detail?.item.cover ?? item.cover, headers: provider.imageHeaders, corner: 14, maxPixelSize: CoverPixels.poster, fallback: item.cover, a11yID: "manga.detail.cover")
                .frame(width: 116, height: 155)
                .accessibilityLabel("漫画封面")
                .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.shadow(.drop(color: .black.opacity(0.28), radius: 12, y: 8))).padding(1) }
            VStack(alignment: .leading, spacing: 7) {
                DSStatus(text: item.source.label, tone: .accent)
                Text(metadataTranslation.isShowingTranslation ? metadataTranslation.translatedTitle ?? metadataTitle : metadataTitle).dsFont(22, .heavy, relativeTo: .title2).foregroundStyle(STVTheme.text).lineLimit(3)
                if let a = detail?.item.author ?? Optional(item.author), !a.isEmpty { Text(a).dsFont(14, relativeTo: .subheadline).foregroundStyle(STVTheme.secondary) }
                Text(([detail?.status ?? ""] + (detail?.item.tags ?? item.tags)).filter { !$0.isEmpty }.prefix(5).joined(separator: " · "))
                    .dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("manga.detail.metadata")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    private var actions: some View {
        LiquidGlassGroup(spacing: 12) {
            HStack(spacing: 12) {
                if let d = detail, !d.chapters.isEmpty { readButton(d) }
                let on = store.isFavorite(item)
                LiquidGlassIconButton(
                    systemName: on ? "heart.fill" : "heart",
                    label: on ? "取消收藏" : "收藏",
                    size: 50,
                    tint: on ? STVTheme.favorite : STVTheme.text,
                    selected: on
                ) {
                    withAnimation(DS.press) { store.toggleFavorite(detail?.item ?? item) }
                }
                .accessibilityIdentifier("manga.favorite")
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder private func readButton(_ d: MangaDetail) -> some View {
        let p = store.progress[item.id], resume = p.flatMap { p in d.chapters.firstIndex { $0.chapterId == p.chapterId } }
        Button { reader = ReaderTarget(chapters: d.chapters, index: resume ?? 0, page: resume == nil ? 0 : p?.page ?? 0) } label: {
            PillButtonLabel(title: resume == nil ? "开始阅读" : "续读 \((p?.chapterTitle ?? "").prefix(8))", icon: "book.fill", tone: .ink, height: 50, expand: true)
        }
        .buttonStyle(GlassPress()).accessibilityIdentifier("manga.read")
    }

    private func chapterRow(_ d: MangaDetail, _ c: MangaChapter) -> some View {
        let off = store.offlineState(d.item, c)
        let reading = store.progress[item.id]?.chapterId == c.chapterId
        return HStack(spacing: 8) {
            Button { reader = ReaderTarget(chapters: d.chapters, index: c.index, page: reading ? store.progress[item.id]!.page : 0) } label: {
                HStack(spacing: 8) {
                    if reading { Circle().fill(STVTheme.accent).frame(width: 6, height: 6) }
                    Text(c.title).dsFont(15, reading ? .semibold : .regular, relativeTo: .subheadline).foregroundStyle(reading ? STVTheme.accent : STVTheme.text).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(PressScale(scale: 0.99)).accessibilityIdentifier("manga.chapter.\(c.index)")
            Group {
                switch off?.state {
                case .done?: icon("checkmark.circle.fill", STVTheme.ok, "删除下载") { store.deleteOffline(d.item, c) }
                case .running?:
                    Text("\(off!.files.count)/\(max(off!.total, 1))").font(.caption2.monospacedDigit()).foregroundStyle(STVTheme.secondary).frame(minWidth: 44)
                case .failed?: icon("exclamationmark.arrow.circlepath", STVTheme.accentWarm, "重新下载") { store.download(d.item, c) }
                case nil: icon("arrow.down.circle", STVTheme.tertiary, "下载") { store.download(d.item, c) }
                }
            }
            .accessibilityIdentifier("manga.dl.\(c.index)")
        }
    }

    private func icon(_ name: String, _ tint: Color, _ label: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: name).font(.system(size: 18)).foregroundStyle(tint).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(PressScale()).accessibilityLabel(label)
    }
}

/// Reader: vertical webtoon scroll or horizontal paging, preloads the next pages, zoom, progress.
struct MangaReaderView: View {
    let item: MangaItem
    let chapters: [MangaChapter]
    @State var index: Int
    var startPage = 0
    /// Chapter `startPage` belongs to (the one the reader opened on); other chapters start at page 1.
    @State private var startChapter: Int?
    @AppStorage("stv.manga.vertical") private var vertical = true
    @State private var pages: [String] = []
    @State private var chapterPagesCache: [String: [String]] = [:]
    @State private var prefetchingChapters: Set<String> = []
    @State private var page = 0
    @State private var error: String?
    @State private var chrome = true
    @State private var zoomed = false
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var visible: Set<Int> = []
    @State private var positionedChapter: String?
    @State private var initialScrollPage = 0
    @State private var showTranslationSettings = false
    @State private var longPressTriggered = false
    @State private var translationRequestChapter: String = ""
    @State private var translationRequestSources: [String] = []
    @State private var translationPageRequests: [MangaTranslationRequest] = []
    @StateObject private var translationController = MangaTranslationController()
    @ObservedObject private var translationSettings = NovelTranslationStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutMetrics) private var layout
    /// Not observed: the reader writes progress here on every page, and nothing on screen reads it back.
    private var store: MangaStore { .shared }
    private var provider: MangaProvider { MangaFixtures.provider ?? item.source.provider }
    private var chapter: MangaChapter { chapters[index] }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if pages.isEmpty {
                if let error {
                    VStack(spacing: 14) {
                        Text(error).dsFont(14, relativeTo: .subheadline).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center).padding(.horizontal, 32)
                        Button { Task { await load() } } label: { PillButtonLabel(title: "重试", tone: .white, small: true) }.buttonStyle(PressScale())
                    }
                }
                else { DSLoading(tint: .white.opacity(0.8)) }
            } else if vertical { verticalReader.id(chapter.chapterId) } else { pagedReader.id(chapter.chapterId) }
            if chrome { overlay.transition(.opacity) }
        }
        .animation(DS.motion(DS.panel, reduce: reduceMotion), value: chrome)
        .alert("漫画翻译", isPresented: $translationController.showAlert) {
            Button("好", role: .cancel) { }
        } message: {
            Text(translationController.alertMessage)
        }
        .statusBarHidden(!chrome)
        .task(id: index) { await load() }
        .compatOnChange(of: translationSettings.configuration) { _ in
            translationController.configurationDidChange()
            refreshTranslationTargets()
        }
        .compatOnChange(of: page) { p in
            zoomed = false
            if !vertical { translationController.selectPage(pageKey(p)); refreshTranslationTargets() }
            store.record(item, chapter, page: p, of: pages.count)
            preload(from: p)
        }
        .sheet(isPresented: $showTranslationSettings, onDismiss: {
            longPressTriggered = false
            translationController.configurationDidChange()
            refreshTranslationTargets()
        }) { NovelTranslationSettingsView() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("manga.reader")
        .stvLocalColorScheme(.dark)
        .compatOnChange(of: vertical) {
            visible = []
            zoomed = false
            scale = 1
            baseScale = 1
            positionedChapter = nil
            initialScrollPage = page
            translationController.selectPage(vertical ? pageKey(page) : nil)
            refreshTranslationTargets()
        }
        .onAppear { MusicPlayerEngine.shared.enterImmersive("mangaReader") }
        .onDisappear {
            MusicPlayerEngine.shared.leaveImmersive("mangaReader")
            translationController.updateVisiblePages([], selectedPageKey: nil)
        }
    }

    private var translationToggle: some View {
        Button {
            if longPressTriggered || showTranslationSettings {
                longPressTriggered = false
            } else {
                translationController.setAutomaticMode(!translationController.automaticMode)
                refreshTranslationTargets()
                DS.tick()
            }
        } label: {
            Image(systemName: translationController.automaticMode ? "translate" : "character.book.closed")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(translationController.automaticMode ? STVTheme.accent : .white)
                .frame(width: 46, height: 46)
                .background(.ultraThinMaterial, in: Circle())
                .background(Color.black.opacity(0.22), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
                .translationProgressRing(progress: translationController.currentProgress, inset: 2, isActive: translationController.currentProgress != nil, shape: .circle)
                .contentShape(Circle())
        }
        .buttonStyle(PressScale(scale: 0.94))
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in
            longPressTriggered = true
            showTranslationSettings = true
        })
        .accessibilityLabel(translationController.automaticMode ? "关闭漫画自动翻译" : "开启漫画自动翻译")
        .accessibilityHint("点按切换自动翻译，长按打开翻译设置")
        .accessibilityIdentifier("manga.translation")
    }

    private func pageZoomBinding(_ pageIndex: Int) -> Binding<Bool> {
        Binding(get: { page == pageIndex && zoomed }, set: { value in
            if page == pageIndex, zoomed != value { zoomed = value }
        })
    }

    private func pageKey(_ pageIndex: Int) -> String {
        "\(item.id)#\(chapter.chapterId)#\(pageIndex)"
    }

    private func refreshTranslationTargets() {
        guard !pages.isEmpty else {
            translationPageRequests = []
            translationRequestSources = []
            translationRequestChapter = ""
            translationController.updateVisiblePages([], selectedPageKey: nil)
            return
        }
        if translationRequestChapter != chapter.chapterId || translationRequestSources != pages {
            let context: String = "漫画：\(item.title)；章节：\(chapter.title)。只翻译人物对白、聊天气泡、叙述框、次要人物小字和表达情绪的文字；忽略书封、招牌、衣服印字等场景道具上的文字。数组内每项属于一个独立文字区域，同一气泡的多行已经合成完整句。先通读上下文，保持人物、指代和语气一致；不要将旁白与道具文字拼成一句。短词、冠词、感叹和称呼也必须译全，不照抄遗漏的外语，不增添内容。"
            let headers: [String: String] = provider.imageHeaders
            translationPageRequests = pages.indices.map { (pageIndex: Int) -> MangaTranslationRequest in
                MangaTranslationRequest(pageKey: pageKey(pageIndex), url: pages[pageIndex], headers: headers, context: context)
            }
            translationRequestSources = pages
            translationRequestChapter = chapter.chapterId
        }
        var targets: Set<Int> = []
        let visiblePages: [Int] = vertical ? (visible.isEmpty ? [page] : Array(visible)) : [page]
        for index: Int in visiblePages {
            for candidate: Int in (index - 1)...(index + 1) where pages.indices.contains(candidate) {
                targets.insert(candidate)
            }
        }
        let translateAllPages: Bool = vertical && translationSettings.configuration.mangaTranslateAllPages
        let requests: [MangaTranslationRequest]
        if translateAllPages {
            requests = translationPageRequests
        } else {
            requests = targets.sorted { (left: Int, right: Int) -> Bool in
                let leftDistance: Int = abs(left - page)
                let rightDistance: Int = abs(right - page)
                return leftDistance == rightDistance ? left > right : leftDistance < rightDistance
            }.map { (pageIndex: Int) -> MangaTranslationRequest in translationPageRequests[pageIndex] }
        }
        let visibleKeys: Set<String> = Set(targets.map { (pageIndex: Int) -> String in pageKey(pageIndex) })
        translationController.updateVisiblePages(requests, selectedPageKey: pageKey(page), translateAllPages: translateAllPages, visiblePageKeys: visibleKeys)
    }

    private var verticalReader: some View {
        ScrollViewReader { proxy in
            // Zoom = wider content (pages fit width × scale), centered at comfortable webtoon width on tablets.
            GeometryReader { geo in
                let baseW = layout.mangaMaxWidth.map { min(geo.size.width, $0) } ?? geo.size.width
                ScrollView(scale > 1.01 ? [.vertical, .horizontal] : .vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(pages.indices, id: \.self) { i in
                            let chapterID = chapter.chapterId
                            MangaTranslatedPageImage(url: pages[i], headers: provider.imageHeaders, pageKey: pageKey(i), mode: .vertical, pageState: translationController.pageState(for: pageKey(i)), zoomed: pageZoomBinding(i))
                                .id(i)
                                .onAppear {
                                    guard chapter.chapterId == chapterID, visible.insert(i).inserted else { return }
                                    let current = visible.min() ?? i
                                    if page != current { page = current }
                                    refreshTranslationTargets()
                                }
                                .onDisappear {
                                    guard chapter.chapterId == chapterID, visible.remove(i) != nil else { return }
                                    if let current = visible.min() {
                                        if page != current { page = current }
                                    }
                                    refreshTranslationTargets()
                                }
                                .accessibilityIdentifier("manga.page.\(i)")
                        }
                        chapterEnd
                    }
                    .frame(width: baseW * scale)
                    .frame(minWidth: geo.size.width)
                }
            }
            .gesture(MagnificationGesture().onChanged { scale = max(1, min(3, baseScale * $0)) }.onEnded { _ in baseScale = scale })
            .onTapGesture(count: 2) { withAnimation(DS.panel) { scale = scale > 1 ? 1 : 2; baseScale = scale } }
            .onTapGesture { chrome.toggle() }
            .onAppear {
                guard positionedChapter != chapter.chapterId else { return }
                positionedChapter = chapter.chapterId
                if initialScrollPage > 0 { proxy.scrollTo(initialScrollPage, anchor: .top) }
            }
        }
    }

    private var pagedReader: some View {
        GeometryReader { geo in
            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { i in
                    MangaTranslatedPageImage(url: pages[i], headers: provider.imageHeaders, pageKey: pageKey(i), mode: .paged, pageState: translationController.pageState(for: pageKey(i)), zoomed: pageZoomBinding(i)).tag(i)
                        .accessibilityIdentifier("manga.page.\(i)")
                }
                chapterEnd.tag(pages.count)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // Zoomed: drags pan the image instead of turning the page (zoom out, or double tap, to page again).
            .scrollDisabled(zoomed)
            .onTapGesture(coordinateSpace: .local) { p in pagedTap(p, width: geo.size.width) }
        }
    }

    /// Paged mode tap zones: left third = previous page, right third = next (past the last page → next
    /// chapter), middle = show / hide the bar. Zoomed pages leave taps to the image.
    private func pagedTap(_ p: CGPoint, width w: CGFloat) {
        guard !zoomed, w > 0 else { chrome.toggle(); return }
        let x = p.x / w
        if x < 1.0 / 3, page > 0 {
            withAnimation(.easeOut(duration: 0.22)) { page -= 1 }
        } else if x > 2.0 / 3 {
            if page < pages.count { withAnimation(.easeOut(duration: 0.22)) { page += 1 } }
            else if index + 1 < chapters.count { index += 1 }
        } else {
            chrome.toggle()
            return
        }
        DS.tick()
    }

    private var chapterEnd: some View {
        VStack(spacing: 16) {
            Text("本章完").dsFont(14, relativeTo: .subheadline).foregroundStyle(.white.opacity(0.7))
            if index + 1 < chapters.count {
                Button { index += 1 } label: { PillButtonLabel(title: "下一章：\(chapters[index + 1].title)", tone: .white, height: 46) }
                    .buttonStyle(PressScale()).padding(.horizontal, 40)
                    .accessibilityIdentifier("manga.nextChapter")
            } else { Text("已是最新一章").font(.caption).foregroundStyle(.white.opacity(0.5)) }
        }.frame(maxWidth: .infinity, minHeight: 240)
    }

    /// Floating glass: close + title + mode on top, chapter transport at the bottom.
    private var overlay: some View {
        VStack {
            LiquidGlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    LiquidGlassIconButton(systemName: "chevron.down", label: "关闭", size: 44, onMedia: true) { dismiss() }
                        .accessibilityIdentifier("manga.close")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(chapter.title).font(.system(size: 11)).lineLimit(1).opacity(0.75)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 44)
                    .liquidGlassCapsule(tone: .clear, onMedia: true)
                    Spacer(minLength: 0)
                    LiquidGlassIconButton(systemName: vertical ? "rectangle.split.1x2" : "rectangle.split.2x1", label: vertical ? "切换为左右翻页" : "切换为上下滚动", size: 44, onMedia: true) { DS.tick(); vertical.toggle() }
                        .accessibilityIdentifier("manga.mode")
                }
            }
            .padding(.horizontal, 14)
            Spacer()
            ReaderMusicMiniBar()
                .padding(.horizontal, 16)
                .frame(maxWidth: 520)
                .padding(.bottom, 8)
            GeometryReader { geometry in
                let side: CGFloat = geometry.size.width < 360 ? 36 : geometry.size.width < 430 ? 42 : 52
                let counterWidth: CGFloat = geometry.size.width < 360 ? 48 : geometry.size.width < 430 ? 58 : 68
                let available = max(142, geometry.size.width - 150)
                ZStack {
                    HStack(spacing: 4) {
                        transport("backward.end.fill", "上一章", enabled: index > 0, side: side) { index -= 1 }
                        Text(pages.isEmpty ? "" : "\(min(page, pages.count - 1) + 1) / \(pages.count)")
                            .font(.system(size: 14, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(minWidth: counterWidth)
                            .accessibilityIdentifier("manga.pageCounter")
                        transport("forward.end.fill", "下一章", enabled: index + 1 < chapters.count, side: side) { index += 1 }
                    }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: min(220, available), minHeight: 52)
                    .liquidGlassCapsule(tone: .clear, interactive: true, onMedia: true)
                    .overlay(alignment: .trailing) {
                        translationToggle
                            .offset(x: 56)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 10)
            }
            .frame(height: 62)
            .padding(.horizontal, 6)
        }
    }

    private func transport(_ icon: String, _ label: String, enabled: Bool, side: CGFloat = 52, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: side, height: 48).contentShape(Rectangle()) }
            .buttonStyle(PressScale()).disabled(!enabled).opacity(enabled ? 1 : 0.35).accessibilityLabel(label)
    }

    private func load() async {
        let loadingIndex = index
        let loadingChapter = chapter
        translationController.updateVisiblePages([], selectedPageKey: nil)
        positionedChapter = nil
        zoomed = false
        scale = 1
        baseScale = 1
        pages = []; error = nil; visible = []
        let loaded: [String]
        if let local = store.localPages(item, loadingChapter) { loaded = local }
        else if let cached = chapterPagesCache[loadingChapter.chapterId], !cached.isEmpty { loaded = cached }
        else {
            do {
                loaded = try await provider.pages(item, loadingChapter)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, index == loadingIndex else { return }
                self.error = error.localizedDescription
                return
            }
        }
        guard !Task.isCancelled, index == loadingIndex else { return }
        chapterPagesCache[loadingChapter.chapterId] = loaded
        if startChapter == nil { startChapter = index }
        let initialPage = index == startChapter ? min(startPage, max(0, loaded.count - 1)) : 0
        if loaded.indices.contains(initialPage) {
            _ = try? await MangaPageImageCache.shared.image(url: loaded[initialPage], headers: provider.imageHeaders)
        }
        guard !Task.isCancelled, index == loadingIndex else { return }
        page = initialPage
        initialScrollPage = initialPage
        pages = loaded
        store.record(item, chapter, page: initialPage, of: loaded.count)
        preload(from: initialPage)
    }

    /// Warm the image cache for the next 6 pages, and silently preload the next chapter near the end.
    private func preload(from p: Int) {
        let next = pages.dropFirst(p + 1).prefix(6)
        let h = provider.imageHeaders
        for u in next { Task { _ = try? await MangaPageImageCache.shared.image(url: u, headers: h) } }

        guard index + 1 < chapters.count else { return }
        let remaining = pages.count - (p + 1)
        guard remaining <= 5 || pages.count <= 6 else { return }
        let nextChapter = chapters[index + 1]
        if let cached = chapterPagesCache[nextChapter.chapterId] {
            for u in cached.prefix(4) { Task { _ = try? await MangaPageImageCache.shared.image(url: u, headers: h) } }
            return
        }
        guard prefetchingChapters.insert(nextChapter.chapterId).inserted else { return }
        let prov = provider
        let manga = item
        Task {
            let list: [String]?
            if let local = store.localPages(manga, nextChapter) { list = local }
            else { list = try? await prov.pages(manga, nextChapter) }
            await MainActor.run {
                prefetchingChapters.remove(nextChapter.chapterId)
                if let list, !list.isEmpty {
                    chapterPagesCache[nextChapter.chapterId] = list
                    for u in list.prefix(4) { Task { _ = try? await MangaPageImageCache.shared.image(url: u, headers: h) } }
                }
            }
        }
    }
}

/// Full-width page that keeps the image's aspect ratio.
struct MangaPageImage: View {
    let url: String
    var headers: [String: String] = [:]
    var onTap: (() -> Void)? = nil
    @State private var image: UIImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image {
                if let onTap {
                    Button(action: onTap) {
                        Image(uiImage: image).resizable().aspectRatio(image.size, contentMode: .fit)
                    }
                    .buttonStyle(PressScale(scale: 0.99))
                    .accessibilityLabel("查看大图")
                } else {
                    Image(uiImage: image).resizable().aspectRatio(image.size, contentMode: .fit)
                }
            } else if failed {
                Button { failed = false; Task { await load() } } label: { Label("加载失败，点我重试", systemImage: "arrow.clockwise").font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.7)) }
                    .buttonStyle(PressScale())
                    .frame(maxWidth: .infinity, minHeight: 300)
            } else { DSSpinner(size: 26, tint: .white.opacity(0.8)).frame(maxWidth: .infinity, minHeight: 420) }
        }
        .task(id: url) { await load() }
    }
    private func load() async {
        do { image = try await CoverStore.shared.image(url: url, headers: headers, maxWidth: 1800) } catch { failed = true }
    }
}

/// DEBUG `STV_MANGA_FIXTURE=1`: an offline provider with solid-colour pages (UI tests / screenshots).
enum MangaFixtures {
    static var provider: MangaProvider? {
        #if DEBUG
        if ProcessInfo.processInfo.environment["STV_MANGA_FIXTURE"] == "1" { return FixtureMangaProvider() }
        #endif
        return nil
    }
}

#if DEBUG
struct FixtureMangaProvider: MangaProvider {
    var source: MangaSourceID { .baozi }
    var categories: [MangaCategory] { [MangaCategory(id: "all|all", title: "全部")] }
    var imageHeaders: [String: String] { [:] }
    static let colors = ["3D5A80", "98C1D9", "EE6C4D", "293241", "6A994E", "BC4749", "F2CC8F", "81B29A"]
    func list(_ c: MangaCategory, page: Int) async throws -> MangaPage {
        MangaPage(items: (0..<9).map { MangaItem(source: .baozi, mangaId: "fx\($0)", title: "示例漫画 \($0 + 1)", cover: "fixture://" + Self.colors[$0 % 8], tags: ["示例"]) }, hasMore: false)
    }
    func search(_ q: String, page: Int) async throws -> MangaPage { try await list(categories[0], page: 1) }
    func detail(_ m: MangaItem) async throws -> MangaDetail {
        MangaDetail(item: m, desc: "占位数据，用于界面测试。", status: "连载中", chapters: (0..<3).map { MangaChapter(chapterId: "0_\($0)", title: "第\($0 + 1)话", index: $0) })
    }
    func pages(_ m: MangaItem, _ c: MangaChapter) async throws -> [String] { (0..<5).map { "fixture://" + Self.colors[($0 + c.index) % 8] } }
}
#endif
