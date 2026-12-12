import SwiftUI

extension MusicHomeView {
    // MARK: - 2. 探索 (Coda Explore: Search + Platform Filter + Charts + Recommended Shelves)

    var chartsScroll: some View {
        let plugins = catalogSources
        var platforms: [(id: String?, label: String)] = [(nil, "全部")]
        platforms.append(contentsOf: plugins.map { ($0.id, $0.name) })
        let shownCharts = visibleCharts.filter { chartPluginID == nil || $0.pluginId == chartPluginID }
        let shownPlaylists = visibleRecommendedPlaylists.filter { chartPluginID == nil || $0.pluginId == chartPluginID }

        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !isWideLayout {
                    codaSearchField(compact: false)
                        .padding(.top, 4)
                }

                if !searchResults.isEmpty || !searchPlaylists.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        if !searchPlaylists.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                CodaSectionHeader("相关歌单", subtitle: "在线找到 \(searchPlaylists.count) 个歌单", trailing: {
                                    if searchResults.isEmpty {
                                        Button("清空") {
                                            searchResults = []
                                            searchPlaylists = []
                                            searchText = ""
                                        }
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(CodaTheme.accent)
                                    }
                                })
                                let cardSide: CGFloat = isWideLayout ? 154 : 136
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 14) {
                                        ForEach(searchPlaylists) { pl in
                                            codaPlaylistCoverCard(pl, side: cardSide)
                                        }
                                    }
                                }
                            }
                        }
                        if !searchResults.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                CodaSectionHeader("搜索结果", subtitle: "共 \(searchResults.count) 首", trailing: {
                                    Button("清空") {
                                        searchResults = []
                                        searchPlaylists = []
                                        searchText = ""
                                    }
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(CodaTheme.accent)
                                })
                                LazyVStack(spacing: 0) {
                                    ForEach(searchResults.prefix(30)) { t in
                                        MusicTrackRow(track: t, isCurrent: player.currentTrack?.id == t.id) {
                                            player.play(track: t, in: searchResults, openFull: false)
                                        }
                                    }
                                }
                            }
                        }
                    }
                } else {
                    if platforms.count > 2 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(platforms, id: \.label) { item in
                                    let on = chartPluginID == item.id
                                    Button {
                                        chartPluginID = item.id
                                    } label: {
                                        Text(item.label)
                                            .font(.system(size: 13, weight: on ? .semibold : .medium))
                                            .foregroundStyle(on ? CodaTheme.accent : CodaTheme.fg(scheme))
                                            .padding(.horizontal, 14)
                                            .frame(height: 32)
                                            .background(
                                                Capsule()
                                                    .fill(on ? CodaTheme.accent.opacity(0.14) : CodaTheme.fill(scheme))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if plugins.isEmpty {
                        let activeLX = lxStore.sources.filter(\.enabled)
                        VStack(spacing: 12) {
                            Text(activeLX.isEmpty ? "暂未安装音乐插件" : "洛雪音源不含榜单，请搭配音乐插件")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(CodaTheme.fg(scheme))
                            Text(
                                activeLX.isEmpty
                                    ? "App 不内置第三方音乐榜单，请在「插件管理」导入外部音乐插件后查看"
                                    : "已启用「\(activeLX.map(\.name).joined(separator: "、"))」，但它仅负责音频直链解析。导入任意音乐目录插件即可查看排行榜并联动播放。"
                            )
                            .font(.system(size: 13))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                            .multilineTextAlignment(.center)
                            Button("前往安装插件") { Router.push(.plugins) }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                                .padding(.horizontal, 20)
                                .frame(height: 40)
                                .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else if loadingCharts && shownCharts.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView().tint(CodaTheme.accent)
                            Text("正在直连拉取实时榜单与推荐歌单…")
                                .font(.system(size: 13))
                                .foregroundStyle(CodaTheme.secondary(scheme))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else {
                        if !shownCharts.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                CodaSectionHeader("排行榜", subtitle: "实时聚合各平台热门榜单")
                                let cols = isWideLayout ? (mainContentWidth >= 1120 ? 3 : 2) : 1
                                LazyVGrid(
                                    columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: cols),
                                    spacing: 14
                                ) {
                                    ForEach(shownCharts) { chart in
                                        chartCard(chart)
                                    }
                                }
                            }
                        }

                        if !shownPlaylists.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                CodaSectionHeader("精选歌单")
                                let gridCols: [GridItem] = isWideLayout
                                    ? [GridItem(.adaptive(minimum: 156, maximum: 186), spacing: 16)]
                                    : [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                                LazyVGrid(columns: gridCols, spacing: 20) {
                                    ForEach(shownPlaylists) { pl in
                                        codaExplorePlaylistGridCard(pl)
                                    }
                                }
                            }
                        } else if shownCharts.isEmpty {
                            VStack(spacing: 12) {
                                Text("暂时未能拉取榜单")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(CodaTheme.fg(scheme))
                                Button("重新加载") { Task { await reloadCharts(force: true) } }
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                                    .padding(.horizontal, 18)
                                    .frame(height: 38)
                                    .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                        }
                    }
                }
            }
            .padding(.horizontal, pad)
            .padding(.bottom, player.hasActiveSession ? 176 : 112)
        }
        .scrollIndicators(.hidden)
        .refreshable { await reloadCharts(force: true) }
    }

    private func codaExplorePlaylistGridCard(_ pl: MusicPlaylist) -> some View {
        Button {
            Router.push(.musicPlaylist(pl))
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        YMCoverImage(url: pl.displayCoverURL, corner: 16)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if let badge = pl.playCountText, !badge.isEmpty {
                            HStack(spacing: 3) {
                                Image(systemName: "play.fill").font(.system(size: 7.5, weight: .bold))
                                Text(badge).font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(Color.black.opacity(0.45)))
                            .padding(8)
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.5)
                    )

                Text(pl.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(CodaTheme.fg(scheme))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(PressScale(scale: 0.97))
    }

    func chartCard(_ chart: MusicChart) -> some View {
        let cover = chart.coverURLs.first ?? ""
        return Button {
            Router.push(.musicChart(chart))
        } label: {
            HStack(alignment: .center, spacing: 14) {
                ZStack(alignment: .bottomTrailing) {
                    if !cover.isEmpty {
                        YMCoverImage(url: cover, corner: 14)
                            .frame(width: 96, height: 96)
                    } else {
                        let p = CodaTheme.palette(forName: chart.displaySourceLabel)
                        LinearGradient(colors: [p[0], p[2]], startPoint: .topLeading, endPoint: .bottomTrailing)
                            .frame(width: 96, height: 96)
                            .overlay {
                                Text(String(chart.name.prefix(2)))
                                    .font(.system(size: 24, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    if let first = chart.tracks.first {
                        Button {
                            player.play(track: first, in: chart.tracks, openFull: false)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(CodaTheme.onAccent(scheme))
                                .offset(x: 1)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(CodaTheme.accent))
                                .shadow(color: .black.opacity(0.24), radius: 5, y: 2)
                        }
                        .buttonStyle(PressScale(scale: 0.90))
                        .padding(6)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.5)
                )

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(chart.name)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(chart.displaySourceLabel)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(CodaTheme.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(CodaTheme.accent.opacity(0.11)))
                    }

                    ForEach(Array(chart.previewTracks.prefix(3).enumerated()), id: \.offset) { idx, t in
                        HStack(spacing: 6) {
                            Text("\(idx + 1)")
                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                .foregroundStyle(idx == 0 ? CodaTheme.accent : CodaTheme.tertiary(scheme))
                                .frame(width: 14, alignment: .leading)
                            Text("\(t.title) - \(t.artist)")
                                .font(.system(size: 12.5))
                                .foregroundStyle(CodaTheme.secondary(scheme))
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(CodaTheme.subtleFill(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.6)
                    )
            )
        }
        .buttonStyle(PressScale(scale: 0.985))
    }

    // MARK: - 3. 典藏 (Coda Horizontal 3D Cover Flow with Mirror Reflection)

    var archiveItems: [MusicTrack] {
        var combined = store.favorites + store.recents + store.nasTracks + (charts.first?.tracks ?? [])
        var seen = Set<String>()
        combined = combined.filter { seen.insert($0.album.isEmpty ? $0.id : $0.album).inserted }
        return Array(combined.prefix(20))
    }

    var archiveStage: some View {
        let items = archiveItems
        let n = items.count
        let ci = n == 0 ? 0 : Int(archiveFocus.rounded()).clamped(to: 0...(n - 1))
        let current = n > 0 ? items[ci] : nil

        return VStack(spacing: 0) {
            if items.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.forward.dottedline")
                        .font(.system(size: 36, weight: .medium))
                        .foregroundStyle(CodaTheme.tertiary(scheme))
                    Text("收藏歌曲或加载榜单后，左右滑动翻阅 3D Cover Flow 唱片架")
                        .font(.system(size: 14))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, pad)
                Spacer()
            } else if let current {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cover Flow")
                            .font(.system(size: isWideLayout ? 24 : 20, weight: .bold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                        Text("左右滑动翻阅 · \(ci + 1) / \(n)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                    }
                    Spacer()
                    Button {
                        let next = ci + 1 < n ? Double(ci + 1) : 0
                        withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.36, dampingFraction: 0.80)) {
                            archiveFocus = next
                            archiveLastIdx = Int(next)
                        }
                        DS.tick()
                    } label: {
                        Label("下一张", systemImage: "arrow.left.arrow.right")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .padding(.horizontal, 13)
                            .frame(height: 32)
                            .background(Capsule().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, pad)
                .padding(.top, isWideLayout ? 8 : 6)

                CodaCoverFlowStage(
                    tracks: items,
                    focusIndex: $archiveFocus,
                    onPlay: { track in
                        player.play(track: track, in: items, openFull: true)
                    },
                    onOpenDetail: { track in
                        if !track.album.isEmpty {
                            Router.push(.musicAlbum(MusicAlbumRef(
                                name: track.album,
                                albumId: track.albumId,
                                artist: track.primaryArtistName,
                                artistId: track.artistId,
                                source: track.source,
                                coverURL: track.coverURL,
                                pluginId: track.pluginId
                            )))
                        } else {
                            player.play(track: track, in: items, openFull: true)
                        }
                    }
                )
                .frame(maxWidth: .infinity)
                .frame(minHeight: isWideLayout ? 360 : 280, maxHeight: isWideLayout ? 460 : 340)

                VStack(spacing: 6) {
                    Text(current.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(CodaTheme.fg(scheme))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .animation(DS.motion(.easeOut(duration: 0.18), reduce: reduceMotion), value: current.id)

                    HStack(spacing: 6) {
                        Button {
                            Router.push(.musicArtist(MusicArtistRef(
                                name: current.primaryArtistName,
                                artistId: current.artistId,
                                source: current.source,
                                coverURL: current.coverURL,
                                pluginId: current.pluginId
                            )))
                        } label: {
                            Text(current.primaryArtistName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(CodaTheme.accent)
                        }
                        .buttonStyle(.plain)

                        if !current.album.isEmpty {
                            Text("·").foregroundStyle(CodaTheme.tertiary(scheme))
                            Button {
                                Router.push(.musicAlbum(MusicAlbumRef(
                                    name: current.album,
                                    albumId: current.albumId,
                                    artist: current.primaryArtistName,
                                    artistId: current.artistId,
                                    source: current.source,
                                    coverURL: current.coverURL,
                                    pluginId: current.pluginId
                                )))
                            } label: {
                                Text(current.album)
                                    .font(.system(size: 14))
                                    .foregroundStyle(CodaTheme.secondary(scheme))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, pad)

                // Coda high-contrast primary Play pill + circular secondary actions
                HStack(spacing: 12) {
                    Button {
                        store.toggleFavorite(current)
                    } label: {
                        let fav = store.isFavorite(current)
                        Image(systemName: fav ? "heart.fill" : "heart")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(fav ? CodaTheme.heart : CodaTheme.fg(scheme))
                            .frame(width: 50, height: 50)
                            .background(Circle().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.94))

                    Button {
                        player.play(track: current, in: items, openFull: true)
                    } label: {
                        Label("播放", systemImage: "play.fill")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                            .frame(maxWidth: isWideLayout ? 220 : .infinity, minHeight: 50)
                            .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.96))

                    Button {
                        if !current.album.isEmpty {
                            Router.push(.musicAlbum(MusicAlbumRef(
                                name: current.album,
                                albumId: current.albumId,
                                artist: current.primaryArtistName,
                                artistId: current.artistId,
                                source: current.source,
                                coverURL: current.coverURL,
                                pluginId: current.pluginId
                            )))
                        } else {
                            Router.push(.musicArtist(MusicArtistRef(
                                name: current.primaryArtistName,
                                artistId: current.artistId,
                                source: current.source,
                                coverURL: current.coverURL,
                                pluginId: current.pluginId
                            )))
                        }
                    } label: {
                        Image(systemName: current.album.isEmpty ? "person.crop.circle" : "opticaldisc")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .frame(width: 50, height: 50)
                            .background(Circle().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.94))
                }
                .padding(.horizontal, pad + 8)
                .padding(.top, 16)

                Spacer(minLength: player.shouldShowGlobalMiniBar ? 92 : 28)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 4. 音乐库 (Coda Library: Aggregate Header + Favorites + Cloud/Local Playlists + NAS + Recents)

    var libraryScroll: some View {
        let totalPlaylists = store.cloudPlaylists.count + store.playlists.count
        let segs = ["我喜欢", totalPlaylists > 0 ? "歌单 (\(totalPlaylists))" : "歌单", "个人 NAS", "最近"]
        let cloudLiked = store.cloudPlaylists.first(where: { $0.playCountText == "红心" || $0.name.contains("我喜欢") })

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Coda compact library top header bar: segment pills + quick round actions
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(segs.indices, id: \.self) { i in
                                let on = librarySegment == i
                                Button { librarySegment = i } label: {
                                    Text(segs[i])
                                        .font(.system(size: 13.5, weight: on ? .semibold : .medium))
                                        .foregroundStyle(on ? CodaTheme.onPrimaryCTA(scheme) : CodaTheme.secondary(scheme))
                                        .padding(.horizontal, 14)
                                        .frame(height: 32)
                                        .background(Capsule().fill(on ? CodaTheme.primaryCTA(scheme) : CodaTheme.fill(scheme)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if librarySegment == 1 {
                        if store.hasAnyLoggedInSource {
                            Button {
                                Task {
                                    let count = await store.syncCloudPlaylists()
                                    showToast(count > 0 ? "已同步 \(count) 个云端歌单" : "未拉取到云端歌单，请检查登录状态")
                                }
                            } label: {
                                if store.syncingCloudPlaylists {
                                    ProgressView().scaleEffect(0.75).frame(width: 32, height: 32)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(CodaTheme.accent)
                                        .frame(width: 32, height: 32)
                                        .background(Circle().fill(CodaTheme.fill(scheme)))
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("同步账号云端歌单")
                        }
                        Button { showNewPlaylistAlert = true } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(CodaTheme.fg(scheme))
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(CodaTheme.fill(scheme)))
                        }
                        .buttonStyle(.plain)
                    }

                    Button { Router.push(.musicSettings) } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(.plain)
                }

                if librarySegment == 0 {
                    // Coda Signature "我喜欢的音乐" Cover Hero Row
                    if let liked = cloudLiked {
                        Button { Router.push(.musicPlaylist(liked)) } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    if !liked.displayCoverURL.isEmpty {
                                        YMCoverImage(url: liked.displayCoverURL, corner: 14)
                                            .frame(width: 60, height: 60)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .fill(Color.black.opacity(0.28))
                                            )
                                    } else {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(CodaTheme.heartGradient)
                                            .frame(width: 60, height: 60)
                                    }
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(liked.name)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(CodaTheme.fg(scheme))
                                            .lineLimit(1)
                                        Text("云端红心")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(CodaTheme.heart))
                                    }
                                    Text(liked.subtitle)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(CodaTheme.secondary(scheme))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(CodaTheme.tertiary(scheme))
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(CodaTheme.subtleFill(scheme))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.6)
                                    )
                            )
                        }
                        .buttonStyle(PressScale(scale: 0.985))
                    }

                    if store.favorites.isEmpty {
                        if cloudLiked == nil {
                            emptyHint("还没有收藏歌曲，在播放页点小红心或排行榜收藏")
                        } else {
                            Text("本机收藏为空，在播放页点红心可离线收藏到本机")
                                .font(.system(size: 13))
                                .foregroundStyle(CodaTheme.secondary(scheme))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 20)
                        }
                    } else {
                        codaResponsiveTrackList(store.favorites)
                    }
                } else if librarySegment == 1 {
                    let q = playlistQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    let filteredCloud = q.isEmpty
                        ? store.cloudPlaylists
                        : store.cloudPlaylists.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q) }
                    let filteredLocal = q.isEmpty
                        ? store.playlists
                        : store.playlists.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.tracks.contains { $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) } }

                    // Coda inline playlist search bar
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                        TextField("搜索歌单名称或包含歌曲…", text: $playlistQuery)
                            .font(.system(size: 14))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                        if !playlistQuery.isEmpty {
                            Button { playlistQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(CodaTheme.tertiary(scheme))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(Capsule().fill(CodaTheme.fill(scheme)))

                    // 1) Synced Account Cloud Playlists
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("账号云端歌单（\(filteredCloud.count)）")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(CodaTheme.fg(scheme))
                            Spacer()
                            if store.hasAnyLoggedInSource {
                                Button {
                                    Task {
                                        let count = await store.syncCloudPlaylists()
                                        showToast(count > 0 ? "已同步 \(count) 个云端歌单" : "暂未获取到云端歌单")
                                    }
                                } label: {
                                    Text(store.syncingCloudPlaylists ? "同步中…" : "立即同步")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(CodaTheme.accent)
                                }
                                .buttonStyle(.plain)
                            } else {
                                Button("登录同步 ›") { Router.push(.musicSettings) }
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(CodaTheme.accent)
                                    .buttonStyle(.plain)
                            }
                        }

                        if filteredCloud.isEmpty {
                            Text(!q.isEmpty
                                ? "未找到匹配「\(q)」的云端歌单"
                                : (store.hasAnyLoggedInSource
                                    ? (store.syncingCloudPlaylists ? "正在直连同步你的云端歌单…" : "点右上角「立即同步」拉取已登录账号的云端歌单")
                                    : "在已安装的音乐插件中登录账号后自动同步云端歌单"))
                                .font(.system(size: 13))
                                .foregroundStyle(CodaTheme.secondary(scheme))
                                .padding(.vertical, 8)
                        } else {
                            let cols = isWideLayout ? 2 : 1
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols), spacing: 10) {
                                ForEach(filteredCloud) { pl in
                                    codaLibraryPlaylistRow(pl, isLocal: false)
                                }
                            }
                        }
                    }

                    // 2) Local Playlists
                    VStack(alignment: .leading, spacing: 12) {
                        Text("本机歌单（\(filteredLocal.count)）")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                        if filteredLocal.isEmpty {
                            Text(!q.isEmpty ? "未找到匹配「\(q)」的本机歌单" : "暂无本机歌单，点右上角 + 新建，或在歌单/榜单页一键「克隆歌单」")
                                .font(.system(size: 13))
                                .foregroundStyle(CodaTheme.secondary(scheme))
                                .padding(.vertical, 8)
                        } else {
                            let cols = isWideLayout ? 2 : 1
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols), spacing: 10) {
                                ForEach(filteredLocal) { pl in
                                    codaLibraryPlaylistRow(pl, isLocal: true)
                                }
                            }
                        }
                    }
                } else if librarySegment == 2 {
                    if store.nasTracks.isEmpty {
                        VStack(spacing: 12) {
                            emptyHint("尚未直连个人 NAS 曲库（支持 Navidrome / Emby / 飞牛音乐）")
                            Button("添加个人 NAS 直连") { showAddNASSheet = true }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                                .padding(.horizontal, 20)
                                .frame(height: 40)
                                .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                        }
                    } else {
                        codaResponsiveTrackList(store.nasTracks)
                    }
                } else {
                    if store.recents.isEmpty {
                        emptyHint("还没有听歌记录")
                    } else {
                        codaResponsiveTrackList(store.recents)
                    }
                }
            }
            .padding(.horizontal, pad)
            .padding(.top, 8)
            .padding(.bottom, player.hasActiveSession ? 176 : 112)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            if store.hasAnyLoggedInSource {
                _ = await store.syncCloudPlaylists()
            }
        }
    }

    @ViewBuilder
    private func codaResponsiveTrackList(_ tracks: [MusicTrack]) -> some View {
        if isWideLayout && layout.width >= 860 {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 28),
                    GridItem(.flexible(), spacing: 28),
                ],
                spacing: 0
            ) {
                ForEach(tracks) { t in
                    MusicTrackRow(track: t, isCurrent: player.currentTrack?.id == t.id) {
                        player.play(track: t, in: tracks)
                    }
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(tracks) { t in
                    MusicTrackRow(track: t, isCurrent: player.currentTrack?.id == t.id) {
                        player.play(track: t, in: tracks)
                    }
                }
            }
        }
    }

    private func codaLibraryPlaylistRow(_ pl: MusicPlaylist, isLocal: Bool) -> some View {
        Button { Router.push(.musicPlaylist(pl)) } label: {
            HStack(spacing: 12) {
                ZStack {
                    YMCoverImage(url: pl.displayCoverURL, corner: 12)
                        .frame(width: 56, height: 56)
                    if pl.playCountText == "红心" {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.black.opacity(0.28))
                            .frame(width: 56, height: 56)
                        Image(systemName: "heart.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(pl.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(CodaTheme.fg(scheme))
                        .lineLimit(1)
                    Text(isLocal ? "\(pl.tracks.count) 首 · 本机存储" : pl.subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if !isLocal, let src = pl.source {
                    Text(src.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(CodaTheme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(CodaTheme.accent.opacity(0.11)))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CodaTheme.tertiary(scheme))
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(CodaTheme.subtleFill(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.6)
                    )
            )
        }
        .buttonStyle(PressScale(scale: 0.985))
    }

    // MARK: - 5. 音源 (Preserved Compatibility View)

    var sourcesScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("本机直连音源与容错顺位")
                            .font(.system(size: 15.5, weight: .bold))
                        Spacer()
                        Text("零服务端 · 点序号置顶")
                            .font(.system(size: 11.5))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                    }
                    ForEach(Array(store.sourcePrefs.enumerated()), id: \.element.id) { idx, pref in
                        HStack(spacing: 10) {
                            Button { store.promoteSource(pref.id) } label: {
                                Text("\(idx + 1)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(idx == 0 ? CodaTheme.onAccent(scheme) : CodaTheme.fg(scheme))
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(idx == 0 ? CodaTheme.accent : CodaTheme.fill(scheme)))
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(pref.kind.fullName).font(.system(size: 14, weight: .semibold))
                                Text(pref.customCookie != nil ? "已配置本机 Cookie" : "客户端公开接口直解")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(CodaTheme.secondary(scheme))
                            }
                            Spacer()
                            if pref.kind == .netease {
                                Button("Cookie") {
                                    cookieDraft = pref.customCookie ?? ""
                                    editingCookieSource = pref
                                }
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(CodaTheme.accent)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .background(Capsule().fill(CodaTheme.accent.opacity(0.12)))
                                .buttonStyle(.plain)
                            }
                            Toggle("", isOn: Binding(
                                get: { pref.enabled },
                                set: { _ in store.toggleSource(pref.id) }
                            ))
                            .labelsHidden()
                            .tint(CodaTheme.accent)
                        }
                        if idx < store.sourcePrefs.count - 1 {
                            Divider().overlay(CodaTheme.divider(scheme))
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CodaTheme.subtleFill(scheme)))

                VStack(alignment: .leading, spacing: 12) {
                    Text("歌词补全与容错").font(.system(size: 15.5, weight: .bold))
                    Toggle("版权受限自动跨源容错换源", isOn: $store.settings.autoFallback)
                        .font(.system(size: 14))
                        .tint(CodaTheme.accent)
                    Toggle("LRCLIB 公网同步歌词兜底", isOn: $store.settings.lrclibEnabled)
                        .font(.system(size: 14))
                        .tint(CodaTheme.accent)
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CodaTheme.subtleFill(scheme)))

                VStack(alignment: .leading, spacing: 10) {
                    Text("看视频 / 听书中断后恢复音乐").font(.system(size: 15.5, weight: .bold))
                    HStack(spacing: 8) {
                        ForEach(MusicResumePolicy.allCases) { p in
                            let on = arbiter.resumePolicy == p
                            Button { arbiter.resumePolicy = p } label: {
                                Text(p.label)
                                    .font(.system(size: 12.5, weight: on ? .semibold : .medium))
                                    .foregroundStyle(on ? CodaTheme.onPrimaryCTA(scheme) : CodaTheme.secondary(scheme))
                                    .frame(maxWidth: .infinity, minHeight: 34)
                                    .background(Capsule().fill(on ? CodaTheme.primaryCTA(scheme) : CodaTheme.fill(scheme)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text(arbiter.resumePolicy.detail + "（拔出耳机永远不自动恢复）")
                        .font(.system(size: 11.5))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CodaTheme.subtleFill(scheme)))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("个人 NAS 纯前端直连").font(.system(size: 15.5, weight: .bold))
                        Spacer()
                        Button("+ 添加") { showAddNASSheet = true }
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(CodaTheme.accent)
                    }
                    if store.nasConfigs.isEmpty {
                        Text("支持 Navidrome (Subsonic)、Emby / Jellyfin、飞牛音乐 (fnOS)，直连家庭曲库无损原流。")
                            .font(.system(size: 12))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                    } else {
                        ForEach(store.nasConfigs) { cfg in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(cfg.name) · \(cfg.kind.label)").font(.system(size: 14, weight: .semibold))
                                    Text(cfg.serverURL).font(.system(size: 11.5)).foregroundStyle(CodaTheme.secondary(scheme)).lineLimit(1)
                                }
                                Spacer()
                                Button("同步") {
                                    Task {
                                        let tracks = await MusicProviderHub.shared.fetchNASTracks(config: cfg)
                                        store.setNASTracks(tracks, for: cfg.id)
                                        showToast(tracks.isEmpty ? "未能连接 \(cfg.name)，请检查地址与账号" : "已加载 \(tracks.count) 首 NAS 曲目")
                                    }
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(CodaTheme.accent)
                                Button(role: .destructive) { store.removeNAS(id: cfg.id) } label: {
                                    Image(systemName: "trash").font(.system(size: 13))
                                }
                                .padding(.leading, 8)
                            }
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CodaTheme.subtleFill(scheme)))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("本机离线缓存与备份").font(.system(size: 15.5, weight: .bold))
                        Spacer()
                        Button("清空缓存") {
                            store.clearCache()
                            showToast("已清空本机音频缓存")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                    }
                    let mb = Double(store.cacheBytes) / 1_048_576.0
                    Text(String(format: "已缓存 %.1f MB（%d 首）· 歌单/收藏/NAS 配置自动随 .idjbackup 与 WebDAV 同步", mb, store.cachedCount))
                        .font(.system(size: 12))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CodaTheme.subtleFill(scheme)))
            }
            .padding(.horizontal, pad)
            .padding(.top, 8)
            .padding(.bottom, player.hasActiveSession ? 176 : 112)
        }
    }

    func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13.5))
            .foregroundStyle(CodaTheme.secondary(scheme))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
    }

    func reloadCharts(force: Bool) async {
        syncChartPlatformWithEnabledSources()
        let plugins = catalogSources
        if plugins.isEmpty {
            charts = []
            dailyTracks = []
            dailyIsPersonalized = false
            recommendedPlaylists = []
            recPlaylistsPersonalized = false
            fmTracks = []
            fmIsPersonalized = false
            return
        }
        loadingCharts = true
        defer { loadingCharts = false }
        let targetPID = (chartPluginID != nil && plugins.contains { $0.id == chartPluginID }) ? chartPluginID : (plugins.count == 1 ? plugins.first?.id : nil)
        async let chartsTask = MusicProviderHub.shared.fetchCharts(for: nil, enabledSources: [.plugin], forceRefresh: force, pluginID: targetPID)
        async let dailyTask = MusicProviderHub.shared.fetchDailyRecommendations(cookies: [:], enabledSources: [.plugin], forceRefresh: force)
        async let recPlTask = MusicProviderHub.shared.fetchRecommendedPlaylists(cookies: [:], enabledSources: [.plugin], forceRefresh: force)
        async let fmTask = MusicProviderHub.shared.fetchPersonalFM(cookies: [:], enabledSources: [.plugin])
        let (fetched, dailyRes, recRes, fmRes) = await (chartsTask, dailyTask, recPlTask, fmTask)
        let allowSet = Set(plugins.map(\.id))
        charts = fetched.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
        dailyTracks = dailyRes.tracks.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
        dailyIsPersonalized = dailyRes.isPersonalized && !dailyTracks.isEmpty
        recommendedPlaylists = recRes.playlists.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
        recPlaylistsPersonalized = recRes.isPersonalized && !recommendedPlaylists.isEmpty
        fmTracks = fmRes.tracks.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
        fmIsPersonalized = fmRes.isPersonalized && !fmTracks.isEmpty
        fmSourceLabel = fmRes.sourceLabel
        if store.hasAnyLoggedInSource && (force || store.cloudPlaylists.isEmpty) {
            _ = await store.syncCloudPlaylists()
        }
    }

    func runSearch() async {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchResults = []
            searchPlaylists = []
            return
        }
        searching = true
        defer { searching = false }
        async let tracksTask = MusicProviderHub.shared.search(
            query: q,
            enabledSources: store.enabledOnlineSources,
            nasConfigs: store.nasConfigs
        )
        async let playlistsTask = MusicProviderHub.shared.searchPlaylists(query: q, limit: 16)
        let (tracks, playlists) = await (tracksTask, playlistsTask)
        searchResults = tracks
        searchPlaylists = playlists
    }

    func showToast(_ msg: String) {
        withAnimation(DS.motion(.easeOut(duration: 0.2), reduce: reduceMotion)) { toastText = msg }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation(DS.motion(.easeIn(duration: 0.2), reduce: reduceMotion)) {
                if toastText == msg { toastText = nil }
            }
        }
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
