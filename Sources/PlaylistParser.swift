import Foundation

enum PlaylistParser {

    static func parse(_ text: String, baseURL: URL) -> [PlayItem] {
        var result: [PlayItem] = []
        var pendingTitle: String = ""
        var pendingGroup: String = ""

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXTINF") {
                pendingTitle = title(of: line)
                pendingGroup = attribute("group-title", in: line)
                if pendingGroup.isEmpty {
                    pendingGroup = attribute("tvg-group", in: line)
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
            result.append(PlayItem(title: name, url: url.absoluteString, group: pendingGroup))
            pendingTitle = ""
            pendingGroup = ""
        }
        return result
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
