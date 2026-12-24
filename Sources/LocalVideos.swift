import SwiftUI
import UniformTypeIdentifiers

struct LocalVideo: Identifiable, Hashable {
    var id: String { url.absoluteString }
    let url: URL
    let name: String
    let size: Int64

    var ext: String { url.pathExtension.lowercased() }
    var playable: Bool { ["mp4", "mov", "m4v", "ts", "mp3"].contains(ext) }
    var sizeText: String {
        let mb = Double(size) / 1024 / 1024
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}

final class LocalVideoStore: ObservableObject {
    static let shared = LocalVideoStore()

    @Published private(set) var files: [LocalVideo] = []

    private var folder: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Videos", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    init() { refresh() }

    func refresh() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        files = urls.compactMap { url -> LocalVideo? in
            guard !url.hasDirectoryPath else { return nil }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return LocalVideo(url: url, name: url.lastPathComponent, size: Int64(size))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func importFiles(_ urls: [URL]) {
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let dest = folder.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.removeItem(at: dest) }
            try? FileManager.default.copyItem(at: url, to: dest)
        }
        refresh()
    }

    func delete(_ video: LocalVideo) {
        try? FileManager.default.removeItem(at: video.url)
        refresh()
    }

    var totalSize: String {
        let mb = Double(files.reduce(0) { $0 + $1.size }) / 1024 / 1024
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}

/// 本地片库：从「文件」App 导入自己的片子，直接播放
struct LocalVideoPage: View {
    @StateObject private var lib = LocalVideoStore.shared

    @State private var showPicker = false
    @State private var session: PlaySession?
    @State private var toast = ""
    @State private var showToast = false
    @State private var toastToken = 0

    private var importTypes: [UTType] {
        var types: [UTType] = [.movie, .video, .audiovisualContent]
        if let mkv = UTType(filenameExtension: "mkv") { types.append(mkv) }
        if let avi = UTType(filenameExtension: "avi") { types.append(avi) }
        return types
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if lib.files.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 38))
                            .foregroundStyle(.quaternary)
                        Text("还没有本地影片")
                            .font(.headline)
                        Text("点右上角「导入」，从「文件」App 里选视频\n（电脑上可以用爱思助手/隔空投送先传进手机）")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button {
                            showPicker = true
                        } label: {
                            Text("导入视频")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color(.systemBackground))
                                .padding(.horizontal, 22)
                                .padding(.vertical, 11)
                                .background(Color.primary, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        Section {
                            ForEach(lib.files) { video in
                                Button {
                                    play(video)
                                } label: {
                                    row(video)
                                }
                                .buttonStyle(.plain)
                                .swipeActions {
                                    Button(role: .destructive) {
                                        lib.delete(video)
                                        flash("已删除")
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        } footer: {
                            Text("共 \(lib.files.count) 个 · 占用 \(lib.totalSize)。mkv/avi 需要先在电脑转成 mp4。")
                        }
                    }
                    .listStyle(.insetGrouped)
                }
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
        .navigationTitle("本地视频")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showPicker = true
                } label: {
                    Label("导入", systemImage: "plus")
                }
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: importTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                lib.importFiles(urls)
                flash("已导入 \(urls.count) 个")
            case .failure:
                flash("导入失败")
            }
        }
        .onAppear { lib.refresh() }
        .fullScreenCover(item: $session) { s in
            PlayerScreen(items: s.items, startIndex: s.start)
        }
    }

    private func row(_ video: LocalVideo) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.indigo.opacity(0.12))
                Image(systemName: "play.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.indigo)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(video.name)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(video.sizeText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(video.ext.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                    if !video.playable {
                        Text("可能不支持")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.quaternary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func play(_ video: LocalVideo) {
        let items = lib.files.filter { $0.playable }.map {
            PlayItem(title: $0.name, url: $0.url.absoluteString, group: "本地视频")
        }
        guard let start = items.firstIndex(where: { $0.url == video.url.absoluteString }) else {
            flash("这个格式需要先转成 mp4")
            return
        }
        session = PlaySession(items: items, start: start)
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
