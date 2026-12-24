import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @State private var urlText = ""
    @State private var showImport = false
    @State private var playing: PlayItem?
    @State private var errorText = ""
    @State private var showError = false

    var body: some View {
        NavigationStack {
            List {
                Section {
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

                    Button {
                        showImport = true
                    } label: {
                        Label("导入 m3u / m3u8 频道列表", systemImage: "list.bullet.rectangle")
                            .font(.footnote)
                    }
                } header: {
                    Text("视频源")
                } footer: {
                    Text("支持 HLS 直播流（.m3u8）、mp4、mov 等系统原生可解格式。地址需带 http:// 或 https://。")
                }

                if !store.playlist.isEmpty {
                    Section {
                        ForEach(store.playlist) { item in
                            Button {
                                open(item)
                            } label: {
                                rowView(item)
                            }
                        }
                    } header: {
                        Text(store.playlistName.isEmpty
                             ? "频道列表（\(store.playlist.count)）"
                             : "\(store.playlistName)（\(store.playlist.count)）")
                    }
                }

                Section {
                    if store.history.isEmpty {
                        Text("还没有播放记录")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.history) { item in
                        Button {
                            open(item)
                        } label: {
                            rowView(item)
                        }
                    }
                    .onDelete { store.removeHistory(at: $0) }
                } header: {
                    Text("历史记录")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("影音播放")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("清空历史记录", role: .destructive) { store.clearHistory() }
                        if !store.playlist.isEmpty {
                            Button("清空频道列表", role: .destructive) { store.removePlaylist() }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showImport) {
                ImportView()
            }
            .fullScreenCover(item: $playing) { item in
                PlayerScreen(item: item)
            }
            .alert("地址无法播放", isPresented: $showError) {
                Button("好", role: .cancel) { }
            } message: {
                Text(errorText)
            }
        }
    }

    private func rowView(_ item: PlayItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "play.circle.fill")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(item.url)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private func open(_ item: PlayItem) {
        store.addHistory(item)
        playing = item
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
        open(item)
        urlText = ""
    }
}
