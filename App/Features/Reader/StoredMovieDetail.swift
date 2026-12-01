import AVKit
import Combine
import SwiftUI

/// Only typed, app-owned media references reach the native player.
/// No browser markup can supply a local file path.
struct StoredMediaDetail: View {
    let reference: MediaFileStore.Reference
    let title: String
    @State private var player: AVPlayer?
    @State private var file: LocalMediaPlaybackFile?
    @State private var artwork: CGImage?
    @State private var prepared = false
    @State private var failed = false

    private var kind: NoteMedia.Kind { reference.kind == .audio ? .audio : .video }

    var body: some View {
        VStack(spacing: LayoutMetrics.medium) {
            if let player, let item = player.currentItem, !failed {
                NativeMediaPlayer(player: player, kind: kind, title: title, artwork: artwork)
                    .onReceive(item.publisher(for: \.status).receive(on: RunLoop.main)) {
                        if $0 == .failed { failed = true; player.pause() }
                    }
            } else if !prepared {
                ReaderLoadingView()
            } else {
                ContentUnavailableView("reader.media.fileUnavailable", systemImage: kind == .audio ? "waveform" : "film")
            }
            // Even an unsupported codec remains a saved, shareable original.
            if let file {
                ShareLink(item: file.url) {
                    Label("reader.media.share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .padding(.bottom, LayoutMetrics.medium)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: reference.id) {
            prepared = false
            failed = false
            player?.pause()
            player = nil
            file = nil
            artwork = nil
            let root = LibraryLocation.v2Root.appendingPathComponent("assets", isDirectory: true)
            let worker = Task.detached(priority: .userInitiated) { [reference] in
                try? LocalMediaPlaybackFile(reference: reference, store: ClipAssetStore(root: root))
            }
            let local = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            if let local {
                file = local
                let presentation = await LocalMediaPlayback.presentation(url: local.url, audio: kind == .audio)
                guard !Task.isCancelled else { return }
                artwork = presentation.cover
                if presentation.playable {
                    let next = AVPlayer(url: local.url)
                    player = next
                    next.play()
                } else { failed = true }
            }
            prepared = true
        }
        .onDisappear { player?.pause() }
    }
}

/// The same cover and player used in the Media tab, also available in Original.
struct StoredMediaCard: View {
    let reference: MediaFileReference
    let title: String
    let parentSize: CGSize
    let thumbnails: MediaThumbnailStore
    @State private var showing = false

    var body: some View {
        let media = NoteMedia.stored(reference, title: title)
        Button { showing = true } label: {
            VStack(spacing: LayoutMetrics.medium) {
                MediaThumbnailView(media: media, id: reference.id, thumbnails: thumbnails, showPlayBadge: true)
                    .frame(height: 200)
                Text(verbatim: media.title).font(.subheadline.weight(.medium)).lineLimit(2)
            }
            .frame(maxWidth: 420)
            .padding(LayoutMetrics.large)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(LayoutMetrics.large)
        .sheet(isPresented: $showing) {
            ClipSheet(title: "reader.media", size: .large, parentSize: parentSize) {
                ClipMediaDetail(media: media)
            }
        }
    }
}
