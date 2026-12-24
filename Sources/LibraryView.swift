import SwiftUI

/// 收藏 / 历史 二级页
struct LibraryView: View {
    enum Kind { case favorites, history }

    let kind: Kind

    @EnvironmentObject private var store: AppStore
    @State private var session: PlaySession?
    @State private var toast = ""
    @State private var showToast = false
    @State private var toastToken = 0

    private var items: [PlayItem] {
        kind == .favorites ? store.favorites : store.history
    }

    private var title: String {
        kind == .favorites ? "我的收藏" : "播放历史"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: kind == .favorites ? "star" : "clock")
                            .font(.system(size: 34))
                            .foregroundStyle(.quaternary)
                        Text(kind == .favorites ? "还没有收藏的频道" : "还没有播放记录")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(kind == .favorites ? "长按频道卡片可以收藏" : "看过的频道会出现在这里")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(items) { item in
                            Button {
                                play(item)
                            } label: {
                                row(item)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color(.systemBackground))
                        }
                        .onDelete { indexSet in
                            remove(indexSet)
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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !items.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(kind == .favorites ? "清空" : "清空") {
                        if kind == .favorites {
                            for item in store.favorites { store.toggleFavorite(item) }
                        } else {
                            store.clearHistory()
                        }
                        flash("已清空")
                    }
                }
            }
        }
        .fullScreenCover(item: $session) { s in
            PlayerScreen(items: s.items, startIndex: s.start)
                .environmentObject(store)
        }
    }

    private func row(_ item: PlayItem) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Theme.tint(item.group, item.title).opacity(0.13))
                Text(LogoKit.badge(item.title))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.tint(item.group, item.title))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 15))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !item.group.isEmpty {
                        Text(item.group)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if store.isFailed(item) {
                        Text("失效")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.red, in: Capsule())
                    } else if kind == .history, store.position(for: item) > 5 {
                        Text("看到 \(formatTime(store.position(for: item)))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            Image(systemName: "play.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Color.primary.opacity(0.12))
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func play(_ item: PlayItem) {
        store.touch(item)
        let list = items
        let start = list.firstIndex(where: { $0.url == item.url }) ?? 0
        session = PlaySession(items: list, start: start)
    }

    private func remove(_ indexSet: IndexSet) {
        let list = items
        for index in indexSet {
            guard list.indices.contains(index) else { continue }
            let item = list[index]
            if kind == .favorites {
                store.toggleFavorite(item)
            } else {
                store.removeHistory(urls: [item.url])
            }
        }
        flash("已删除")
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
