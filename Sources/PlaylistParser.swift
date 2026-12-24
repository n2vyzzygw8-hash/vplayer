import Foundation

enum PlaylistParser {

    static func parse(_ text: String, baseURL: URL) -> [PlayItem] {
        var result: [PlayItem] = []
        // 同分组内同名频道合并成多线路
        var index: [String: Int] = [:]
        var pendingTitle: String = ""
        var pendingGroup: String = ""
        var pendingLogo: String = ""

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXTINF") {
                pendingTitle = title(of: line)
                pendingGroup = attribute("group-title", in: line)
                if pendingGroup.isEmpty {
                    pendingGroup = attribute("tvg-group", in: line)
                }
                pendingLogo = attribute("tvg-logo", in: line)
                if pendingLogo.isEmpty {
                    pendingLogo = attribute("logo", in: line)
                }
                continue
            }
            if line.hasPrefix("#EXTGRP:") {
                pendingGroup = String(line.dropFirst("#EXTGRP:".count)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.hasPrefix("#") { continue }

            guard let url = URL(string: line, relativeTo: baseURL)?.absoluteURL else { continue }
            var name = pendingTitle
            if name.isEmpty {
                name = url.lastPathComponent.isEmpty ? (url.host ?? "未命名") : url.lastPathComponent
            }
            let absolute = url.absoluteString
            let logo = resolveLogo(pendingLogo, base: baseURL)
            let key = pendingGroup + "|" + normalized(name)

            if let hit = index[key] {
                var item = result[hit]
                if !item.allUrls.contains(absolute) {
                    var alt = item.altUrls ?? []
                    alt.append(absolute)
                    item.altUrls = alt
                }
                if item.logo == nil, !logo.isEmpty {
                    item.logo = logo
                }
                result[hit] = item
            } else {
                index[key] = result.count
                result.append(
                    PlayItem(
                        title: name,
                        url: absolute,
                        group: pendingGroup,
                        logo: logo.isEmpty ? nil : logo
                    )
                )
            }

            pendingTitle = ""
            pendingGroup = ""
            pendingLogo = ""
        }
        return result
    }

    /// 台标地址可以是相对路径，统一转成绝对地址
    private static func resolveLogo(_ raw: String, base: URL) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") { return trimmed }
        return URL(string: trimmed, relativeTo: base)?.absoluteURL.absoluteString ?? ""
    }

    /// 合并判定用的归一化：忽略空格、短横线、点号，大小写不敏感
    private static func normalized(_ name: String) -> String {
        let dropped: Set<Character> = [" ", "-", "—", "·", ".", "_", "　"]
        let chars = name.lowercased().filter { !dropped.contains($0) }
        return String(chars)
    }

    /// `#EXTINF:-1 tvg-name="CCTV1" group-title="央视",CCTV-1` → `CCTV-1`
    private static func title(of line: String) -> String {
        var inQuote = false
        var cut: String.Index?
        var i = line.startIndex
        while i < line.endIndex {
            let c = line[i]
            if c == "\"" { inQuote.toggle() }
            if c == "," && !inQuote { cut = i }
            i = line.index(after: i)
        }
        if let c = cut {
            let after = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            if !after.isEmpty { return after }
        }
        return attribute("tvg-name", in: line)
    }

    private static func attribute(_ name: String, in line: String) -> String {
        let token = name + "=\""
        guard let r = line.range(of: token) else { return "" }
        let rest = line[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return "" }
        return String(rest[..<end])
    }
}
