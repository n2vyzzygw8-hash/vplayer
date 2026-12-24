import SwiftUI
import Foundation

struct ImportView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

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
                    Text("支持 #EXTM3U 格式的 m3u / m3u8 列表。地址若本身就是一个视频，会直接加入历史记录。")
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
                            store.setPlaylist(items, name: url.lastPathComponent)
                            message = "已导入 \(items.count) 个频道"
                        }
                    }
                } else {
                    await MainActor.run {
                        loading = false
                        message = "这不是列表文件，回到首页点「播放」直接打开这个地址即可"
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
