import Foundation
import SwiftUI

struct PlayItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var url: String
    var group: String = ""
    var addedAt: Date = Date()
}

/// 一份片单：内置频道，或用户导入的 m3u
struct SourceList: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var items: [PlayItem]
    var builtin: Bool = false
    var addedAt: Date = Date()

    var liveCount: Int { items.count }
}

struct StoreSnapshot: Codable {
    var lists: [SourceList] = []
    var activeID: UUID?
    var history: [PlayItem] = []
    var favorites: [PlayItem] = []
    var resume: [String: Double] = [:]
    var durations: [String: Double]?
    var failed: [String] = []
}

struct GroupSection: Identifiable {
    var id: String { name }
    let name: String
    let items: [PlayItem]

    init(name: String, items: [PlayItem]) {
        self.name = name
        self.items = items
    }
}

final class AppStore: ObservableObject {
    @Published private(set) var lists: [SourceList] = []
    @Published private(set) var activeID: UUID?
    @Published private(set) var history: [PlayItem] = []
    @Published private(set) var favorites: [PlayItem] = []
    @Published private(set) var resume: [String: Double] = [:]
    @Published private(set) var durations: [String: Double] = [:]
    @Published private(set) var failed: Set<String> = []

    private let key = "vplayer.store.v3"

    init() {
        load()
        seedIfNeeded()
    }

    // MARK: 当前片单

    var activeList: SourceList? {
        lists.first { $0.id == activeID }
    }

    var activeItems: [PlayItem] {
        activeList?.items ?? []
    }

    var activeName: String {
        activeList?.name ?? ""
    }

    func activate(_ id: UUID) {
        guard lists.contains(where: { $0.id == id }) else { return }
        activeID = id
        save()
    }

    func addList(name: String, items: [PlayItem]) {
        guard !items.isEmpty else { return }
        var newList = SourceList(name: name, items: items)
        if let old = lists.firstIndex(where: { $0.name == name && !$0.builtin }) {
            newList.id = lists[old].id
            lists[old] = newList
        } else {
            lists.append(newList)
        }
        activeID = newList.id
        save()
    }

    func removeList(_ id: UUID) {
        guard let idx = lists.firstIndex(where: { $0.id == id }) else { return }
        guard !lists[idx].builtin else { return }
        lists.remove(at: idx)
        if activeID == id {
            activeID = lists.first?.id
        }
        save()
    }

    // MARK: 内置频道

    @discardableResult
    func loadSeed() -> Int {
        guard let url = Bundle.main.url(forResource: "seed", withExtension: "m3u"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return 0 }
        let items = PlaylistParser.parse(text, baseURL: url)
        guard !items.isEmpty else { return 0 }

        if let idx = lists.firstIndex(where: { $0.builtin }) {
            var updated = lists[idx]
            updated.items = items
            lists[idx] = updated
            activeID = updated.id
        } else {
            let builtin = SourceList(name: "内置频道", items: items, builtin: true)
            lists.insert(builtin, at: 0)
            activeID = builtin.id
        }
        save()
        return items.count
    }

    private func seedIfNeeded() {
        let flag = "vplayer.seeded.v2"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.set(true, forKey: flag)
        if lists.isEmpty {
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

    func setPosition(_ seconds: Double, total: Double = 0, for item: PlayItem) {
        if total > 1 { durations[item.url] = total }
        guard seconds > 5 else { save(); return }
        if let old = resume[item.url], abs(old - seconds) < 0.5 { save(); return }
        resume[item.url] = seconds
        save()
    }

    func duration(for item: PlayItem) -> Double {
        durations[item.url] ?? 0
    }

    func progress(for item: PlayItem) -> Double {
        let total = duration(for: item)
        guard total > 1 else { return 0 }
        return min(1, max(0, position(for: item) / total))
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

    // MARK: 分组与检索

    var groups: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for item in activeItems {
            let g = item.group.isEmpty ? "未分组" : item.group
            if !seen.contains(g) {
                seen.insert(g)
                ordered.append(g)
            }
        }
        if let i = ordered.firstIndex(of: "未分组"), i != ordered.count - 1 {
            ordered.remove(at: i)
            ordered.append("未分组")
        }
        return ordered
    }

    func items(in group: String, query: String) -> [PlayItem] {
        var list = activeItems.filter { ($0.group.isEmpty ? "未分组" : $0.group) == group }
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
        lists = snap.lists
        activeID = snap.activeID ?? snap.lists.first?.id
        history = snap.history
        favorites = snap.favorites
        resume = snap.resume
        durations = snap.durations ?? [:]
        failed = Set(snap.failed)
    }

    private func save() {
        let snap = StoreSnapshot(
            lists: lists,
            activeID: activeID,
            history: history,
            favorites: favorites,
            resume: resume,
            durations: durations,
            failed: Array(failed)
        )
        if let data = try? JSONEncoder().encode(snap) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
