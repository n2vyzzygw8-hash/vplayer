import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PlaySession: Identifiable {
    let id = UUID()
    let items: [PlayItem]
    let start: Int
}

struct HomeView: View {
    @EnvironmentObject private var store: AppStore

    @State private var urlText = ""
    @State private var query = ""
    @State private var showImportURL = false
    @State private var showFilePicker = false
    @State private var session: PlaySession?
    @State private var status = ""
    @State private var errorText = ""
    @State private var showError = false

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

    private var favoriteItems: [PlayItem] {
        store.match(store.favorites, query: query)
    }

    private var historyItems: [PlayItem] {
        store.match(store.history, query: query)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    inputBlock
                } header: {
                    Text("视频源")
                } footer: {
                    Text(status.isEmpty
                         ? "当前片单「\(store.activeName)」共 \(store.activeItems.count) 个 · 支持 m3u8 直播、mp4/mov 点播"
                         : status)
                }

                if !favoriteItems.isEmpty {
                    Section {
                        ForEach(favoriteItems) { item in
                            row(item, in: favoriteItems)
                        }
                    } header: {
                        Text("收藏（\(favoriteItems.count)）")
                    }
                }

                ForEach(sections) { section in
                    Section {
                        ForEach(section.items) { item in
                            row(item, in: section.items)
                        }
                    } header: {
                        Text("\(section.name)（\(section.items.count)）")
                    }
                }

                Section {
                    if historyItems.isEmpty {
                        Text("还没有播放记录")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(historyItems) { item in
                        row(item, in: historyItems)
                    }
                    .onDelete { offsets in
                        let urls = Set(offsets.map { historyItems[$0].url })
                        store.removeHistory(urls: urls)
                    }
                } header: {
                    Text("历史记录")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("影音播放")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索频道或地址")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        if store.lists.count > 1 {
                            Menu("切换片单") {
                                ForEach(store.lists) { list in
                                    Button {
                                        store.activate(list.id)
                                        status = "已切到「\(list.name)」（\(list.items.count) 个）"
                                    } label: {
                                        Text(list.id == store.activeList?.id ? "✓ \(list.name)" : list.name)
                                    }
                                }
                            }
                        }
                        Button("恢复内置频道") {
                            let n = store.loadSeed()
                            status = n > 0 ? "已恢复内置频道（\(n) 个）" : "内置频道读取失败"
                        }
                        if let act = store.activeList, !act.builtin {
                            Button("移除当前片单", role: .destructive) {
                                store.removeList(act.id)
                                status = "已移除「\(act.name)」"
                            }
                        }
                        Button("清空历史记录", role: .destructive) {
                            store.clearHistory()
                            status = "历史记录已清空"
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showImportURL) {
                ImportURLView(onDone: { count, name in
                    status = "已导入 \(count) 个频道（\(name)）"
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

    // MARK: - 组件

    private var inputBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("粘贴视频地址，如 https://.../index.m3u8", text: $urlText, axis: .vertical)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .lineLimit(1...3)
                .font(.callout)

            HStack(spacing: 10) {
                Button(action: pasteAndPlay) {
                    Label("粘贴播放", systemImage: "doc.on.clipboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button(action: playTyped) {
                    Label("播放", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }

            HStack(spacing: 10) {
                Button {
                    showImportURL = true
                } label: {
                    Label("从网址导入列表", systemImage: "link")
                        .font(.footnote)
                }
                Spacer()
                Button {
                    showFilePicker = true
                } label: {
                    Label("从文件导入", systemImage: "folder")
                        .font(.footnote)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func row(_ item: PlayItem, in list: [PlayItem]) -> some View {
        HStack(spacing: 10) {
            Button {
                open(item, in: list)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.title)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if store.isFailed(item) {
                                Text("失效")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.red.opacity(0.14))
                                    .foregroundStyle(.red)
                                    .clipShape(Capsule())
                            }
                        }
                        Text(item.url)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                store.toggleFavorite(item)
            } label: {
                Image(systemName: store.isFavorite(item) ? "star.fill" : "star")
                    .font(.footnote)
                    .foregroundStyle(store.isFavorite(item) ? Color.orange : Color.secondary)
            }
            .buttonStyle(.borderless)
        }
    }

    // MARK: - 动作

    private func open(_ item: PlayItem, in list: [PlayItem]) {
        store.touch(item)
        let start = list.firstIndex(where: { $0.url == item.url }) ?? 0
        session = PlaySession(items: list, start: start)
    }

    private func pasteAndPlay() {
        if let s = UIPasteboard.general.string {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                urlText = trimmed
                playTyped()
                return
            }
        }
        errorText = "剪贴板里没有可用的地址"
        showError = true
    }

    private func playTyped() {
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            errorText = "请先粘贴或输入视频地址"
            showError = true
            return
        }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            errorText = "地址格式不对，需要以 http:// 或 https:// 开头"
            showError = true
            return
        }
        var name = url.lastPathComponent
        if name.isEmpty || name.contains("?") {
            name = url.host ?? raw
        }
        let item = PlayItem(title: name, url: url.absoluteString)
        open(item, in: [item])
        urlText = ""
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
                status = "已从文件导入 \(items.count) 个频道"
            }
        }
    }
}

// MARK: - 从网址导入

struct ImportURLView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var onDone: (Int, String) -> Void

    @State private var text = ""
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
                    Text("支持 #EXTM3U 格式，会自动按 group-title 分组成频道清单。")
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
                    .disabled(text.isEmpty || loading)

                    if !message.isEmpty {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("导入列表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func load() {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw) else {
            message = "地址格式不对"
            return
        }
        loading = true
        message = ""

        Task {
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 20
                let (data, _) = try await URLSession.shared.data(for: request)
                let content = String(data: data, encoding: .utf8) ?? ""

                if content.contains("#EXTM3U") || content.contains("#EXTINF") {
                    let items = PlaylistParser.parse(content, baseURL: url)
                    await MainActor.run {
                        loading = false
                        if items.isEmpty {
                            message = "列表解析结果为空，可能格式不支持"
                        } else {
                            store.addList(name: url.lastPathComponent, items: items)
                            message = "已导入 \(items.count) 个频道"
                            onDone(items.count, url.lastPathComponent)
                        }
                    }
                } else {
                    await MainActor.run {
                        loading = false
                        message = "这不是列表文件，回首页点「播放」直接打开即可"
                    }
                }
            } catch {
                await MainActor.run {
                    loading = false
                    message = "加载失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
