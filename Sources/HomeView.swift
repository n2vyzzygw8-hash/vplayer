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

    private var chipNames: [String] {
        var names = ["全部"]
        names.append(contentsOf: store.groups)
        if !store.favorites.isEmpty { names.append("收藏") }
        if !store.history.isEmpty { names.append("历史") }
        return names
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
                chips
                content
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationBarHidden(true)
            .onAppear { EPGStore.shared.load(items: store.activeItems) }
            .sheet(isPresented: $showImportURL, onDismiss: { importInitial = nil }) {
                ImportURLView(initialURL: importInitial, onDone: { count, name in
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
                        Label("从网址导入列表", systemImage: "link")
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

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(chipNames, id: \.self) { name in
                    Button {
                        withAnimation(.easeInOut(duration: 0.12)) { selected = name }
                    } label: {
                        Text(chipLabel(name))
                            .font(.subheadline.weight(selected == name ? .semibold : .regular))
                            .foregroundStyle(selected == name ? Color(.systemBackground) : .primary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(selected == name ? Color.primary : Color(.secondarySystemGroupedBackground))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 1)
        }
        .padding(.bottom, 8)
    }

    // MARK: 内容

    private var content: some View {
        ZStack(alignment: .bottom) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    if selected == "全部" {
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
                Text("我的收藏").font(.headline)
                Text("\(store.favorites.count)").font(.caption).foregroundStyle(.secondary)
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
                    Text(LogoKit.badge(item.title))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 2)
                        .frame(width: 29, height: 29)
                        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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

// MARK: - 从网址导入

struct ImportURLView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var initialURL: String?
    var onDone: (Int, String) -> Void

    @State private var text = ""
    @State private var pasted = ""
    @State private var loading = false
    @State private var message = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://.../playlist.m3u", text: $text, axis: .vertical)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(1...3)
                } header: {
                    Text("列表地址")
                } footer: {
                    Text("支持 #EXTM3U 格式，会按 group-title 自动分组成频道清单，并存为一份独立片单。复制时带上了中文说明也能自动识别。")
                }

                Section {
                    Button {
                        load()
                    } label: {
                        HStack {
                            Text(loading ? "加载中…" : "加载列表")
                            Spacer()
                            if loading { ProgressView() }
                        }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loading)

                    if !message.isEmpty {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextEditor(text: $pasted)
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("或直接粘贴列表内容")
                } footer: {
                    Text("如果手机网络打不开链接（如被运营商拦截），可在 Safari 里打开地址、全选复制内容，粘贴到这里直接解析，无需联网下载。")
                }

                Section {
                    Button {
                        parsePasted()
                    } label: {
                        Text("解析粘贴的内容")
                    }
                    .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loading)
                }
            }
            .navigationTitle("导入列表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if text.isEmpty, let initialURL { text = initialURL }
            }
        }
    }

    private func finishImport(_ items: [PlayItem], name: String) {
        store.addList(name: name, items: items)
        message = "已导入 \(items.count) 个频道"
        onDone(items.count, name)
    }

    private func load() {
        guard let url = URLSanitizer.extract(text) else {
            message = "没识别到有效网址，请确认链接完整（以 http 或 https 开头）"
            return
        }
        loading = true
        message = ""

        Task {
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 20
                request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                let content = String(data: data, encoding: .utf8) ?? ""

                await MainActor.run {
                    loading = false
                    if content.contains("#EXTM3U") || content.contains("#EXTINF") {
                        let items = PlaylistParser.parse(content, baseURL: url)
                        if items.isEmpty {
                            message = "列表解析结果为空，可能格式不支持"
                        } else {
                            let name = url.lastPathComponent.isEmpty ? (url.host ?? "导入列表") : url.lastPathComponent
                            finishImport(items, name: name)
                        }
                    } else if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                        message = "服务器返回 \(http.statusCode)，该地址可能已失效或需要授权。可改用下方粘贴内容，或在 Safari 中打开后用「从文件导入」。"
                    } else {
                        message = "这不是列表文件，若是单个播放地址请回首页用「粘贴地址播放」。"
                    }
                }
            } catch {
                await MainActor.run {
                    loading = false
                    message = "加载失败：\(error.localizedDescription)。可能是当前网络打不开该地址，可改用下方「粘贴列表内容」，或在 Safari 下载后用「从文件导入」。"
                }
            }
        }
    }

    private func parsePasted() {
        let content = pasted
        guard content.contains("#EXTM3U") || content.contains("#EXTINF") else {
            message = "粘贴的内容里没有识别到频道列表（应包含 #EXTINF 行）"
            return
        }
        let items = PlaylistParser.parse(content, baseURL: URL(string: "https://import.local/playlist.m3u")!)
        guard !items.isEmpty else {
            message = "解析结果为空，请确认是完整的 m3u 文本"
            return
        }
        finishImport(items, name: "粘贴的列表")
    }
}
