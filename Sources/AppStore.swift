import Foundation
import SwiftUI

/// 一条可播放的条目：历史记录与频道列表共用
struct PlayItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var url: String
    var addedAt: Date = Date()
}

final class AppStore: ObservableObject {
    @Published private(set) var history: [PlayItem] = []
    @Published private(set) var playlist: [PlayItem] = []
    @Published private(set) var playlistName: String = ""

    private let historyKey = "vplayer.history.v1"
    private let playlistKey = "vplayer.playlist.v1"
    private let playlistNameKey = "vplayer.playlistName.v1"

    init() {
        loadHistory()
        loadPlaylist()
    }

    // MARK: - 历史

    func addHistory(_ item: PlayItem) {
        var list = history.filter { $0.url != item.url }
        list.insert(item, at: 0)
        if list.count > 60 { list = Array(list.prefix(60)) }
        history = list
        saveHistory()
    }

    func removeHistory(at offsets: IndexSet) {
        history.remove(atOffsets: offsets)
        saveHistory()
    }

    func clearHistory() {
        history = []
        saveHistory()
    }

    // MARK: - 频道列表

    func setPlaylist(_ items: [PlayItem], name: String) {
        playlist = items
        playlistName = name
        savePlaylist()
    }

    func removePlaylist() {
        playlist = []
        playlistName = ""
        savePlaylist()
    }

    // MARK: - 持久化

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let items = try? JSONDecoder().decode([PlayItem].self, from: data) else { return }
        history = items
    }

    private func loadPlaylist() {
        playlistName = UserDefaults.standard.string(forKey: playlistNameKey) ?? ""
        guard let data = UserDefaults.standard.data(forKey: playlistKey),
              let items = try? JSONDecoder().decode([PlayItem].self, from: data) else { return }
        playlist = items
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }

    private func savePlaylist() {
        if let data = try? JSONEncoder().encode(playlist) {
            UserDefaults.standard.set(data, forKey: playlistKey)
        }
        UserDefaults.standard.set(playlistName, forKey: playlistNameKey)
    }
}
