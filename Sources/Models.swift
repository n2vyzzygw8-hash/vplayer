import Foundation
import SwiftUI

struct PlayItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var url: String
    var group: String = ""
    var addedAt: Date = Date()
}

struct StoreSnapshot: Codable {
    var history: [PlayItem] = []
    var playlist: [PlayItem] = []
    var playlistName: String = ""
    var favorites: [PlayItem] = []
    var resume: [String: Double] = [:]
    var failed: [String] = []
}

struct GroupSection: Identifiable {
    var id: String { name }
    let name: String
    let items: [PlayItem]
    let favorites: Bool

    init(name: String, items: [PlayItem], favorites: Bool = false) {
        self.name = name
        self.items = items
        self.favorites = favorites
    }
}

final class AppStore: ObservableObject {
    @Published private(set) var history: [PlayItem] = []
    @Published private(set) var playlist: [PlayItem] = []
    @Published private(set) var playlistName: String = ""
    @Published private(set) var favorites: [PlayItem] = []
    @Published private(set) var resume: [String: Double] = [:]
    @Published private(set) var failed: Set<String> = []

    private let key = "vplayer.store.v2"

    init() {
        load()
        seedIfNeeded()
    }

    // MARK: 内置频道

    @discardableResult
    func loadSeed() -> Int {
        guard let url = Bundle.main.url(forResource: "seed", withExtension: "m3u"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return 0 }
        let items = PlaylistParser.parse(text, baseURL: url)
        guard !items.isEmpty else { return 0 }
        setPlaylist(items, name: "内置频道")
        return items.count
    }

    private func seedIfNeeded() {
        let flag = "vplayer.seeded.v1"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.set(true, forKey: flag)
        if playlist.isEmpty {
            _ = loadSeed()
        }
    }

    // MARK: 历史

    func touch(_ item: PlayItem) {
        var list = history.filter { $0.url != item.url }
        list.insert(item, at: 0)
        if list.count > 60 { list = Array(list.prefix(60)) }
        history = list
        save()
    }

    func removeHistory(urls: Set<String>) {
        history.removeAll { urls.contains($0.url) }
        save()
    }

    func clearHistory() {
        history = []
        save()
    }

    // MARK: 列表

    func setPlaylist(_ items: [PlayItem], name: String) {
        playlist = items
        playlistName = name
        failed = Set<String>()
        save()
    }

    func clearPlaylist() {
        playlist = []
        playlistName = ""
        save()
    }

    // MARK: 收藏

    func isFavorite(_ item: PlayItem) -> Bool {
        favorites.contains { $0.url == item.url }
    }

    func toggleFavorite(_ item: PlayItem) {
        if let idx = favorites.firstIndex(where: { $0.url == item.url }) {
            favorites.remove(at: idx)
        } else {
            favorites.insert(item, at: 0)
        }
        save()
    }

    // MARK: 续播

    func position(for item: PlayItem) -> Double {
        resume[item.url] ?? 0
    }

    func setPosition(_ seconds: Double, for item: PlayItem) {
        guard seconds > 5 else { return }
        if let old = resume[item.url], abs(old - seconds) < 0.5 { return }
        resume[item.url] = seconds
        save()
    }

    // MARK: 失效标记

    func markFailed(_ item: PlayItem, _ bad: Bool) {
        if bad {
            failed.insert(item.url)
        } else {
            failed.remove(item.url)
        }
        save()
    }

    func isFailed(_ item: PlayItem) -> Bool {
        failed.contains(item.url)
    }

    // MARK: 分组

    var groups: [String] {
        let names = Set(playlist.map { $0.group.isEmpty ? "未分组" : $0.group })
        var arr = Array(names).sorted()
        if let i = arr.firstIndex(of: "未分组") {
            arr.remove(at: i)
            arr.append("未分组")
        }
        return arr
    }

    func items(in group: String, query: String) -> [PlayItem] {
        var list = playlist.filter { ($0.group.isEmpty ? "未分组" : $0.group) == group }
        if !query.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(query) || $0.url.localizedCaseInsensitiveContains(query)
            }
        }
        return list
    }

    func match(_ items: [PlayItem], query: String) -> [PlayItem] {
        if query.isEmpty { return items }
        return items.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.url.localizedCaseInsensitiveContains(query)
        }
    }

    // MARK: 持久化

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key) else { return }
        guard let snap = try? JSONDecoder().decode(StoreSnapshot.self, from: data) else { return }
        history = snap.history
        playlist = snap.playlist
        playlistName = snap.playlistName
        favorites = snap.favorites
        resume = snap.resume
        failed = Set(snap.failed)
    }

    private func save() {
        let snap = StoreSnapshot(
            history: history,
            playlist: playlist,
            playlistName: playlistName,
            favorites: favorites,
            resume: resume,
            failed: Array(failed)
        )
        if let data = try? JSONEncoder().encode(snap) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
