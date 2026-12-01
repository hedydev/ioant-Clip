import AVKit
import Combine
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// One native player surface for local, embedded and explicitly opened
/// direct media. Video retains AVKit's standard controls; audio exposes
/// the equivalent play/pause, elapsed time and seek bar without a black video box.
struct NativeMediaPlayer: View {
    let player: AVPlayer
    let kind: NoteMedia.Kind
    let title: String
    var artwork: CGImage? = nil

    var body: some View {
        if kind == .audio {
            AudioMediaControls(player: player, title: title, artwork: artwork)
        } else {
            #if os(macOS)
            MacNativeVideoView(player: player)
            #else
            VideoPlayer(player: player)
            #endif
        }
    }
}

#if os(macOS)
/// Avoid _AVKit_SwiftUI.VideoPlayer metadata initialization on macOS:
/// the observed 2026-12-01 crash aborts before a player status callback.
/// Host the AppKit AVPlayerView directly; retain standard AVKit controls.
struct MacNativeVideoView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = true
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player = nil
    }
}
#endif

private struct AudioMediaControls: View {
    let player: AVPlayer
    let title: String
    let artwork: CGImage?
    @State private var playing = false
    @State private var position = 0.0
    @State private var duration = 0.0
    @State private var seeking = false
    private let clock = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: LayoutMetrics.large) {
            Group {
                if let artwork {
                    Image(decorative: artwork, scale: 1).resizable().scaledToFit()
                } else {
                    Image(systemName: "waveform").font(.system(size: 64)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 240, maxHeight: 240)
            .frame(height: 160)
            .accessibilityHidden(true)
            if !title.isEmpty {
                Text(verbatim: title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
            }
            VStack(spacing: LayoutMetrics.small) {
                Slider(value: Binding(
                    get: { min(max(0, position), max(1, duration)) },
                    set: { value in
                        position = value
                        if !seeking { seek() }
                    }
                ), in: 0...max(1, duration), onEditingChanged: { editing in
                    seeking = editing
                    if !editing { seek() }
                })
                .disabled(duration <= 0)
                .accessibilityLabel(Text("reader.media.position"))
                HStack {
                    Text(verbatim: time(position))
                    Spacer()
                    Text(verbatim: duration > 0 ? time(duration) : "—:—")
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Button {
                if playing {
                    player.pause()
                } else {
                    if duration > 0, player.currentTime().seconds >= duration - 0.1 { player.seek(to: .zero) }
                    player.play()
                }
            } label: {
                Label(LocalizedStringKey(playing ? "reader.media.pause" : "reader.media.play"),
                      systemImage: playing ? "pause.fill" : "play.fill")
                    .clipActionLabel()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(LayoutMetrics.large)
        .frame(maxWidth: 420)
        .onReceive(player.publisher(for: \.timeControlStatus).receive(on: RunLoop.main)) {
            playing = $0 != .paused
        }
        .onReceive(clock) { _ in update() }
        .onAppear { update() }
    }

    private func update() {
        let total = player.currentItem?.duration.seconds ?? 0
        duration = total.isFinite && total > 0 ? total : 0
        if !seeking {
            let now = player.currentTime().seconds
            position = now.isFinite && now >= 0 ? now : 0
        }
    }
    private func seek() {
        guard duration > 0 else { return }
        player.seek(to: CMTime(seconds: min(max(0, position), duration), preferredTimescale: 600))
    }
    private func time(_ seconds: Double) -> String {
        let value = Int(min(max(0, seconds.isFinite ? seconds : 0), 10_000_000))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
