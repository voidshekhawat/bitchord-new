import AVKit
import CoreImage.CIFilterBuiltins
import SwiftUI

private final class ArtworkMemoryCache {
    static let shared = ArtworkMemoryCache()
    let cache = NSCache<NSString, UIImage>()
    let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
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

    var body: some View {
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

                Menu {
                    if let onPlayNext {
                        Button("Play Next", systemImage: "text.insert", action: onPlayNext)
                    }
                    if let onAddToQueue {
                        Button("Add to Queue", systemImage: "text.append", action: onAddToQueue)
                    }
                    if let onDownload {
                        Button("Download", systemImage: "arrow.down.circle", action: onDownload)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 32, height: 32)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
