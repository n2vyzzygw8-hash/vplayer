import SwiftUI
import UIKit

/// 台标缓存：内存 + 磁盘，一个台标只下载一次，之后离线也能显示
final class LogoCache {
    static let shared = LogoCache()

    private let memory = NSCache<NSString, UIImage>()
    private let folder: URL
    private let io = DispatchQueue(label: "vplayer.logo.io", qos: .utility)

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        folder = base.appendingPathComponent("logos", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        memory.countLimit = 260
    }

    /// 稳定哈希（String.hashValue 每次启动都会变，不能拿来当文件名）
    private func fileName(_ key: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    private func fileURL(_ key: String) -> URL {
        folder.appendingPathComponent(fileName(key) + ".img")
    }

    func memoryImage(_ key: String) -> UIImage? {
        memory.object(forKey: key as NSString)
    }

    func diskImage(_ key: String) -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL(key)) else { return nil }
        return UIImage(data: data)
    }

    func remember(_ image: UIImage, _ key: String) {
        memory.setObject(image, forKey: key as NSString)
    }

    func save(_ data: Data, image: UIImage, for key: String) {
        memory.setObject(image, forKey: key as NSString)
        let target = fileURL(key)
        io.async {
            try? data.write(to: target, options: .atomic)
        }
    }

    /// 控制在 600 个文件以内，超了删最旧的
    func trim() {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        io.async { [folder] in
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: keys
            ) else { return }
            guard files.count > 600 else { return }
            let sorted = files.sorted { a, b in
                let da = (try? a.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
                return da < db
            }
            for url in sorted.prefix(files.count - 600) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}

/// 频道台标：有台标地址就加载图片，没有或失败时回退成文字角标
struct ChannelLogo: View {
    let item: PlayItem
    var tint: Color
    var side: CGFloat = 29
    var corner: CGFloat = 9

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(tint.opacity(0.13))

            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(side * 0.08)
            } else {
                Text(LogoKit.badge(item.title))
                    .font(.system(size: side * 0.34, weight: .bold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 2)
            }
        }
        .frame(width: side, height: side)
        .task(id: item.logo) { await load() }
    }

    @MainActor
    private func load() async {
        guard let raw = item.logo?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, let url = URL(string: raw) else { return }

        if let cached = LogoCache.shared.memoryImage(raw) {
            image = cached
            return
        }
        if let cached = LogoCache.shared.diskImage(raw) {
            LogoCache.shared.remember(cached, raw)
            image = cached
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .returnCacheDataElseLoad
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
              let img = UIImage(data: data) else { return }

        LogoCache.shared.save(data, image: img, for: raw)
        image = img
    }
}
