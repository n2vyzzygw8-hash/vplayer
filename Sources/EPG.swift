import Foundation
import Combine

/// 一条节目单
struct EPGProgram: Identifiable, Hashable {
    let id = UUID()
    var channel: String
    var title: String
    var start: Date
    var end: Date

    func contains(_ date: Date = Date()) -> Bool { date >= start && date < end }
}

/// XMLTV 节目单：只解析我们频道列表里有的台，避免几万条全塞进内存
final class XMLTVParser: NSObject, XMLParserDelegate {
    private let targets: Set<String>
    private var channels: [String: String] = [:]
    private var currentChannelID = ""
    private var pendingChannel = ""
    private var pendingStart: Date?
    private var pendingStop: Date?
    private var pendingTitle = ""
    private var text = ""
    private(set) var result: [String: [EPGProgram]] = [:]

    init(targets: Set<String>) {
        self.targets = targets
        super.init()
    }

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "channel":
            currentChannelID = attributeDict["id"] ?? ""
            text = ""
        case "programme":
            pendingChannel = channels[attributeDict["channel"] ?? ""] ?? ""
            pendingStart = Self.date(attributeDict["start"])
            pendingStop = Self.date(attributeDict["stop"])
            pendingTitle = ""
        case "display-name", "title":
            text = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "display-name":
            if !currentChannelID.isEmpty && !value.isEmpty {
                channels[currentChannelID] = value
            }
        case "title":
            pendingTitle = value
        case "programme":
            if let start = pendingStart, let stop = pendingStop,
               !pendingTitle.isEmpty, !pendingChannel.isEmpty {
                let key = EPGStore.norm(pendingChannel)
                if targets.isEmpty || targets.contains(where: { key.contains($0) || $0.contains(key) }) {
                    result[key, default: []].append(
                        EPGProgram(channel: pendingChannel, title: pendingTitle, start: start, end: stop)
                    )
                }
            }
            pendingStart = nil
            pendingStop = nil
            pendingTitle = ""
            pendingChannel = ""
        default:
            break
        }
        text = ""
    }

    static func date(_ raw: String?) -> Date? {
        guard let raw = raw, !raw.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyyMMddHHmmss Z"
        if let d = formatter.date(from: raw) { return d }
        formatter.dateFormat = "yyyyMMddHHmmss"
        return formatter.date(from: raw)
    }
}

/// 节目单仓库
final class EPGStore: ObservableObject {
    static let shared = EPGStore()

    @Published private(set) var programs: [String: [EPGProgram]] = [:]
    @Published private(set) var loading = false
    @Published private(set) var updated: Date?
    @Published private(set) var failed = false

    private let sources = [
        "https://epg.51zmt.top:8000/e.xml",
        "http://epg.51zmt.top:8000/e.xml"
    ]
    private var running = false
    private let dayKey = "vplayer.epg.day"

    static func norm(_ raw: String) -> String {
        var t = raw.uppercased()
        let junk = ["高清", "超清", "标清", "频道", "电视台", "直播", "HD", "UHD", "·", "-", "_", " ", "（", "）", "(", ")"]
        for j in junk { t = t.replacingOccurrences(of: j, with: "") }
        return t
    }

    /// 当天已拉过就跳过；force = true 强制刷新
    func load(items: [PlayItem], force: Bool = false) {
        guard !running, !items.isEmpty else { return }
        let today = ISO8601DateFormatter().string(from: Date()).prefix(10)
        if !force, UserDefaults.standard.string(forKey: dayKey) == String(today), !programs.isEmpty {
            return
        }
        let targets = Set(items.map { Self.norm($0.title) }.filter { $0.count > 1 })
        running = true
        loading = true
        failed = false
        fetch(at: 0, targets: targets, items: items, today: String(today))
    }

    private func fetch(at index: Int, targets: Set<String>, items: [PlayItem], today: String) {
        guard index < sources.count, let url = URL(string: sources[index]) else {
            running = false
            loading = false
            failed = true
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 40
        URLSession.shared.dataTask(with: request) { data, _, _ in
            guard let data = data, !data.isEmpty else {
                self.fetch(at: index + 1, targets: targets, items: items, today: today)
                return
            }
            let parser = XMLTVParser(targets: targets)
            let xml = XMLParser(data: data)
            xml.delegate = parser
            xml.parse()
            let parsed = parser.result
            DispatchQueue.main.async {
                self.running = false
                self.loading = false
                if parsed.isEmpty {
                    self.fetchRetryIfNeeded(index: index, targets: targets, items: items, today: today)
                } else {
                    self.programs = parsed
                    self.updated = Date()
                    UserDefaults.standard.set(today, forKey: self.dayKey)
                }
            }
        }.resume()
    }

    private func fetchRetryIfNeeded(index: Int, targets: Set<String>, items: [PlayItem], today: String) {
        guard index + 1 < sources.count else {
            failed = true
            return
        }
        running = true
        loading = true
        fetch(at: index + 1, targets: targets, items: items, today: today)
    }

    /// 某个频道此刻在播什么
    func current(for item: PlayItem, at date: Date = Date()) -> EPGProgram? {
        let key = Self.norm(item.title)
        if let list = programs[key], let hit = list.first(where: { $0.contains(date) }) { return hit }
        for (k, list) in programs where k.count > 2 {
            guard k.contains(key) || key.contains(k) else { continue }
            if let hit = list.first(where: { $0.contains(date) }) { return hit }
        }
        return nil
    }

    func next(for item: PlayItem, at date: Date = Date()) -> EPGProgram? {
        let key = Self.norm(item.title)
        if let list = programs[key] {
            return list.filter { $0.start > date }.sorted { $0.start < $1.start }.first
        }
        return nil
    }
}
