import Foundation

/// 搜索增强：支持中文、拼音全拼、拼音首字母
enum SearchKit {
    private static var pinyinCache: [String: String] = [:]
    private static var initialCache: [String: String] = [:]

    static func pinyin(_ text: String) -> String {
        if let hit = pinyinCache[text] { return hit }
        let latin = text.applyingTransform(.mandarinToLatin, reverse: false) ?? text
        let value = latin
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
        pinyinCache[text] = value
        return value
    }

    static func initials(_ text: String) -> String {
        if let hit = initialCache[text] { return hit }
        let parts = pinyin(text).split { !($0.isLetter || $0.isNumber) }
        let value = parts.compactMap { $0.first }.map(String.init).joined()
        initialCache[text] = value
        return value
    }

    static func matches(_ item: PlayItem, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        if item.title.localizedCaseInsensitiveContains(q) { return true }
        if item.group.localizedCaseInsensitiveContains(q) { return true }
        if item.url.localizedCaseInsensitiveContains(q) { return true }
        if pinyin(item.title).contains(q) { return true }
        if initials(item.title).hasPrefix(q) { return true }
        return false
    }
}

/// 频道「台标」文字：中文取前两个字，英文取前 4 个字符
enum LogoKit {
    static func badge(_ title: String) -> String {
        let clean = title.replacingOccurrences(of: " ", with: "")
        let chinese = clean.filter { isChinese($0) }
        if let first = clean.first, isChinese(first) {
            return String(chinese.prefix(2))
        }
        let latin = clean.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+") }.uppercased()
        if latin.isEmpty { return String(clean.prefix(2)) }
        if latin.hasPrefix("CCTV") {
            let num = latin.dropFirst(4).prefix(2)
            return num.isEmpty ? "CCTV" : "央视" + String(num)
        }
        return String(latin.prefix(4))
    }

    private static func isChinese(_ c: Character) -> Bool {
        guard let scalar = c.unicodeScalars.first else { return false }
        return scalar.value >= 0x4E00 && scalar.value <= 0x9FFF
    }
}
