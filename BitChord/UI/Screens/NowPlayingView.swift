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
                    ScrubberSectionView()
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

}

private struct ScrubberSectionView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @ObservedObject private var progress = PlaybackProgress.shared

    @State private var isDragging = false
    @State private var dragProgress: Double = 0

    var body: some View {
        let total = max(1.0, Double(progress.durationMs))
        let current = isDragging ? dragProgress * total : Double(progress.currentTimeMs)
        let clamped = min(1.0, max(0.0, current / total))

        VStack(spacing: 6) {
            ScrubberSlider(
                value: clamped,
                onDragChanged: { val in
                    isDragging = true
                    dragProgress = val
                },
                onDragEnded: { val in
                    isDragging = false
                    player.seek(toMs: Int64(val * total))
                }
            )
            .frame(height: 28)
            .onChange(of: player.currentSong?.videoId) { _, _ in
                isDragging = false
                dragProgress = 0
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

    private func formatMs(_ ms: Int64) -> String {
        let sec = max(0, ms / 1000)
        return String(format: "%d:%02d", sec / 60, sec % 60)
    }
}

private struct ScrubberSlider: UIViewRepresentable {
    var value: Double
    var onDragChanged: (Double) -> Void
    var onDragEnded: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onDragChanged: onDragChanged, onDragEnded: onDragEnded)
    }

    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider()
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.minimumTrackTintColor = .white
        slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.24)
        slider.thumbTintColor = .white
        slider.isContinuous = true
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.ended(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }

    func updateUIView(_ uiView: UISlider, context: Context) {
        context.coordinator.onDragChanged = onDragChanged
        context.coordinator.onDragEnded = onDragEnded
        if !uiView.isTracking {
            uiView.value = Float(value)
        }
    }

    final class Coordinator: NSObject {
        var onDragChanged: (Double) -> Void
        var onDragEnded: (Double) -> Void

        init(onDragChanged: @escaping (Double) -> Void, onDragEnded: @escaping (Double) -> Void) {
            self.onDragChanged = onDragChanged
            self.onDragEnded = onDragEnded
        }

        @objc func changed(_ sender: UISlider) {
            if sender.isTracking {
                onDragChanged(Double(sender.value))
            } else {
                onDragEnded(Double(sender.value))
            }
        }

        @objc func ended(_ sender: UISlider) {
            onDragEnded(Double(sender.value))
        }
    }
}
