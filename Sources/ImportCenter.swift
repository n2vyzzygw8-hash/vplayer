import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 拉取远端列表

enum ListFetchError: LocalizedError {
    case badURL
    case notList
    case empty
    case http(Int)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "没识别到有效网址，请确认链接完整（以 http 或 https 开头）"
        case .notList: return "这个地址返回的不是 m3u 列表，单个播放地址请用「粘贴地址播放」"
        case .empty: return "列表里没有解析到频道，可能格式不支持"
        case .http(let code): return "服务器返回 \(code)，该地址可能已失效或需要授权"
        case .network(let msg): return "连不上这个地址（\(msg)）"
        }
    }
}

/// 把错误转成一句中文说明
func describe(_ error: Error) -> String {
    if let e = error as? LocalizedError, let d = e.errorDescription, !d.isEmpty { return d }
    return error.localizedDescription
}

enum ListFetch {
    /// 下载并解析一份 m3u；失败时抛出可读原因
    static func load(_ url: URL) async throws -> [PlayItem] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: request)
        } catch {
            throw ListFetchError.network(error.localizedDescription)
        }
        let data = result.0
        let response = result.1

        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw ListFetchError.http(http.statusCode)
        }

        let content = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        guard content.contains("#EXTM3U") || content.contains("#EXTINF") else {
            throw ListFetchError.notList
        }
        let items = PlaylistParser.parse(content, baseURL: url)
        guard !items.isEmpty else { throw ListFetchError.empty }
        return items
    }

    /// 解析粘贴的文本
    static func parse(text: String) throws -> [PlayItem] {
        guard text.contains("#EXTM3U") || text.contains("#EXTINF") else {
            throw ListFetchError.notList
        }
        let items = PlaylistParser.parse(text, baseURL: URL(string: "https://import.local/playlist.m3u")!)
        guard !items.isEmpty else { throw ListFetchError.empty }
        return items
    }
}

// MARK: - 导入面板

