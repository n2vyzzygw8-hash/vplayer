import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 从复制文本里提取可用的 http/https 地址：
/// 去掉零宽字符、首尾空格、复制时带进来的中文说明/括号标点；没写协议时自动补 https://
enum URLSanitizer {
    static func extract(_ raw: String) -> URL? {
        let invisible: Set<UInt32> = [0x200B, 0x200C, 0x200D, 0x200E, 0x200F, 0xFEFF]
        var s = String(raw.unicodeScalars.filter {
            $0.value >= 0x20 && !invisible.contains($0.value)
        })
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        if let u = URL(string: s), let scheme = u.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return u
        }
        // 从“地址 + 中文说明”这类混杂文本里抠出链接
        if let r = s.range(of: #"https?://[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+"#,
                           options: .regularExpression) {
            var found = String(s[r])
            while let last = found.last, ".,;:)）]】」'\"".contains(last) {
                found.removeLast()
            }
            if let u = URL(string: found) { return u }
        }
        // 只复制了域名/路径的情况
        if !s.contains(" ") && !s.contains("，") && !s.contains("。"),
           let u = URL(string: "https://" + s) {
            return u
        }
        return nil
    }

    /// 是不是 m3u 频道列表（.m3u，而非 .m3u8 单路流）
    static func isPlaylist(_ url: URL) -> Bool {
        let p = url.path.lowercased()
        return p.hasSuffix(".m3u") || p.contains(".m3u?")
    }
}

struct PlaySession: Identifiable {
    let id = UUID()
    let items: [PlayItem]
    let start: Int
}

struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var epg = EPGStore.shared

    @State private var query = ""
    @State private var showSearch = false
    @State private var selected = "全部"
    @State private var session: PlaySession?
    @State private var showImportURL = false
    @State private var importInitial: String?
    @State private var showFilePicker = false
    @State private var toast = ""
    @State private var showToast = false
    @State private var toastToken = 0
    @State private var errorText = ""
    @State private var showError = false

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var importTypes: [UTType] {
        var types: [UTType] = [.plainText, .text]
        if let m3u = UTType(filenameExtension: "m3u") { types.insert(m3u, at: 0) }
        if let m3u8 = UTType(filenameExtension: "m3u8") { types.insert(m3u8, at: 0) }
        return types
    }

    private var sections: [GroupSection] {
        store.groups.compactMap { name -> GroupSection? in
            let items = store.items(in: name, query: query)
            return items.isEmpty ? nil : GroupSection(name: name, items: items)
        }
    }

    private var currentItems: [PlayItem] {
        if selected == "全部" { return store.activeItems }
        if selected == "收藏" { return store.match(store.favorites, query: query) }
        if selected == "历史" { return store.match(store.history, query: query) }
        return store.items(in: selected, query: query)
    }

    private var continueItems: [PlayItem] {
        Array(store.history.filter { store.position(for: $0) > 5 }.prefix(6))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                if showSearch { searchField }
                selectionBar
                content
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationBarHidden(true)
            .onAppear { EPGStore.shared.load(items: store.activeItems) }
            .sheet(isPresented: $showImportURL, onDismiss: { importInitial = nil }) {
                ImportSheet(initialURL: importInitial, onDone: { count, name in
                    flash("已导入 \(count) 个（\(name)）")
                    selected = "全部"
                })
            }
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: importTypes,
                allowsMultipleSelection: false
            ) { result in
                handleFile(result)
            }
            .fullScreenCover(item: $session) { s in
                PlayerScreen(items: s.items, startIndex: s.start)
                    .environmentObject(store)
            }
            .alert("提示", isPresented: $showError) {
                Button("好", role: .cancel) { }
            } message: {
                Text(errorText)
            }
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("影音播放")
                    .font(.system(size: 25, weight: .bold))
                Text("\(store.activeName) · \(store.activeItems.count) 个频道")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)

            HStack(spacing: 7) {
                circleButton(showSearch ? "xmark" : "magnifyingglass") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showSearch.toggle()
                        if !showSearch { query = "" }
                    }
                }

                Menu {
                    Button {
                        pasteAndPlay()
                    } label: {
                        Label("粘贴地址播放", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        showImportURL = true
                    } label: {
                        Label("导入直播源", systemImage: "link")
                    }
                    Button {
                        showFilePicker = true
                    } label: {
                        Label("从文件导入", systemImage: "folder")
                    }
                } label: {
                    circleIcon("plus")
                }

                Menu {
                    if store.lists.count > 1 {
                        Menu("切换片单") {
                            ForEach(store.lists) { list in
                                Button {
                                    store.activate(list.id)
                                    selected = "全部"
                                    flash("已切到「\(list.name)」")
                                } label: {
                                    Text(list.id == store.activeList?.id ? "✓ \(list.name)" : list.name)
                                }
                            }
                        }
                    }
                    Button("恢复内置直播列表") {
                        let n = store.loadSeed()
                        selected = "全部"
                        flash(n > 0 ? "已恢复直播列表（\(n) 个频道）" : "列表读取失败")
                    }
                    if let act = store.activeList, !act.builtin {
                        Button("移除当前片单", role: .destructive) {
                            store.removeList(act.id)
                            selected = "全部"
                            flash("已移除「\(act.name)」")
                        }
                    }
                    Button("清空历史记录", role: .destructive) {
                        store.clearHistory()
                        selected = "全部"
                        flash("历史记录已清空")
                    }
                } label: {
                    circleIcon("ellipsis")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextField("搜索频道或地址", text: $query)
                .font(.callout)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    /// 进到某个分组后显示返回条；首页保持干净，只留分类卡
    private var selectionBar: some View {
        Group {
            if selected == "全部" {
                EmptyView()
            } else {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.12)) { selected = "全部" }
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                            Text("全部")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 6) {
                        Circle().fill(tintFor(selected)).frame(width: 6, height: 6)
                        Text(chipLabel(selected))
                            .font(.system(size: 14, weight: .semibold))
                        Text("\(currentItems.count)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 4)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
    }

    // MARK: 内容

    private var content: some View {
        ZStack(alignment: .bottom) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    if selected == "全部" {
                        categoryNav
                        if !nowItems.isEmpty {
                            nowSection
                        }
                        if !continueItems.isEmpty {
                            continueSection
                        }
                        if !store.favorites.isEmpty {
                            favoritesSection
                        }
                        if sections.isEmpty {
                            emptyView
                        } else {
                            ForEach(sections) { section in
                                groupSection(section)
                            }
                        }
                    } else if currentItems.isEmpty {
                        emptyView
                    } else {
                        sectionTitle(selected, currentItems.count, showMore: false)
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(currentItems) { item in
                                card(item, group: selected)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 34)
            }

            if showToast {
                Text(toast)
                    .font(.footnote)
                    .foregroundStyle(Color(.systemBackground))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.88), in: Capsule())
                    .padding(.bottom, 18)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: 分类导航（横滑大类卡）

    private var groupCounts: [(String, Int)] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for item in store.activeItems {
            let g = item.group.isEmpty ? "未分组" : item.group
            if counts[g] == nil { order.append(g) }
            counts[g, default: 0] += 1
        }
        return order.map { ($0, counts[$0] ?? 0) }.sorted { $0.1 > $1.1 }
    }

    private var categoryNav: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("全部频道").font(.headline)
                Text("\(groupCounts.count) 类")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    ForEach(groupCounts.indices, id: \.self) { i in
                        categoryCard(groupCounts[i].0, groupCounts[i].1)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 1)
            }
        }
    }

    private func categoryCard(_ name: String, _ count: Int) -> some View {
        let tint = tintFor(name)
        return Button {
            withAnimation(.easeInOut(duration: 0.12)) { selected = name }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: Theme.icon(name, ""))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                Text(chipLabel(name))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.top, 7)

                Text("\(count) 个台")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 10)
            .frame(width: 84, alignment: .leading)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 正在播

    private var nowItems: [PlayItem] {
        guard !epg.programs.isEmpty else { return [] }
        let now = Date()
        var result: [PlayItem] = []
        for item in store.activeItems.prefix(80) {
            if result.count >= 8 { break }
            if epg.current(for: item, at: now) != nil { result.append(item) }
        }
        return result
    }

    private var nowSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 6, height: 6)
                Text("正在播").font(.headline)
                Spacer()
                Text("节目单已更新")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(nowItems) { item in
                        nowCard(item)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func nowCard(_ item: PlayItem) -> some View {
        let tint = tintFor(item.group)
        let program = epg.current(for: item)
        var ratio: Double = 0
        if let program = program {
            let span = program.end.timeIntervalSince(program.start)
            if span > 1 {
                ratio = min(1, max(0, Date().timeIntervalSince(program.start) / span))
            }
        }
        return Button {
            open(item, in: nowItems)
        } label: {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.98), tint.opacity(0.62)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        LinearGradient(
                            colors: [Color.black.opacity(0.02), Color.black.opacity(0.2)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Circle().fill(.white.opacity(0.9)).frame(width: 5, height: 5)
                        Text("直播中")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    Spacer(minLength: 0)
                    Text(item.title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let program = program {
                        Text(program.title)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                            .padding(.top, 2)
                    }
                    Spacer().frame(height: 9)
                    Capsule()
                        .fill(.white.opacity(0.3))
                        .frame(height: 3)
                        .overlay(alignment: .leading) {
                            GeometryReader { geo in
                                Capsule()
                                    .fill(.white)
                                    .frame(width: max(2, geo.size.width * ratio), height: 3)
                            }
                            .frame(height: 3)
                        }
                }
                .padding(13)
            }
            .frame(width: 250, height: 118)
        }
        .buttonStyle(.plain)
    }

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("接着看")
                .font(.headline)
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(continueItems) { item in
                        heroCard(item)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Color.orange).frame(width: 6, height: 6)
                Text("我的收藏").font(.headline)
                Text("\(store.favorites.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.12)) { selected = "收藏" }
                } label: {
                    HStack(spacing: 2) {
                        Text("查看全部").font(.caption)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(store.match(store.favorites, query: query)) { item in
                        card(item, group: item.group)
                            .frame(width: 106)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func groupSection(_ section: GroupSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(section.name, section.items.count, showMore: section.items.count > 6)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(section.items.prefix(6))) { item in
                    card(item, group: section.name)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func sectionTitle(_ name: String, _ count: Int, showMore: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tintFor(name))
                .frame(width: 6, height: 6)
            Text(name).font(.headline)
            Text("\(count)").font(.caption).foregroundStyle(.secondary)
            Spacer()
            if showMore {
                Button {
                    withAnimation(.easeInOut(duration: 0.12)) { selected = name }
                } label: {
                    HStack(spacing: 2) {
                        Text("查看全部").font(.caption)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }

    private func heroLabel(_ item: PlayItem) -> String {
        if let program = EPGStore.shared.current(for: item) {
            return "正在播 · \(program.title)"
        }
        return "继续播放"
    }

    private func heroCard(_ item: PlayItem) -> some View {
        let tint = tintFor(item.group)
        let ratio = store.progress(for: item)
        return Button {
            open(item, in: continueItems)
        } label: {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.95), tint.opacity(0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        LinearGradient(
                            colors: [Color.black.opacity(0.06), Color.black.opacity(0.22)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Circle().fill(.white.opacity(0.92)).frame(width: 5, height: 5)
                        Text(heroLabel(item))
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(item.title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer().frame(height: 10)
                    Capsule()
                        .fill(.white.opacity(0.3))
                        .frame(height: 3)
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white).frame(width: 182 * ratio, height: 3)
                        }
                }
                .padding(11)
            }
            .frame(width: 206, height: 116)
        }
        .buttonStyle(.plain)
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 30))
                .foregroundStyle(.tertiary)
            Text(query.isEmpty ? "这个分类还没有频道" : "没有匹配「\(query)」的频道")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private func card(_ item: PlayItem, group: String) -> some View {
        let tint = tintFor(group.isEmpty ? item.group : group)
        return Button {
            open(item, in: currentItems)
        } label: {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.systemBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.primary.opacity(0.05), lineWidth: 1)
                    )
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(tint.opacity(0.85))
                            .frame(height: 3)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(spacing: 5) {
                    ChannelLogo(item: item, tint: tint, side: 29, corner: 9)
                    Text(item.title)
                        .font(.system(size: 11))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.82)
                }
                .padding(.horizontal, 6)
                .padding(.top, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if item.lineCount > 1 {
                    HStack {
                        Text("\(item.lineCount) 线")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background(Color.green.opacity(0.9), in: Capsule())
                            .padding(4)
                        Spacer()
                    }
                }

                if store.isFailed(item) {
                    HStack {
                        Spacer()
                        Text("失效")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.red, in: Capsule())
                            .padding(5)
                    }
                } else if store.isFavorite(item) {
                    HStack {
                        Spacer()
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                            .padding(5)
                    }
                }
            }
            .frame(height: 88)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                store.toggleFavorite(item)
                flash(store.isFavorite(item) ? "已收藏" : "已取消收藏")
            } label: {
                Label(store.isFavorite(item) ? "取消收藏" : "收藏", systemImage: "star")
            }
            Button {
                UIPasteboard.general.string = item.url
                flash("地址已复制")
            } label: {
                Label("复制地址", systemImage: "doc.on.doc")
            }
            if selected == "历史" {
                Button(role: .destructive) {
                    store.removeHistory(urls: [item.url])
                    flash("已从历史移除")
                } label: {
                    Label("从历史移除", systemImage: "trash")
                }
            }
        }
    }

    private func iconFor(_ group: String, title: String) -> String {
        if title.contains("电影") || title.contains("影视") { return "film" }
        if title.contains("电视剧") { return "tv.and.mediabox" }
        if title.contains("纪录") { return "camera" }
        if title.contains("新闻") { return "newspaper" }
        if title.contains("体育") { return "sportscourt" }
        if title.contains("少儿") || title.contains("动画") { return "face.smiling" }
        if title.contains("卫视") { return "tv" }
        if title.contains("音乐") { return "music.note" }
        if group.contains("央视") { return "dot.radiowaves.left.and.right" }
        if group.contains("卫视") { return "tv" }
        if group.contains("城市") { return "building.2" }
        if group.contains("影视") { return "film" }
        if group.contains("纪录") { return "camera" }
        if group.contains("少儿") { return "face.smiling" }
        if group.contains("体育") { return "sportscourt" }
        if group.contains("港澳") { return "globe.asia.australia" }
        if group.contains("国际") { return "globe" }
        return "play.rectangle"
    }

    // MARK: 小部件

    private func circleButton(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            circleIcon(name)
        }
        .buttonStyle(.plain)
    }

    private func circleIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 32, height: 32)
            .background(Color(.secondarySystemGroupedBackground), in: Circle())
    }

    private func tintFor(_ group: String) -> Color {
        if group.contains("央视直播") { return .red }
        if group.contains("央视") { return .red }
        if group.contains("卫视") { return .blue }
        if group.contains("城市") { return .green }
        if group.contains("影视") { return .purple }
        if group.contains("纪录") { return .teal }
        if group.contains("少儿") { return .orange }
        if group.contains("体育") { return .indigo }
        if group.contains("港澳") { return .pink }
        if group.contains("国际") { return .gray }
        return .blue
    }

    private func chipLabel(_ name: String) -> String {
        if let cut = name.firstIndex(of: "（") {
            return String(name[..<cut])
        }
        return name
    }

    // MARK: 动作

    private func open(_ item: PlayItem, in list: [PlayItem]) {
        store.touch(item)
        let start = list.firstIndex(where: { $0.url == item.url }) ?? 0
        session = PlaySession(items: list, start: start)
    }

    private func pasteAndPlay() {
        guard let s = UIPasteboard.general.string, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorText = "剪贴板里没有可用的地址"
            showError = true
            return
        }
        guard let url = URLSanitizer.extract(s) else {
            errorText = "剪贴板里没识别到 http/https 地址，复制时请只保留链接本身"
            showError = true
            return
        }
        // .m3u 是频道列表，不是单路视频：直接走导入
        if URLSanitizer.isPlaylist(url) {
            importInitial = url.absoluteString
            showImportURL = true
            return
        }
        var name = url.lastPathComponent
        if name.isEmpty || name.contains("?") { name = url.host ?? url.absoluteString }
        let item = PlayItem(title: name, url: url.absoluteString)
        open(item, in: [item])
    }

    private func handleFile(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            errorText = err.localizedDescription
            showError = true
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            var content: String?
            if let s = try? String(contentsOf: url, encoding: .utf8) {
                content = s
            } else if let data = try? Data(contentsOf: url), let s = String(data: data, encoding: .utf8) {
                content = s
            }
            guard let text = content else {
                errorText = "文件读取失败，可能不是文本格式"
                showError = true
                return
            }
            let items = PlaylistParser.parse(text, baseURL: url)
            if items.isEmpty {
                errorText = "文件里没解析到频道，确认是不是 m3u/m3u8 列表"
                showError = true
            } else {
                store.addList(name: url.lastPathComponent, items: items)
                selected = "全部"
                flash("已导入 \(items.count) 个（\(url.lastPathComponent)）")
            }
        }
    }

    private func flash(_ text: String) {
        toast = text
        toastToken += 1
        let token = toastToken
        withAnimation(.easeInOut(duration: 0.15)) { showToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if token == toastToken {
                withAnimation(.easeInOut(duration: 0.2)) { showToast = false }
            }
        }
    }
}
