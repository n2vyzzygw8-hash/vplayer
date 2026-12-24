import SwiftUI

@main
struct VPlayerApp: App {
    @StateObject private var store = AppStore()

    init() {
        // 台标磁盘缓存超过上限时清一批最旧的
        LogoCache.shared.trim()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
        }
    }
}