struct ImportSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var initialURL: String?
    var onDone: (Int, String) -> Void

    private enum Mode: String, CaseIterable {
        case link = "链接"
        case paste = "粘贴"
        case file = "文件"
    }

    @State private var mode: Mode = .link
    @State private var linkText = ""
    @State private var pastedText = ""
    @State private var loading = false
    @State private var errorText = ""
    @State private var showFilePicker = false

    // 解析结果 -> 预览后再保存
    @State private var draft: [PlayItem] = []
    @State private var draftName = ""
    @State private var draftSource: String?

    private var fileTypes: [UTType] {
        var types: [UTType] = [.plainText, .text]
        if let m3u = UTType(filenameExtension: "m3u") { types.insert(m3u, at: 0) }
        if let m3u8 = UTType(filenameExtension: "m3u8") { types.insert(m3u8, at: 0) }
        return types
    }

    /// 分组统计，按频道数降序
    private var groupStats: [(String, Int)] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for item in draft {
            let g = item.group.isEmpty ? "未分组" : item.group
            if counts[g] == nil { order.append(g) }
            counts[g, default: 0] += 1
        }
        return order.map { ($0, counts[$0] ?? 0) }.sorted { $0.1 > $1.1 }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    segmented
                    if draft.isEmpty {
                        inputArea
                    } else {
                        previewArea
                    }
                    if !errorText.isEmpty {
                        errorBox
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(draft.isEmpty ? "导入直播源" : "确认导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(draft.isEmpty ? "关闭" : "重来") {
                        if draft.isEmpty { dismiss() } else { resetDraft() }
                    }
                }
            }
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: fileTypes,
                allowsMultipleSelection: false
            ) { result in
                handleFile(result)
            }
            .onAppear {
                if linkText.isEmpty, let seed = initialURL { linkText = seed }
            }
        }
    }

    // MARK: 分段

    private var segmented: some View {
        HStack(spacing: 2) {
            ForEach(Mode.allCases, id: \.rawValue) { m in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        mode = m
                        errorText = ""
                    }
                } label: {
                    Text(m.rawValue)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(mode == m ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(mode == m ? Color(.systemBackground) : Color.clear)
                                .shadow(color: .black.opacity(mode == m ? 0.07 : 0), radius: 2, y: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: 输入

    private var inputArea: some View {
        VStack(spacing: 12) {
            if mode == .link {
                VStack(alignment: .leading, spacing: 8) {
                    Text("列表地址")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("https://.../playlist.m3u", text: $linkText, axis: .vertical)
                        .font(.system(size: 14))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(1...3)
                        .padding(12)
                        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                HStack(spacing: 9) {
                    actionButton("从剪贴板填入", filled: false) {
                        if let s = UIPasteboard.general.string, !s.isEmpty {
                            linkText = s
                            errorText = ""
                        } else {
                            errorText = "剪贴板里没有内容"
                        }
                    }
                    actionButton(loading ? "解析中…" : "开始解析", filled: true) {
                        loadLink()
                    }
                    .disabled(loading)
                }
                hint("支持 m3u / m3u8 列表；复制时带上了中文说明也能自动识别。")
            }

            if mode == .paste {
                VStack(alignment: .leading, spacing: 8) {
                    Text("粘贴列表内容")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextEditor(text: $pastedText)
                        .font(.system(size: 12))
                        .frame(height: 200)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                HStack(spacing: 9) {
                    actionButton("读剪贴板", filled: false) {
                        if let s = UIPasteboard.general.string, !s.isEmpty {
                            pastedText = s
                            errorText = ""
                        } else {
                            errorText = "剪贴板里没有内容"
                        }
                    }
                    actionButton("解析内容", filled: true) {
                        loadPasted()
                    }
                }
                hint("网络打不开地址时用这个：在 Safari 打开列表地址，全选复制后粘到这里，不联网也能解析。")
            }

            if mode == .file {
                VStack(spacing: 12) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("从「文件」里选一个 m3u 文件")
                        .font(.system(size: 14, weight: .medium))
                    Text("也可以用微信/隔空投送先把文件存进「文件」App")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    actionButton("选择文件", filled: true) {
                        showFilePicker = true
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    // MARK: 预览

    private var previewArea: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("解析结果")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("m3u · 已识别")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(draft.count)")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("个频道 / \(groupStats.count) 个分组")
                            .font(.system(size: 13, weight: .semibold))
                        Text(draftSource == nil ? "来源：本地内容" : "来源：\(shortHost(draftSource))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if !groupStats.isEmpty {
                    FlowChips(stats: Array(groupStats.prefix(8)))
                }

                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                    Text("格式有效，可以保存")
                        .font(.system(size: 12))
                }
                .foregroundStyle(.green)
            }
            .padding(14)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                Text("片单名称")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("给这份片单起个名字", text: $draftName)
                    .font(.system(size: 15, weight: .semibold))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Button {
                commit()
            } label: {
                Text("保存并启用（\(draft.count) 个频道）")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(Color(.systemBackground))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.primary, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .padding(.top, 4)

            hint("保存后会作为一份独立片单，原来的片单不动；以后可在「我的 → 片单管理」一键刷新频道。")
        }
    }

    private var errorBox: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.red)
            Text(errorText)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func actionButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(filled ? Color(.systemBackground) : .primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(filled ? Color.primary : Color(.systemBackground))
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: 动作

    private func shortHost(_ raw: String?) -> String {
        guard let raw = raw, let host = URL(string: raw)?.host else { return "本地内容" }
        return host.replacingOccurrences(of: "www.", with: "")
    }

    private func show(draft items: [PlayItem], name: String, source: String?) {
        self.draft = items
        self.draftName = name
        self.draftSource = source
        self.errorText = ""
        self.loading = false
    }

    private func resetDraft() {
        draft = []
        draftName = ""
        draftSource = nil
        errorText = ""
    }

    private func loadLink() {
        guard let url = URLSanitizer.extract(linkText) else {
            errorText = ListFetchError.badURL.errorDescription ?? "地址无效"
            return
        }
        loading = true
        errorText = ""
        let fallbackName = url.lastPathComponent.isEmpty ? (url.host ?? "导入列表") : url.lastPathComponent

        Task {
            do {
                let items = try await ListFetch.load(url)
                await MainActor.run {
                    show(draft: items, name: fallbackName, source: url.absoluteString)
                }
            } catch {
                await MainActor.run {
                    loading = false
                    errorText = describe(error)
                }
            }
        }
    }

    private func loadPasted() {
        do {
            let items = try ListFetch.parse(text: pastedText)
            let name = "粘贴的列表"
            show(draft: items, name: name, source: nil)
        } catch {
            errorText = describe(error)
        }
    }

    private func handleFile(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            errorText = err.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            var content: String?
            if let s = try? String(contentsOf: url, encoding: .utf8) {
                content = s
            } else if let data = try? Data(contentsOf: url),
                      let s = String(data: data, encoding: .utf8) {
                content = s
            }
            guard let text = content else {
                errorText = "文件读取失败，可能不是文本格式"
                return
            }
            do {
                let items = try ListFetch.parse(text: text)
                show(draft: items, name: url.lastPathComponent, source: nil)
            } catch {
                errorText = describe(error)
            }
        }
    }

    private func commit() {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "导入列表" : trimmed
        store.addList(name: name, items: draft, source: draftSource)
        onDone(draft.count, name)
        dismiss()
    }
}

/// 分组分布小标签，自动换行
struct FlowChips: View {
    let stats: [(String, Int)]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row, id: \.self) { label in
                        Text(label)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
    }

    /// 手写换行：每行最多 4 个
    private var rows: [[String]] {
        let labels = stats.map { "\($0.0) \($0.1)" }
        var result: [[String]] = []
        var current: [String] = []
        for label in labels {
            current.append(label)
            if current.count == 4 {
                result.append(current)
                current = []
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

// MARK: - 片单管理

struct ListManagerView: View {
    @EnvironmentObject private var store: AppStore

    @State private var showImport = false
    @State private var toast = ""
    @State private var showToast = false
    @State private var toastToken = 0
    @State private var refreshingID: UUID?
    @State private var renameTarget: SourceList?
    @State private var renameText = ""

    private let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    importCard

                    VStack(alignment: .leading, spacing: 0) {
                        Text("片单")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.top, 14)
                            .padding(.bottom, 6)

                        ForEach(store.lists) { list in
                            row(list)
                            if list.id != store.lists.last?.id {
                                Divider().padding(.leading, 60)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    Text("点一下片单即可切换；有来源地址的片单可以一键刷新频道，收藏和历史不会丢。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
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
        .navigationTitle("片单管理")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showImport) {
            ImportSheet(initialURL: nil, onDone: { count, name in
                flash("已导入 \(count) 个（\(name)）")
            })
        }
        .alert("重命名片单", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("片单名称", text: $renameText)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("保存") {
                if let target = renameTarget {
                    store.renameList(target.id, to: renameText)
                    flash("已重命名")
                }
                renameTarget = nil
            }
        }
    }

    private var importCard: some View {
        Button {
            showImport = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color(.systemBackground))
                    .frame(width: 38, height: 38)
                    .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("导入新直播源")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(Color(.systemBackground))
                    Text("支持 m3u 链接、粘贴文本、本地文件")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            .padding(16)
            .background(Color.primary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func row(_ list: SourceList) -> some View {
        let active = list.id == store.activeID
        return HStack(spacing: 11) {
            Button {
                store.activate(list.id)
                flash("已切到「\(list.name)」")
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: list.builtin ? "tv" : "list.bullet.rectangle")
                        .font(.system(size: 15))
                        .foregroundStyle(active ? Color(.systemBackground) : .primary)
                        .frame(width: 36, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(active ? Color.primary : Color(.secondarySystemGroupedBackground))
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(list.name)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if active {
                                Text("使用中")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            } else if list.builtin {
                                Text("内置")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                        }
                        Text(desc(list))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            if refreshingID == list.id {
                ProgressView().scaleEffect(0.8)
            } else if list.source != nil && !list.builtin {
                Button {
                    refresh(list)
                } label: {
                    Text("刷新")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Menu {
                if list.builtin {
                    Button {
                        let n = store.loadSeed()
                        flash(n > 0 ? "已恢复内置列表（\(n) 个）" : "列表读取失败")
                    } label: {
                        Label("恢复内置列表", systemImage: "arrow.clockwise")
                    }
                } else {
                    Button {
                        renameText = list.name
                        renameTarget = list
                    } label: {
                        Label("重命名", systemImage: "pencil")
                    }
                    if list.source != nil {
                        Button {
                            refresh(list)
                        } label: {
                            Label("按来源刷新", systemImage: "arrow.clockwise")
                        }
                    }
                    Button(role: .destructive) {
                        store.removeList(list.id)
                        flash("已删除「\(list.name)」")
                    } label: {
                        Label("删除片单", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func desc(_ list: SourceList) -> String {
        var parts = ["\(list.items.count) 个频道", list.sourceLabel]
        if let updated = list.updatedAt {
            parts.append(dayFormatter.string(from: updated))
        }
        return parts.joined(separator: " · ")
    }

    private func refresh(_ list: SourceList) {
        guard let raw = list.source, let url = URL(string: raw) else {
            flash("这份片单没有来源地址，无法刷新")
            return
        }
        refreshingID = list.id
        Task {
            do {
                let items = try await ListFetch.load(url)
                await MainActor.run {
                    store.updateList(list.id, items: items)
                    refreshingID = nil
                    flash("已刷新，共 \(items.count) 个频道")
                }
            } catch {
                await MainActor.run {
                    refreshingID = nil
                    flash("刷新失败：\(describe(error))")
                }
            }
        }
    }

    private func flash(_ text: String) {
        toast = text
        toastToken += 1
        let token = toastToken
        withAnimation(.easeInOut(duration: 0.15)) { showToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) {
            if token == toastToken {
                withAnimation(.easeInOut(duration: 0.2)) { showToast = false }
            }
        }
    }
}
