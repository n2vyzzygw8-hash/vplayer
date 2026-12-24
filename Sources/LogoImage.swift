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
/// 台标多为 16:9 横图，用横向白底区域显示，比塞进小方块清楚
struct ChannelLogo: View {
    let item: PlayItem
    var tint: Color
    var width: CGFloat = 40
    var height: CGFloat = 26

    @State private var image: UIImage?
    @State private var lightLogo = false

    private var plate: Color {
        if image == nil { return tint.opacity(0.13) }
        // 白色系台标（很多央视台标是白色描边）放白底会看不见，改用深色底托
        return lightLogo ? Color.black.opacity(0.82) : Color.white
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(plate)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(
                            Color.primary.opacity(image != nil && !lightLogo ? 0.08 : 0),
                            lineWidth: 0.6
                        )
                )

            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(2)
            } else {
                Text(LogoKit.badge(item.title))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 2)
            }
        }
        .frame(width: width, height: height)
        .task(id: item.logo) { await load() }
    }

    @MainActor
    private func load() async {
        guard let raw = item.logo?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, let url = URL(string: raw) else { return }

        if let cached = LogoCache.shared.memoryImage(raw) {
            image = cached
            lightLogo = Self.isLight(cached)
            return
        }
        if let cached = LogoCache.shared.diskImage(raw) {
            LogoCache.shared.remember(cached, raw)
            image = cached
            lightLogo = Self.isLight(cached)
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
        lightLogo = Self.isLight(img)
    }

    /// 采样缩略图，判断台标整体是不是偏白色
    private static func isLight(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return false }
        let side = 12
        var buffer = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buffer, width: side, height: side,
            bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        var total = 0.0
        var weight = 0.0
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let alpha = Double(buffer[i + 3]) / 255.0
            guard alpha > 0.15 else { continue }
            let luma = 0.2126 * Double(buffer[i]) + 0.7152 * Double(buffer[i + 1]) + 0.0722 * Double(buffer[i + 2])
            total += luma * alpha
            weight += alpha
        }
        guard weight > 0 else { return false }
        return total / weight > 190
    }
}
