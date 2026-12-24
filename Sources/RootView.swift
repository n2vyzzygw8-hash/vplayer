import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 底部三页

struct RootView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("首页", systemImage: "house.fill") }

            ChannelsView()
                .tabItem { Label("频道", systemImage: "tv.fill") }

            NavigationStack { WebPage() }
                .tabItem { Label("网页", systemImage: "safari.fill") }

            ProfileView()
                .tabItem { Label("我的", systemImage: "person.fill") }
        }
        .tint(.primary)
    }
}

// MARK: - 配色 / 图标

enum Theme {
    static func tint(_ group: String) -> Color {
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

    /// 组名 → 颜色（无组名时按频道名猜）
    static func tint(_ group: String, _ title: String) -> Color {
        if group.isEmpty {
            if title.contains("卫视") { return .blue }
            if title.contains("CCTV") { return .red }
        }
        if group.contains("央视直播") || group.contains("央视") { return .red }
        return tint(group)
    }

    static func icon(_ group: String, _ title: String) -> String {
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
}

// MARK: - 通用卡片

struct ChannelTile: View {
    let item: PlayItem
    var tintColor: Color
    var failed = false
    var favorited = false

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.systemBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.05), lineWidth: 1)
                )
                .overlay(alignment: .top) {
                    Rectangle().fill(tintColor.opacity(0.85)).frame(height: 3)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(spacing: 5) {
                Text(LogoKit.badge(item.title))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tintColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 2)
                    .frame(width: 29, height: 29)
                    .background(tintColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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

            if failed {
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
            } else if favorited {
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
        .contentShape(Rectangle())
    }
}

// MARK: - 频道页：全部频道，快速找台

struct ChannelsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var query = ""
    @State private var selected = "全部"
    @State private var session: PlaySession?

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var chips: [String] {
        ["全部"] + store.groups
    }

    private var shown: [PlayItem] {
        if selected == "全部" {
            return store.match(store.activeItems, query: query)
        }
        return store.items(in: selected, query: query)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("全部频道")
                        .font(.system(size: 25, weight: .bold))
                    Text("\(shown.count) 个 · 共 \(store.activeItems.count) 个")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("搜频道名", text: $query)
                        .font(.system(size: 15))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 16)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(chips, id: \.self) { name in
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) { selected = name }
                            } label: {
                                Text(shortName(name))
                                    .font(.system(size: 14, weight: selected == name ? .semibold : .regular))
                                    .foregroundStyle(selected == name ? Color(.systemBackground) : Color.primary)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule().fill(selected == name ? Color.primary : Color(.systemBackground))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.vertical, 10)

                ScrollView(showsIndicators: false) {
                    if shown.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 30))
                                .foregroundStyle(.quaternary)
                            Text("没有匹配的频道").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                    } else {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(shown) { item in
                                Button {
                                    open(item)
                                } label: {
                                    ChannelTile(
                                        item: item,
                                        tintColor: Theme.tint(item.group, item.title),
                                        failed: store.isFailed(item),
                                        favorited: store.isFavorite(item)
                                    )
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        store.toggleFavorite(item)
                                    } label: {
                                        Label(store.isFavorite(item) ? "取消收藏" : "收藏", systemImage: "star")
                                    }
                                    Button {
                                        UIPasteboard.general.string = item.url
                                    } label: {
                                        Label("复制地址", systemImage: "doc.on.doc")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 20)
                    }
                }
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationBarHidden(true)
            .onAppear { EPGStore.shared.load(items: store.activeItems) }
            .fullScreenCover(item: $session) { s in
                PlayerScreen(items: s.items, startIndex: s.start)
                    .environmentObject(store)
            }
        }
    }

    private func shortName(_ name: String) -> String {
        if let r = name.range(of: "（") { return String(name[..<r.lowerBound]) }
        if let r = name.range(of: "(") { return String(name[..<r.lowerBound]) }
        return name
    }

    private func open(_ item: PlayItem) {
        store.touch(item)
        let list = shown
        let start = list.firstIndex(where: { $0.url == item.url }) ?? 0
        session = PlaySession(items: list, start: start)
    }
}

// MARK: - 我的：片单 + 设置

struct ProfileView: View {
    @EnvironmentObject private var store: AppStore

