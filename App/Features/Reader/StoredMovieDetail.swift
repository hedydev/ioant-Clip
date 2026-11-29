import AVKit
import Combine
import SwiftUI

/// Only typed, app-owned media references reach the local file player.
/// Browser HTML cannot request arbitrary file URLs. Never load an entire movie as Data.
struct StoredMovieDetail: View {
    let reference: MediaFileStore.Reference
    @State private var player: AVPlayer?
    @State private var url: URL?
    @State private var prepared = false
    @State private var failed = false

    var body: some View {
        VStack(spacing: LayoutMetrics.medium) {
            if let player, let item = player.currentItem, !failed {
                VideoPlayer(player: player)
                    .onReceive(item.publisher(for: \.status).receive(on: RunLoop.main)) {
                        if $0 == .failed { failed = true }
                    }
            } else if !prepared {
                ReaderLoadingView()
            } else {
                ContentUnavailableView("reader.media.fileUnavailable", systemImage: "film")
            }
            if let url, !failed {
                ShareLink(item: url) {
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
            url = nil
            let root = LibraryLocation.v2Root.appendingPathComponent("assets", isDirectory: true)
            let local = await Task.detached(priority: .userInitiated) {
                guard let asset = reference.asset else { return nil as URL? }
                return try? ClipAssetStore(root: root).file(for: asset)
            }.value
            guard !Task.isCancelled else { return }
            if let local {
                url = local
                player = AVPlayer(url: local)
            }
            prepared = true
        }
        .onDisappear { player?.pause() }
    }
}
