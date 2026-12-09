import SwiftUI

struct SyncedLyricsView: View {
    @EnvironmentObject private var player: AudioPlayerManager

    let song: Song
    @State private var result: LyricsResult?
    @State private var isLoading = true
    @State private var offsetMs: Int64 = 0
    @State private var preferredSource: LyricsSource? = nil
    @State private var activeIndex: Int? = nil

    var body: some View {
        VStack(spacing: 8) {
            if isLoading {
                Spacer()
                ProgressView("Finding the words…")
                    .tint(.white)
                Spacer()
            } else if let result, !result.lines.isEmpty {
                let hasSynced = result.lines.contains { $0.timeMs > 0 }
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: hasSynced ? 20 : 14) {
                            ForEach(Array(result.lines.enumerated()), id: \.offset) { idx, line in
                                let active = hasSynced ? (activeIndex == idx) : true
                                Button {
                                    if line.timeMs > 0 { player.seek(toMs: line.timeMs) }
                                } label: {
                                    VStack(alignment: line.alignment == .trailing ? .trailing : .leading, spacing: 5) {
                                        Text(cleanLyricText(line.flattened()))
                                            .font(.system(
                                                size: hasSynced ? (active ? 24 : 20) : 18,
                                                weight: hasSynced ? (active ? .bold : .semibold) : .medium
                                            ))
                                            .foregroundStyle(active ? .white : .white.opacity(0.38))
                                            .lineSpacing(4)
                                            .multilineTextAlignment(line.alignment == .trailing ? .trailing : .leading)
                                        if let bg = line.background {
                                            Text(cleanLyricText(bg.flattened()))
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(active ? .white.opacity(0.72) : .white.opacity(0.28))
                                                .multilineTextAlignment(line.alignment == .trailing ? .trailing : .leading)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: line.alignment == .trailing ? .trailing : .leading)
                                    .scaleEffect(hasSynced ? (active ? 1.0 : 0.96) : 1.0, anchor: line.alignment == .trailing ? .trailing : .leading)
                                    .animation(.easeOut(duration: 0.2), value: activeIndex)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.vertical, hasSynced ? 96 : 20)
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.08),
                                .init(color: .black, location: 0.92),
                                .init(color: .clear, location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .onChange(of: player.currentTimeMs) { _, _ in
                        guard hasSynced else { return }
                        let now = player.currentTimeMs + offsetMs
                        let nextIdx = result.lines.indices.last { result.lines[$0].timeMs <= now }
                        if nextIdx != activeIndex {
                            activeIndex = nextIdx
                            if let nextIdx {
                                withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
                                    proxy.scrollTo(nextIdx, anchor: .center)
                                }
                            }
                        }
                    }
                }

                HStack {
                    Text("Lyrics by \(result.source.rawValue)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Stepper("Offset \(offsetMs)ms", value: $offsetMs, in: -5000...5000, step: 250)
                        .labelsHidden()
                }
            } else {
                Spacer()
                VStack(spacing: 12) {
                    Text("No lyrics found for this track")
                        .foregroundStyle(.white.opacity(0.6))
                    Button("Retry") {
                        Task {
                            isLoading = true
                            activeIndex = nil
                            result = await LyricsRepository.shared.fetchLyrics(for: song, durationMsOverride: player.durationMs, preferredSource: preferredSource)
                            isLoading = false
                        }
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
            }
        }
        .task(id: "\(song.videoId)|\(preferredSource?.rawValue ?? "")") {
            isLoading = true
            activeIndex = nil
            result = await LyricsRepository.shared.fetchLyrics(for: song, durationMsOverride: player.durationMs, preferredSource: preferredSource)
            isLoading = false
        }
    }

    private func cleanLyricText(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
