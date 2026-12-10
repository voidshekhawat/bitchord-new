import AVKit
import CoreImage.CIFilterBuiltins
import SwiftUI

private final class ArtworkMemoryCache {
    static let shared = ArtworkMemoryCache()
    let cache = NSCache<NSString, UIImage>()
    let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 150 * 1024 * 1024)
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: cfg)
    }()

    init() {
        cache.countLimit = 400
    }
}

struct ArtworkImage: View {
    let urlString: String?
    var cornerRadius: CGFloat = 10
    var size: CGFloat? = nil

    @State private var loadedImage: UIImage?

    var body: some View {
        Group {
            if let img = cachedOrLoaded {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: urlString) {
            await loadIfNeeded()
        }
    }

    private var cachedOrLoaded: UIImage? {
        if let loadedImage { return loadedImage }
        if let urlString {
            return ArtworkMemoryCache.shared.cache.object(forKey: urlString as NSString)
        }
        return nil
    }

    private func loadIfNeeded() async {
        guard let urlString, !urlString.isEmpty else {
            loadedImage = nil
            return
        }
        if let cached = ArtworkMemoryCache.shared.cache.object(forKey: urlString as NSString) {
            loadedImage = cached
            return
        }
        loadedImage = nil
        guard let url = URL(string: urlString) else { return }
        var req = URLRequest(url: url)
        req.assumesHTTP3Capable = false
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await ArtworkMemoryCache.shared.session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let uiImage = UIImage(data: data) else { return }
        ArtworkMemoryCache.shared.cache.setObject(uiImage, forKey: urlString as NSString)
        if !Task.isCancelled {
            loadedImage = uiImage
        }
    }

    private var placeholder: some View {
        ZStack {
            Color.white.opacity(0.08)
            Image(systemName: "music.note")
                .foregroundStyle(.white.opacity(0.35))
        }
    }
}

struct SongRowView: View {
    let song: Song
    var isPlaying: Bool = false
    var onTap: () -> Void
    var onPlayNext: (() -> Void)? = nil
    var onAddToQueue: (() -> Void)? = nil
    var onDownload: (() -> Void)? = nil

    @State private var swipeOffset: CGFloat = 0
    @State private var didTriggerSwipeHaptic = false
    @State private var navBrowseTarget: NavTarget?

    private struct NavTarget: Identifiable, Hashable {
        let id: String
        let title: String
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            if swipeOffset < -8 {
                HStack(spacing: 6) {
                    Image(systemName: didTriggerSwipeHaptic ? "checkmark.circle.fill" : "text.append")
                    Text(didTriggerSwipeHaptic ? "Queued" : "Queue")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(BitChordColors.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .opacity(min(1.0, Double(-swipeOffset) / 56.0))
            }

            rowContent
                .offset(x: swipeOffset)
                .gesture(
                    DragGesture(minimumDistance: 24, coordinateSpace: .local)
                        .onChanged { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            let dx = min(0, max(-96, value.translation.width))
                            swipeOffset = dx
                            if dx <= -60 && !didTriggerSwipeHaptic {
                                didTriggerSwipeHaptic = true
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            } else if dx > -60 && didTriggerSwipeHaptic {
                                didTriggerSwipeHaptic = false
                            }
                        }
                        .onEnded { value in
                            if value.translation.width <= -60 {
                                if let onAddToQueue {
                                    onAddToQueue()
                                } else {
                                    AudioPlayerManager.shared.addToQueue(song)
                                }
                            }
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                swipeOffset = 0
                                didTriggerSwipeHaptic = false
                            }
                        }
                )
        }
        .navigationDestination(item: $navBrowseTarget) { target in
            DetailView(browseId: target.id, titleHint: target.title)
        }
    }

    private var rowContent: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    ArtworkImage(urlString: song.artworkAt(ArtSize.row), cornerRadius: 8, size: 52)
                        .overlay {
                            if isPlaying {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(.black.opacity(0.45))
                                Image(systemName: "waveform")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(BitChordColors.accent)
                            }
                        }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(isPlaying ? BitChordColors.accent : .white)
                            .lineLimit(1)

                        Text(song.artist)
                            .font(.system(size: 13))
                            .foregroundStyle(BitChordColors.secondaryText)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if let duration = song.durationText, !duration.isEmpty {
                        Text(duration)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    if let onPlayNext {
                        onPlayNext()
                    } else {
                        AudioPlayerManager.shared.playNext(song)
                    }
                } label: {
                    Label("Play Next", systemImage: "text.insert")
                }

                Button {
                    if let onAddToQueue {
                        onAddToQueue()
                    } else {
                        AudioPlayerManager.shared.addToQueue(song)
                    }
                } label: {
                    Label("Add to Queue", systemImage: "text.append")
                }

                Button {
                    AudioPlayerManager.shared.startRadio(for: song)
                } label: {
                    Label("Start Song Radio", systemImage: "dot.radiowaves.left.and.right")
                }

                Button {
                    Task { await YtMusicRepository.shared.toggleLike(song: song) }
                } label: {
                    let isLiked = YtMusicRepository.shared.likedVideoIds.contains(song.videoId)
                    Label(isLiked ? "Remove from Liked" : "Like Song", systemImage: isLiked ? "heart.slash" : "heart")
                }

                Button {
                    if DownloadManager.shared.isDownloaded(song.videoId) {
                        DownloadManager.shared.remove(song.videoId)
                    } else if let onDownload {
                        onDownload()
                    } else {
                        Task { await DownloadManager.shared.download(song) }
                    }
                } label: {
                    let isDownloaded = DownloadManager.shared.isDownloaded(song.videoId)
                    Label(isDownloaded ? "Remove Download" : "Download", systemImage: isDownloaded ? "trash" : "arrow.down.circle")
                }

                if let albumId = song.albumId, !albumId.isEmpty {
                    Button {
                        navBrowseTarget = NavTarget(id: albumId, title: song.albumName ?? "Album")
                    } label: {
                        Label("Go to Album", systemImage: "square.stack")
                    }
                }

                if let artistId = song.artistId, !artistId.isEmpty {
                    Button {
                        navBrowseTarget = NavTarget(id: artistId, title: song.artist)
                    } label: {
                        Label("Go to Artist", systemImage: "person.wave.2")
                    }
                }

                if let shareUrl = URL(string: "https://music.youtube.com/watch?v=\(song.videoId)") {
                    ShareLink(item: shareUrl) {
                        Label("Share Song", systemImage: "square.and.arrow.up")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
        }
        .padding(.vertical, 6)
        .background(BitChordColors.surface)
    }
}

struct ShelfCardView: View {
    let item: ShelfItem
    var width: CGFloat = 156

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ArtworkImage(
                urlString: item.thumbnailUrl?.artworkAt(ArtSize.card),
                cornerRadius: 12,
                size: nil
            )
            .frame(width: width, height: item.isVideo ? width * 9 / 16 : width)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(BitChordColors.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

struct AirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(BitChordColors.accent)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct QRCodeView: View {
    let text: String

    var body: some View {
        if let img = generateQR(from: text) {
            Image(uiImage: img)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(12)
                .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func generateQR(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgimg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgimg)
    }
}
