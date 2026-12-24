import SwiftUI
import AVKit
import Foundation

struct PlayerScreen: View {
    let item: PlayItem

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer
    @State private var rate: Float = 1
    @State private var hint: String = ""
    @State private var showHint = false

    private let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    init(item: PlayItem) {
        self.item = item
        if let url = URL(string: item.url) {
            _player = State(initialValue: AVPlayer(url: url))
        } else {
            _player = State(initialValue: AVPlayer())
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            VideoPlayer(player: player)
                .ignoresSafeArea()

            HStack(spacing: 10) {
                Button {
                    close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.45), in: Circle())
                }

                Text(item.title)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)

                Spacer(minLength: 0)

                Menu {
                    ForEach(speeds, id: \.self) { v in
                        Button(speedTitle(v)) { setRate(v) }
                    }
                } label: {
                    Text(speedTitle(rate))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.45), in: Capsule())
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            if showHint {
                VStack {
                    Spacer()
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 10))
                        .padding(.bottom, 90)
                        .padding(.horizontal, 24)
                    Spacer()
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(true)
        .onAppear {
            start()
            scheduleTimeoutCheck()
        }
        .onDisappear {
            player.pause()
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) { note in
            if let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error {
                flash("播放中断：\(err.localizedDescription)")
            }
        }
    }

    private func speedTitle(_ v: Float) -> String {
        if v == 1 { return "1x" }
        return String(format: "%gx", v)
    }

    private func start() {
        player.defaultRate = rate
        player.play()
        if rate != 1 {
            player.rate = rate
        }
    }

    private func setRate(_ v: Float) {
        rate = v
        player.defaultRate = v
        if player.rate > 0 {
            player.rate = v
        }
        flash("倍速 \(speedTitle(v))")
    }

    private func scheduleTimeoutCheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            guard let current = player.currentItem else { return }
            if current.status == .failed {
                flash("加载失败：\(current.error?.localizedDescription ?? "源不可用")")
            } else if current.status != .readyToPlay {
                flash("加载超时，检查网络或地址是否有效")
            }
        }
    }

    private func close() {
        player.pause()
        dismiss()
    }

    private func flash(_ text: String) {
        hint = text
        withAnimation(.easeInOut(duration: 0.2)) { showHint = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            withAnimation(.easeInOut(duration: 0.2)) { showHint = false }
        }
    }
}
