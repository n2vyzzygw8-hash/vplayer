import Foundation
import Combine

/// 频道体检：并发探测每个源，把连不上的标成失效
final class HealthChecker: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var finished = 0
    @Published private(set) var total = 0
    @Published private(set) var badCount = 0
    @Published private(set) var summary = ""

    private var queue: OperationQueue?

    func run(items: [PlayItem], store: AppStore, completion: ((Int) -> Void)? = nil) {
        guard !running, !items.isEmpty else { return }
        running = true
        finished = 0
        total = items.count
        badCount = 0
        summary = "正在检测 \(items.count) 个频道…"

        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 6
        queue.qualityOfService = .utility
        self.queue = queue

        var bad: [PlayItem] = []
        let lock = NSLock()

        for item in items {
            queue.addOperation { [weak self] in
                let ok = Self.probe(item.url)
                lock.lock()
                if !ok { bad.append(item) }
                lock.unlock()
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.finished += 1
                    if !ok { self.badCount += 1 }
                    if self.finished < self.total {
                        self.summary = "已检测 \(self.finished)/\(self.total)，失效 \(self.badCount) 个"
                    }
                }
            }
        }

        queue.addBarrierBlock { [weak self] in
            lock.lock()
            let badItems = bad
            lock.unlock()
            DispatchQueue.main.async {
                guard let self = self else { return }
                for item in badItems { store.markFailed(item, true) }
                for item in items where !badItems.contains(where: { $0.url == item.url }) {
                    store.markFailed(item, false)
                }
                self.running = false
                self.queue = nil
                self.summary = badItems.isEmpty
                    ? "全部 \(self.total) 个频道都正常"
                    : "\(self.total) 个里 \(badItems.count) 个连不上，已标记为失效"
                completion?(badItems.count)
            }
        }
    }

    func cancel() {
        queue?.cancelAllOperations()
        queue = nil
        running = false
        summary = "已取消"
    }

    /// 返回 true 表示这个源能连上
    static func probe(_ raw: String) -> Bool {
        guard let url = URL(string: raw) else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.httpMethod = "GET"
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        request.setValue("VLC/3.0 LibVLC/3.0", forHTTPHeaderField: "User-Agent")

        let semaphore = DispatchSemaphore(value: 0)
        var ok = false
        let task = URLSession.shared.dataTask(with: request) { _, response, error in
            if error == nil, let http = response as? HTTPURLResponse {
                ok = (200...399).contains(http.statusCode)
            }
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 9)
        task.cancel()
        return ok
    }
}
