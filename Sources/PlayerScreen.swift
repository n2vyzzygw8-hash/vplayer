import SwiftUI
import AVKit
import AVFoundation
import MediaPlayer
import UIKit

// MARK: - 系统音量

final class VolumeManager {
    static let shared = VolumeManager()
    let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))

    private var slider: UISlider? {
        view.subviews.compactMap { $0 as? UISlider }.first
    }

    var current: Float { slider?.value ?? 0.5 }

    func set(_ value: Float) {
        let v = min(1, max(0, value))
        guard let s = slider else { return }
        DispatchQueue.main.async { s.value = v }
    }
}

struct VolumeHost: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        host.alpha = 0.01
        host.addSubview(VolumeManager.shared.view)
        return host
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

// MARK: - 投屏按钮

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = .white
        v.backgroundColor = .clear
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - 手势状态

final class GestureState {
    var mode = 0                 // 0 未定 1 亮度 2 音量
    var startBrightness: CGFloat = 1
    var startVolume: Float = 0.5
    var lastTap = Date.distantPast
    var suppressTap = false

    func reset() { mode = 0 }
}

// MARK: - 播放内核

final class PlayerModel: ObservableObject {
    let player: AVPlayer
    let title: String
    var subtitle: String = ""

    @Published var isPlaying = false
    @Published var isBuffering = false
    @Published var isLive = false
    @Published var duration: Double = 0
    @Published var sliderValue: Double = 0
    @Published var rate: Float = 1
    @Published var gravity: AVLayerVideoGravity = .resizeAspect
    @Published var failed = false
    @Published var reconnecting = false
    /// 当前使用的线路下标（0 开始），换线路时界面提示用
    @Published var lineIndex = 0

    private static let rateKey = "vplayer.rate"
    private var retries = 0

    /// 同一频道的所有线路，主线路在前
    private let urls: [URL]
    private var timeObserver: Any?
    private var pip: AVPictureInPictureController?
    private var scrubbing = false
    private var boostRestore: Float?

    // 卡顿看门狗
    private var stallSince: Date?
    private var startedAt: Date?
    private var lastLive = false
    private var rebuildCount = 0
    private var rebuilding = false

    var lineCount: Int { urls.count }

    private var currentURL: URL {
        urls[min(max(lineIndex, 0), urls.count - 1)]
    }

    init(urls: [URL], title: String, subtitle: String = "") {
        let valid = urls.isEmpty ? [URL(string: "https://127.0.0.1/")!] : urls
        self.urls = valid
        self.title = title
        self.subtitle = subtitle
        let asset = AVURLAsset(url: valid[0])
        let item = AVPlayerItem(asset: asset)
        // 多缓存一些分片，弱网抖动时不容易一卡一卡
        item.preferredForwardBufferDuration = 20
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
        self.player = AVPlayer(playerItem: item)
        self.player.automaticallyWaitsToMinimizeStalling = true
        let saved = UserDefaults.standard.float(forKey: PlayerModel.rateKey)
        if saved >= 0.5 && saved <= 2 { rate = saved }
        configureAudio()
        observeTime()
        observeFailure()
    }

    deinit {
        if let o = timeObserver { player.removeTimeObserver(o) }
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: 控制

    func play(resumeAt: Double) {
        retries = 0
        rebuildCount = 0
        rebuilding = false
        stallSince = nil
        startedAt = Date()
        player.defaultRate = rate
        player.play()
        isPlaying = true
        if resumeAt > 5 { seek(to: resumeAt) }
        refreshNowPlaying()
    }

    func togglePlay() {
        if player.rate > 0 {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
        refreshNowPlaying()
    }

    func skip(_ delta: Double) {
        guard !isLive else { return }
        var target = sliderValue + delta
        if target < 0 { target = 0 }
        if duration > 1 && target > duration - 1 { target = duration - 1 }
        seek(to: target)
    }

    func seek(to seconds: Double) {
        let t = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        sliderValue = max(0, seconds)
    }

    func setScrub(_ value: Double) {
        scrubbing = true
        sliderValue = value
    }

    func commitScrub() {
        scrubbing = false
        seek(to: sliderValue)
    }

    func setRate(_ value: Float) {
        rate = value
        UserDefaults.standard.set(value, forKey: PlayerModel.rateKey)
        player.defaultRate = value
        if player.rate > 0 { player.rate = value }
        refreshNowPlaying()
    }

    func setGravity(_ value: AVLayerVideoGravity) {
        gravity = value
    }

    func startBoost() {
        guard boostRestore == nil, player.rate > 0 else { return }
        boostRestore = rate
        player.rate = 2
    }

    func endBoost() {
        if let r = boostRestore {
            player.rate = r
            boostRestore = nil
        }
    }

    func retry() {
        retries = 0
        rebuildCount = 0
        rebuilding = false
        stallSince = nil
        startedAt = Date()
        reconnecting = false
        failed = false
        isBuffering = true
        seek(to: 0)
        player.play()
        isPlaying = true
    }

    // MARK: 画中画

    func attach(layer: AVPlayerLayer) {
        guard pip == nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let source = AVPictureInPictureController.ContentSource(playerLayer: layer)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pip = controller
    }

    var canUsePiP: Bool { pip != nil }

    func togglePiP() {
        guard let controller = pip else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            controller.startPictureInPicture()
        }
    }

    // MARK: 内部

    private func configureAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
        setupRemoteCommands()
    }

