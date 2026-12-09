import SwiftUI

struct NowPlayingView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository

    @State private var artworkColors: ArtworkColors = .default
    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var showEq = false
    @State private var showStats = false
    @State private var isDraggingScrubber = false
    @State private var dragProgress: Double = 0

    var body: some View {
        ZStack {
            ArtworkMeshBackdrop(colors: artworkColors)

            VStack(spacing: 18) {
                Capsule()
                    .fill(.white.opacity(0.35))
                    .frame(width: 40, height: 5)
                    .padding(.top, 10)

                if let song = player.currentSong {
                    if showLyrics {
                        SyncedLyricsView(song: song)
                    } else {
                        artworkSection(song)
                    }

                    if let err = player.playbackError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                    titleAndLikeRow(song)
                    scrubberSection
                    transportControls
                    bottomBar(song)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .sheet(isPresented: $showQueue) { QueueSheetView() }
        .sheet(isPresented: $showEq) { EqualizerSheetView() }
        .alert("Stats for Nerds", isPresented: $showStats) {
            Button("OK", role: .cancel) {}
        } message: {
            if let info = player.activeStreamInfo {
                Text("Client: \(info.clientName)\nCodec: \(info.mimeType)\nBitrate: \(info.kbps) kbps\nLoudness: \(info.loudnessDb.map { String(format: "%.1f dB", $0) } ?? "N/A")\nTrace: \(info.diagnostics.isEmpty ? "Primary" : info.diagnostics)")
            } else {
                Text("Playing from local offline cache")
            }
        }
    }

    private func artworkSection(_ song: Song) -> some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            AsyncImage(url: song.artworkAt(ArtSize.player).flatMap(URL.init)) { phase in
                switch phase {
                case .success(let img):
                    img.resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: .black.opacity(0.45), radius: 28, y: 12)
                        .task(id: song.videoId) {
                            if let urlStr = song.artworkAt(ArtSize.row),
                               let url = URL(string: urlStr),
                               let (data, _) = try? await URLSession.shared.data(from: url),
                               let ui = UIImage(data: data) {
                                withAnimation(.easeInOut(duration: 0.8)) {
                                    artworkColors = PaletteQuantizer.extractColors(from: ui)
                                }
                            }
                        }
                default:
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(.white.opacity(0.1))
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            .scaleEffect(player.isPlaying ? 1.0 : 0.92)
            .animation(.spring(response: 0.45, dampingFraction: 0.72), value: player.isPlaying)

            if let info = player.activeStreamInfo, info.isLossless {
                LosslessBadge(label: "Lossless", isHiRes: info.kbps > 1500)
            }
            Spacer(minLength: 0)
        }
    }

    private func titleAndLikeRow(_ song: Song) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(song.artist)
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            Spacer()
            Button {
                Task { await repo.toggleLike(song: song) }
            } label: {
                let liked = repo.likedVideoIds.contains(song.videoId)
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.system(size: 22))
                    .foregroundStyle(liked ? BitChordColors.accent : .white.opacity(0.85))
            }
        }
    }

    private var scrubberSection: some View {
        let total = max(1.0, Double(player.durationMs))
        let current = isDraggingScrubber ? dragProgress * total : Double(player.currentTimeMs)
        let clampedProgress = min(1.0, max(0.0, current / total))
        return VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { clampedProgress },
                    set: { newVal in
                        let clamped = min(1.0, max(0.0, newVal))
                        dragProgress = clamped
                        if !isDraggingScrubber {
                            player.seek(toMs: Int64(clamped * total))
                        }
                    }
                ),
                in: 0...1,
                onEditingChanged: { editing in
                    if editing {
                        dragProgress = clampedProgress
                        isDraggingScrubber = true
                    } else {
                        isDraggingScrubber = false
                        player.seek(toMs: Int64(dragProgress * total))
                    }
                }
            )
            .tint(.white)
            .task(id: dragProgress) {
                guard isDraggingScrubber else { return }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if !Task.isCancelled {
                    isDraggingScrubber = false
                }
            }

            HStack {
                Text(formatMs(Int64(current)))
                Spacer()
                Text("-\(formatMs(max(0, Int64(total - current))))")
            }
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(.white.opacity(0.6))
        }
    }

    private var transportControls: some View {
        HStack(spacing: 42) {
            Button { player.skipPrevious() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 30))
            }
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 46))
                    .frame(width: 64, height: 64)
            }
            Button { player.skipNext() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30))
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 6)
    }

    private func bottomBar(_ song: Song) -> some View {
        HStack {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { showLyrics.toggle() }
            } label: {
                Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 20))
                    .foregroundStyle(showLyrics ? BitChordColors.accent : .white.opacity(0.8))
            }

            Spacer()

            AirPlayRoutePicker()
                .frame(width: 28, height: 28)

            Spacer()

            Button { showEq = true } label: {
                Image(systemName: "slider.vertical.3")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.8))
            }

            Spacer()

            Button { showQueue = true } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.8))
            }

            Spacer()

            Menu {
                Button("Stats for Nerds", systemImage: "info.circle") { showStats = true }
                Button(player.repeatMode == .one ? "Repeat: One" : (player.repeatMode == .all ? "Repeat: All" : "Repeat: Off"), systemImage: "repeat") {
                    let all = RepeatMode.allCases
                    let idx = all.firstIndex(of: player.repeatMode) ?? 0
                    player.repeatMode = all[(idx + 1) % all.count]
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(.top, 4)
    }

    private func formatMs(_ ms: Int64) -> String {
        let sec = max(0, ms / 1000)
        return String(format: "%d:%02d", sec / 60, sec % 60)
    }
}