    @State private var showImportURL = false
    @State private var showCheck = false
    @StateObject private var checker = HealthChecker()
    @State private var toast = ""
    @State private var showToast = false
    @State private var toastToken = 0

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        statsCard
                        libraryCard
                        listsCard
                        actionsCard
                        aboutCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 30)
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
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showImportURL) {
                ImportURLView(initialURL: nil, onDone: { count, name in
                    flash("已导入 \(count) 个（\(name)）")
                })
            }
            .sheet(isPresented: $showCheck) { checkSheet }
        }
    }

    private var statsCard: some View {
        HStack(spacing: 0) {
            statBlock("\(store.activeItems.count)", "频道")
            Divider().frame(height: 30)
            statBlock("\(store.favorites.count)", "收藏")
            Divider().frame(height: 30)
            statBlock("\(store.history.count)", "历史")
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func statBlock(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 20, weight: .bold))
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var libraryCard: some View {
        VStack(spacing: 0) {
            NavigationLink {
                LibraryView(kind: .favorites)
            } label: {
                navRow("我的收藏", "star.fill", "\(store.favorites.count)")
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 48)

            NavigationLink {
                LibraryView(kind: .history)
            } label: {
                navRow("播放历史", "clock.fill", "\(store.history.count)")
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 48)

            NavigationLink {
                LocalVideoPage()
            } label: {
                navRow("本地视频", "film.stack", LocalVideoStore.shared.files.isEmpty ? "" : "\(LocalVideoStore.shared.files.count)")
            }
            .buttonStyle(.plain)
        }
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func navRow(_ title: String, _ icon: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(title).font(.system(size: 15)).foregroundStyle(.primary)
            Spacer()
            Text(value).font(.system(size: 13)).foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.quaternary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private var checkSheet: some View {
        VStack(spacing: 18) {
            Text("频道体检")
                .font(.headline)
                .padding(.top, 24)

            if checker.total > 0 {
                ProgressView(value: checker.total == 0 ? 0 : Double(checker.finished) / Double(checker.total))
                    .tint(.green)
                    .padding(.horizontal, 28)
            } else {
                ProgressView().padding(.top, 4)
            }

            Text(checker.summary.isEmpty ? "准备中…" : checker.summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            if checker.badCount > 0 && !checker.running {
                Text("连不上的频道已经在列表里标红，播放时会自动跳过")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            Spacer()

            Button {
                if checker.running {
                    checker.cancel()
                }
                showCheck = false
            } label: {
                Text(checker.running ? "取消检测" : "关闭")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(Color(.systemBackground))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .presentationDetents([.height(320)])
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private var listsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("片单")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)

            ForEach(store.lists) { list in
                Button {
                    store.activate(list.id)
                    flash("已切到「\(list.name)」")
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: list.builtin ? "shippingbox.fill" : "square.stack.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(list.name)
                                .font(.system(size: 15))
                                .foregroundStyle(.primary)
                            Text("\(list.items.count) 个频道" + (list.builtin ? " · 内置" : ""))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.activeID == list.id {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        if !list.builtin {
                            Button {
                                store.removeList(list.id)
                                flash("已移除「\(list.name)」")
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if list.id != store.lists.last?.id {
                    Divider().padding(.leading, 48)
                }
            }
        }
        .padding(.bottom, 8)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var actionsCard: some View {
        VStack(spacing: 0) {
            row("从链接导入列表", "link") {
                showImportURL = true
            }
            Divider().padding(.leading, 48)
            row("频道体检（找失效台）", "waveform.path.ecg") {
                showCheck = true
                checker.run(items: store.activeItems, store: store)
            }
            Divider().padding(.leading, 48)
            row("刷新节目单", "calendar.badge.clock") {
                EPGStore.shared.load(items: store.activeItems, force: true)
                flash("正在拉取节目单…")
            }
            Divider().padding(.leading, 48)
            row("恢复内置直播列表", "arrow.clockwise") {
                let n = store.loadSeed()
                flash(n > 0 ? "已恢复直播列表（\(n) 个频道）" : "列表读取失败")
            }
            Divider().padding(.leading, 48)
            row("清空播放历史", "clock.arrow.circlepath") {
                store.clearHistory()
                flash("历史记录已清空")
            }
        }
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func row(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                Text(title).font(.system(size: 15)).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.quaternary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("影音播放").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("2.2")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Text("\(store.activeItems.count) 个直播频道 · 节目单 · 网页追剧 · 本地片库 · 频道体检")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func flash(_ text: String) {
        toast = text
        toastToken += 1
        let token = toastToken
        withAnimation(.easeInOut(duration: 0.18)) { showToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            guard token == toastToken else { return }
            withAnimation(.easeInOut(duration: 0.2)) { showToast = false }
        }
    }
}