    private func observeTime() {
        let interval = CMTime(seconds: 0.4, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            if let total = self.player.currentItem?.duration.seconds, total.isFinite, total > 1 {
                self.duration = total
                self.isLive = false
            } else {
                self.isLive = true
                self.duration = 0
            }
            if !self.scrubbing, time.seconds.isFinite {
                self.sliderValue = time.seconds
            }
            self.isBuffering = (self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
            self.handleStall()
        }
    }

    /// 卡顿看门狗：连续 6 秒处于等待缓冲且没有恢复，就重建播放项重新拉流
    private func handleStall() {
        guard player.timeControlStatus == .waitingToPlayAtSpecifiedRate else {
            stallSince = nil
            return
        }
        let now = Date()
        if let started = startedAt, now.timeIntervalSince(started) < 8 { return }
        guard stallSince != nil else {
            stallSince = now
            return
        }
        if let since = stallSince, now.timeIntervalSince(since) >= 6, !rebuilding {
            if rebuildCount < 3 {
                rebuildCount += 1
                rebuildItem()
            } else if switchToNextLine() {
                // 这条线路实在不行，换备用线路再试
            } else {
                // 所有线路都不行，给出失败页而不是无限转圈
                isBuffering = false
                reconnecting = false
                failed = true
            }
        }
    }

    /// 换到下一条备用线路；没有备用线路返回 false
    @discardableResult
    private func switchToNextLine() -> Bool {
        guard lineIndex + 1 < urls.count else { return false }
        lineIndex += 1
        retries = 0
        rebuildCount = 0
        failed = false
        rebuildItem()
        return true
    }

    /// 手动切线路（线路 1 开始）
    func switchLine(_ index: Int) {
        let target = min(max(index, 0), urls.count - 1)
        guard target != lineIndex else { return }
        lineIndex = target
        retries = 0
        rebuildCount = 0
        failed = false
        rebuildItem()
    }

    private func rebuildItem() {
        rebuilding = true
        reconnecting = true
        isBuffering = true
        stallSince = nil
        let resume = player.currentTime()
        let wasLive = isLive
        let target = currentURL

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            let asset = AVURLAsset(url: target)
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 20
            item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
            self.player.replaceCurrentItem(with: item)
            self.player.automaticallyWaitsToMinimizeStalling = true
            if !wasLive, resume.isValid, resume.seconds > 2 {
                self.player.seek(to: resume)
            }
            self.player.play()
            self.player.rate = self.rate
            self.isPlaying = true
            self.startedAt = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self else { return }
                self.rebuilding = false
                self.reconnecting = false
            }
        }
    }

    private func observeFailure() {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleFailure()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self else { return }
            if self.player.currentItem?.status != .readyToPlay {
                self.handleFailure()
            }
        }
    }

    /// 断流先重建播放项重连 3 次，再换备用线路，实在不行才报失败
    private func handleFailure() {
        guard !failed, !rebuilding else { return }
        if retries < 3 {
            retries += 1
            rebuildItem()
        } else if switchToNextLine() {
            // 换备用线路重试
        } else {
            reconnecting = false
            failed = true
        }
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            self?.player.play()
            self?.isPlaying = true
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            self?.player.pause()
            self?.isPlaying = false
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.togglePlay()
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.addTarget { [weak self] _ in
            self?.skip(15)
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            self?.skip(-15)
            return .success
        }
    }

    private func refreshNowPlaying() {
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = title
        if !subtitle.isEmpty { info[MPMediaItemPropertyArtist] = subtitle }
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? NSNumber(value: rate) : NSNumber(value: 0)
        if duration > 1 {
            info[MPMediaItemPropertyPlaybackDuration] = NSNumber(value: duration)
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = NSNumber(value: sliderValue)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

// MARK: - 视频层

final class PlayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerLayerView: UIViewRepresentable {
    let model: PlayerModel

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.backgroundColor = .black
        view.playerLayer.player = model.player
        view.playerLayer.videoGravity = model.gravity
        model.attach(layer: view.playerLayer)
        return view
    }

    func updateUIView(_ view: PlayerContainerView, context: Context) {
        if view.playerLayer.player !== model.player {
            view.playerLayer.player = model.player
        }
        if view.playerLayer.videoGravity.rawValue != model.gravity.rawValue {
            view.playerLayer.videoGravity = model.gravity
        }
    }
}

// MARK: - 播放页外壳（负责换台）

struct PlayerScreen: View {
    let items: [PlayItem]
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int

    init(items: [PlayItem], startIndex: Int) {
        self.items = items
        let safe = items.isEmpty ? 0 : min(max(startIndex, 0), items.count - 1)
        _index = State(initialValue: safe)
    }

    private var current: PlayItem {
        if items.isEmpty {
            return PlayItem(title: "无效频道", url: "https://127.0.0.1/")
        }
        return items[min(index, items.count - 1)]
    }

    var body: some View {
        PlayerCore(
            item: current,
            canPrev: index > 0,
            canNext: index < items.count - 1,
            prevTitle: index > 0 ? items[index - 1].title : "",
            nextTitle: index < items.count - 1 ? items[index + 1].title : "",
            onPrev: { switchChannel(index - 1) },
            onNext: { switchChannel(index + 1) },
            onClose: { dismiss() }
        )
        .id(current.url)
    }

    private func switchChannel(_ target: Int) {
        guard items.indices.contains(target) else { return }
        store.touch(items[target])
        index = target
    }
}

// MARK: - 播放页内核

struct PlayerCore: View {
    let item: PlayItem
    let canPrev: Bool
    let canNext: Bool
    var prevTitle: String = ""
    var nextTitle: String = ""
    var onPrev: () -> Void
    var onNext: () -> Void
    var onClose: () -> Void

    @EnvironmentObject private var store: AppStore
    @StateObject private var model: PlayerModel
    @State private var gs = GestureState()

    @State private var showControls = true
    @State private var toast = ""
    @State private var showToast = false
    @State private var toastToken = 0
    @State private var hideToken = 0
    @State private var sleepTarget: Date?

    init(item: PlayItem,
         canPrev: Bool,
         canNext: Bool,
         prevTitle: String = "",
         nextTitle: String = "",
         onPrev: @escaping () -> Void,
         onNext: @escaping () -> Void,
         onClose: @escaping () -> Void) {
        self.item = item
        self.canPrev = canPrev
        self.canNext = canNext
        self.prevTitle = prevTitle
        self.nextTitle = nextTitle
        self.onPrev = onPrev
        self.onNext = onNext
        self.onClose = onClose
        let urls = item.allUrls.compactMap { URL(string: $0) }
        let program = EPGStore.shared.current(for: item)?.title ?? ""
        _model = StateObject(wrappedValue: PlayerModel(urls: urls, title: item.title, subtitle: program))
    }

    private let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PlayerLayerView(model: model).ignoresSafeArea()

            VolumeHost().frame(width: 1, height: 1)

            gestureLayer

            if showControls { controls }

            if model.isBuffering && !model.failed {
                VStack(spacing: 10) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .scaleEffect(1.5)
                    if model.reconnecting {
                        Text("信号中断，正在重连…")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
            }

            if model.failed { failureView }

            if showToast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color.black.opacity(0.66), in: RoundedRectangle(cornerRadius: 10))
                        .padding(.bottom, 88)
                }
                .allowsHitTesting(false)
            }
        }
        .statusBarHidden(!showControls)
        .onAppear(perform: start)
        .onDisappear(perform: finish)
        .onChange(of: model.failed) { bad in
            store.markFailed(item, bad)
            if bad { flash("这个源打不开，可能已失效") }
        }
        .onChange(of: Int(model.sliderValue)) { value in
            if !model.isLive, value > 5, value % 10 == 0 {
                store.setPosition(Double(value), total: model.duration, for: item)
            }
        }
        .onChange(of: model.lineIndex) { index in
            if index > 0 {
                flash("已切到线路 \(index + 1)/\(model.lineCount)")
            }
        }
    }

    // MARK: 手势

    private var gestureLayer: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            handleChanged(value, width: geo.size.width)
                        }
                        .onEnded { value in
                            handleEnded(value, width: geo.size.width)
                        }
                )
                .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 24) {
                } onPressingChanged: { pressing in
                    if pressing {
                        model.startBoost()
                        if model.isPlaying { flash("2 倍速播放中") }
                    } else {
                        model.endBoost()
                    }
                }
        }
    }

    private func handleChanged(_ value: DragGesture.Value, width: CGFloat) {
        let dx = value.translation.width
        let dy = value.translation.height
        if abs(dx) < 6 && abs(dy) < 6 { return }

        if abs(dy) > abs(dx) {
            if gs.mode == 0 {
                // 左三分之一调亮度，右三分之一调音量，中间三分之一上下滑换台
                let x = value.startLocation.x
                if x < width / 3 {
                    gs.mode = 1
                } else if x > width * 2 / 3 {
                    gs.mode = 2
                } else {
                    gs.mode = 3
                }
                gs.startBrightness = UIScreen.main.brightness
                gs.startVolume = VolumeManager.shared.current
                withAnimation(.easeInOut(duration: 0.12)) { showControls = false }
            }

            if gs.mode == 3 {
                guard abs(dy) > 60 else { return }
                if dy < 0 {
                    toast = canNext ? "松手切到「\(nextTitle)」" : "已经是最后一台"
                } else {
                    toast = canPrev ? "松手切到「\(prevTitle)」" : "已经是第一台"
                }
                showToastNow()
                return
            }

            let delta = Float(-dy / 260)
            if gs.mode == 1 {
                let b = min(1, max(0, gs.startBrightness + CGFloat(delta)))
                UIScreen.main.brightness = b
                toast = "亮度 \(Int(b * 100))%"
            } else {
                let v = min(1, max(0, gs.startVolume + delta))
                VolumeManager.shared.set(v)
                toast = "音量 \(Int(v * 100))%"
            }
            showToastNow()
        } else if gs.mode == 0 && !model.isLive && abs(dx) > 8 {
            let target = max(0, min(model.duration - 1, model.sliderValue + Double(dx / max(width, 1)) * 240))
            model.setScrub(target)
            toast = "跳到 \(formatTime(target))"
            showToastNow()
        }
    }

    private func handleEnded(_ value: DragGesture.Value, width: CGFloat) {
        let dx = value.translation.width
        let dy = value.translation.height
        if abs(dx) < 12 && abs(dy) < 12 {
            handleTap(at: value.location, width: width)
        } else if gs.mode == 3 {
            if dy < -60, canNext {
                onNext()
            } else if dy > 60, canPrev {
                onPrev()
            }
        } else if gs.mode == 0 {
            model.commitScrub()
        }
        gs.reset()
        scheduleToastHide()
    }

    private func handleTap(at point: CGPoint, width: CGFloat) {
        let now = Date()
        if now.timeIntervalSince(gs.lastTap) < 0.32 {
            gs.suppressTap = true
            gs.lastTap = .distantPast
            if point.x < width * 0.3 {
                model.skip(-10)
                flash("-10 秒")
            } else if point.x > width * 0.7 {
                model.skip(10)
                flash("+10 秒")
            } else {
                model.togglePlay()
            }
            scheduleHide()
            return
        }
        gs.lastTap = now
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
            if !gs.suppressTap {
                withAnimation(.easeInOut(duration: 0.18)) { showControls.toggle() }
                if showControls { scheduleHide() }
            }
            gs.suppressTap = false
        }
    }

    // MARK: 控制条

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { close() } label: { icon("xmark", size: 13) }

                Text(item.title)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if canPrev {
                    Button { onPrev() } label: { icon("backward.end.fill", size: 10) }
                }
                if canNext {
                    Button { onNext() } label: { icon("forward.end.fill", size: 10) }
                }

                Menu {
                    ForEach(speeds, id: \.self) { value in
                        Button(speedLabel(value)) {
                            model.setRate(value)
                            flash("倍速 \(speedLabel(value))")
                        }
                    }
                } label: {
                    capsule(speedLabel(model.rate))
                }

                Menu {
                    if item.lineCount > 1 {
                        Menu("切换线路") {
                            ForEach(0..<item.lineCount, id: \.self) { idx in
                                Button {
                                    model.switchLine(idx)
                                    flash("切到线路 \(idx + 1)")
                                } label: {
                                    Text(idx == model.lineIndex ? "✓ 线路 \(idx + 1)" : "线路 \(idx + 1)")
                                }
                            }
                        }
                    }
                    Menu("画面比例") {
                        Button("适应屏幕") { model.setGravity(.resizeAspect) }
                        Button("填充屏幕") { model.setGravity(.resizeAspectFill) }
                        Button("拉伸铺满") { model.setGravity(.resize) }
                    }
                    Menu("定时暂停") {
                        Button("关闭") { setSleep(0) }
                        Button("15 分钟") { setSleep(15) }
                        Button("30 分钟") { setSleep(30) }
                        Button("60 分钟") { setSleep(60) }
                    }
                    if model.canUsePiP {
                        Button("画中画") { model.togglePiP() }
                    }
                    Button("复制播放地址") {
                        UIPasteboard.general.string = item.url
                        flash("地址已复制")
                    }
                } label: {
                    icon("ellipsis", size: 13)
                }

                AirPlayButton().frame(width: 30, height: 30)
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)

            Spacer()

            bottomBar
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if !model.isLive {
                Slider(
                    value: Binding(
                        get: { model.sliderValue },
                        set: { model.setScrub($0) }
                    ),
                    in: 0...max(model.duration, 1)
                ) { editing in
                    if !editing { model.commitScrub() }
                }
                .tint(.white)

                HStack {
                    Text(formatTime(model.sliderValue))
                    Spacer()
                    Text(formatTime(model.duration))
                }
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.85))
            } else {
                HStack(spacing: 6) {
                    Text("直播中")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.7))
                    if model.lineCount > 1 {
                        Text("· 线路 \(model.lineIndex + 1)/\(model.lineCount)")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }

            HStack(spacing: 26) {
                if model.isLive {
                    Button {
                        if canPrev { onPrev() }
                    } label: {
                        icon("backward.end.fill", size: 18)
                            .opacity(canPrev ? 1 : 0.3)
                    }
                    .disabled(!canPrev)
                } else {
                    Button { model.skip(-15); flash("-15 秒") } label: { icon("gobackward.15", size: 20) }
                }

                Button {
                    model.togglePlay()
                    scheduleHide()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                }

                if model.isLive {
                    Button {
                        if canNext { onNext() }
                    } label: {
                        icon("forward.end.fill", size: 18)
                            .opacity(canNext ? 1 : 0.3)
                    }
                    .disabled(!canNext)
                } else {
                    Button { model.skip(15); flash("+15 秒") } label: { icon("goforward.15", size: 20) }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
    }

    private var failureView: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(.orange)
            Text("这个源打不开")
                .font(.headline)
                .foregroundStyle(.white)
            Text("可能已失效或需要特殊网络环境")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 12) {
                Button("重试") { model.retry() }
                    .buttonStyle(.borderedProminent)
                    .tint(.white.opacity(0.22))
                Button("返回列表") { close() }
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .background(Color.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 16))
    }

    private func icon(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(Color.black.opacity(0.42), in: Circle())
    }

    private func capsule(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.42), in: Capsule())
    }

    // MARK: 定时暂停

    private func setSleep(_ minutes: Int) {
        guard minutes > 0 else {
            sleepTarget = nil
            flash("已关闭定时暂停")
            return
        }
        let target = Date().addingTimeInterval(Double(minutes) * 60)
        sleepTarget = target
        flash("\(minutes) 分钟后自动暂停")
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(minutes) * 60) {
            if let t = sleepTarget, abs(t.timeIntervalSince(target)) < 1 {
                model.player.pause()
                model.isPlaying = false
                sleepTarget = nil
                flash("定时已到，已暂停播放")
            }
        }
    }

    // MARK: 提示

    private func showToastNow() {
        toastToken += 1
        if !showToast {
            withAnimation(.easeInOut(duration: 0.12)) { showToast = true }
        }
    }

    private func scheduleToastHide() {
        toastToken += 1
        let token = toastToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if token == toastToken {
                withAnimation(.easeInOut(duration: 0.2)) { showToast = false }
            }
        }
    }

    private func flash(_ text: String) {
        toast = text
        showToastNow()
        scheduleToastHide()
    }

    private func scheduleHide() {
        hideToken += 1
        let token = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if token == hideToken, model.isPlaying {
                withAnimation(.easeInOut(duration: 0.2)) { showControls = false }
            }
        }
    }

    // MARK: 生命周期

    private func start() {
        let position = store.position(for: item)
        model.play(resumeAt: position)
        if position > 5 { flash("已续播到 \(formatTime(position))") }
        scheduleHide()
    }

    private func finish() {
        if !model.isLive {
            store.setPosition(model.sliderValue, total: model.duration, for: item)
        }
        model.player.pause()
    }

    private func close() {
        finish()
        onClose()
    }
}

// MARK: - 工具

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "00:00" }
    let total = Int(seconds)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%02d:%02d", m, s)
}

func speedLabel(_ value: Float) -> String {
    if value == 1 { return "1x" }
    return String(format: "%gx", value)
}
