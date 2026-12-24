import SwiftUI
import AVKit
import AVFoundation
import MediaPlayer
import UIKit

// MARK: - 播放内核

final class PlayerModel: ObservableObject {
    let player: AVPlayer
    let title: String

    @Published var isPlaying = false
    @Published var isLive = false
    @Published var duration: Double = 0
    @Published var sliderValue: Double = 0
    @Published var rate: Float = 1
    @Published var gravity: AVLayerVideoGravity = .resizeAspect
    @Published var failed = false

    private var timeObserver: Any?
    private var pip: AVPictureInPictureController?
    private var scrubbing = false
    private var boostRestore: Float?

    init(url: URL, title: String) {
        self.title = title
        let asset = AVURLAsset(url: url)
        self.player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        configureAudio()
        observeTime()
        observeFailure()
    }

    deinit {
        if let o = timeObserver {
            player.removeTimeObserver(o)
        }
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: 播放控制

    func play(resumeAt: Double) {
        player.defaultRate = rate
        player.play()
        isPlaying = true
        if resumeAt > 5 {
            seek(to: resumeAt)
        }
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
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds
            if let total = self.player.currentItem?.duration.seconds, total.isFinite, total > 1 {
                self.duration = total
                self.isLive = false
            } else {
                self.isLive = true
                self.duration = 0
            }
            if !self.scrubbing, seconds.isFinite {
                self.sliderValue = seconds
            }
        }
    }

    private func observeFailure() {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.failed = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self else { return }
            if self.player.currentItem?.status != .readyToPlay {
                self.failed = true
            }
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

// MARK: - 播放页

struct PlayerScreen: View {
    let item: PlayItem

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: PlayerModel

    @State private var showControls = true
    @State private var toast = ""
    @State private var showToast = false
    @State private var lastTapDate = Date.distantPast
    @State private var suppressSingleTap = false
    @State private var hideToken = 0

    init(item: PlayItem) {
        self.item = item
        let url = URL(string: item.url) ?? URL(string: "https://127.0.0.1/")!
        _model = StateObject(wrappedValue: PlayerModel(url: url, title: item.title))
    }

    private let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PlayerLayerView(model: model)
                .ignoresSafeArea()

            gestureLayer

            if showControls {
                controls
            }

            if showToast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color.black.opacity(0.66), in: RoundedRectangle(cornerRadius: 10))
                    Spacer()
                }
                .padding(.bottom, 74)
                .transition(.opacity)
            }
        }
        .statusBarHidden(!showControls)
        .onAppear { start() }
        .onDisappear { finish() }
        .onChange(of: model.failed) { bad in
            if bad {
                store.markFailed(item, true)
                flash("加载失败：地址可能已失效")
            } else {
                store.markFailed(item, false)
            }
        }
        .onChange(of: Int(model.sliderValue)) { value in
            if !model.isLive, value > 5, value % 10 == 0 {
                store.setPosition(Double(value), for: item)
            }
        }
    }

    // MARK: 手势层

    private var gestureLayer: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in
                            let dx = value.translation.width
                            let dy = value.translation.height
                            if abs(dx) < 12 && abs(dy) < 12 {
                                handleTap(at: value.location, width: geo.size.width)
                            } else if abs(dx) > abs(dy), abs(dx) > 40, !model.isLive {
                                let delta = Double(dx / max(geo.size.width, 1)) * 240
                                model.skip(delta)
                                flashSlider(delta)
                            }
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

    // MARK: 控制条

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    close()
                } label: {
                    icon("xmark", size: 14)
                }
                Text(item.title)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Spacer(minLength: 0)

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
                    Button("适应屏幕") { model.setGravity(.resizeAspect) }
                    Button("填充屏幕") { model.setGravity(.resizeAspectFill) }
                    Button("拉伸铺满") { model.setGravity(.resize) }
                } label: {
                    icon("aspectratio", size: 15)
                }

                if model.canUsePiP {
                    Button {
                        model.togglePiP()
                    } label: {
                        icon("pip", size: 15)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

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
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Text(formatTime(model.duration))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85))
                }
            } else {
                Text("直播")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
            }

            HStack(spacing: 40) {
                Button {
                    model.skip(-15)
                    flash("-15 秒")
                } label: {
                    icon("gobackward.15", size: 22)
                }

                Button {
                    model.togglePlay()
                    scheduleHide()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white)
                        .frame(width: 60, height: 60)
                }

                Button {
                    model.skip(15)
                    flash("+15 秒")
                } label: {
                    icon("goforward.15", size: 22)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 26)
    }

    private func icon(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(Color.black.opacity(0.42), in: Circle())
    }

    private func capsule(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.black.opacity(0.42), in: Capsule())
    }

    // MARK: 交互

    private func handleTap(at point: CGPoint, width: CGFloat) {
        let now = Date()
        if now.timeIntervalSince(lastTapDate) < 0.32 {
            suppressSingleTap = true
            lastTapDate = .distantPast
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
        lastTapDate = now
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
            if !suppressSingleTap {
                toggleControls()
            }
            suppressSingleTap = false
        }
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.18)) {
            showControls.toggle()
        }
        if showControls { scheduleHide() }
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

    private func start() {
        let position = store.position(for: item)
        model.play(resumeAt: position)
        if position > 5 {
            flash("已续播到 \(formatTime(position))")
        }
        scheduleHide()
    }

    private func finish() {
        if !model.isLive {
            store.setPosition(model.sliderValue, for: item)
        }
        model.player.pause()
    }

    private func close() {
        finish()
        dismiss()
    }

    private func flash(_ text: String) {
        toast = text
        withAnimation(.easeInOut(duration: 0.15)) { showToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            withAnimation(.easeInOut(duration: 0.2)) { showToast = false }
        }
    }

    private func flashSlider(_ delta: Double) {
        let sign = delta > 0 ? "+" : ""
        flash("\(sign)\(Int(delta)) 秒")
    }
}

// MARK: - 工具

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "00:00" }
    let total = Int(seconds)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
}

func speedLabel(_ value: Float) -> String {
    if value == 1 { return "1x" }
    return String(format: "%gx", value)
}
