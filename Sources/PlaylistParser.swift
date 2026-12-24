import Foundation

/// 解析 m3u / m3u8 播放列表文本，返回频道条目
enum PlaylistParser {

    static func parse(_ text: String, baseURL: URL) -> [PlayItem] {
        var result: [PlayItem] = []
        var pendingTitle: String?

        let lines = text.components(separatedBy: .newlines)
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXTINF") {
                pendingTitle = titleFromExtinf(line)
                continue
            }
            if line.hasPrefix("#") {
                continue
            }

            guard let url = URL(string: line, relativeTo: baseURL)?.absoluteURL else { continue }
            var name = pendingTitle?.trimmingCharacters(in: .whitespaces) ?? ""
            if name.isEmpty {
                name = url.lastPathComponent.isEmpty ? (url.host ?? "未命名") : url.lastPathComponent
            }
            result.append(PlayItem(title: name, url: url.absoluteString))
            pendingTitle = nil
        }
        return result
    }

    /// 从 `#EXTINF:-1 tvg-name="CCTV1" group-title="央视",CCTV-1` 里取显示名
    private static func titleFromExtinf(_ line: String) -> String {
        // 逗号之后的部分是频道名，但引号里也可能有逗号，所以从右侧找最后一个不在引号内的逗号
        var inQuote = false
        var cutIndex: String.Index? = nil
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == "\"" { inQuote.toggle() }
            if ch == "," && !inQuote { cutIndex = idx }
            idx = line.index(after: idx)
        }
        guard let cut = cutIndex else { return "" }
        let after = line[line.index(after: cut)...].trimmingCharacters(in: .whitespaces)
        if !after.isEmpty { return after }

        // 没有频道名就用 tvg-name
        if let range = line.range(of: "tvg-name=\"") {
            let rest = line[range.upperBound...]
            if let end = rest.firstIndex(of: "\"") {
                return String(rest[..<end])
            }
        }
        return ""
    }
}
