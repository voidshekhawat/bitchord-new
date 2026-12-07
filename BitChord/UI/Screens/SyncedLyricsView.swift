import SwiftUI

struct SyncedLyricsView: View {
    @EnvironmentObject private var player: AudioPlayerManager

    let song: Song
    @State private var result: LyricsResult?
    @State private var isLoading = true
    @State private var offsetMs: Int64 = 0
    @State private var preferredSource: LyricsSource? = nil

    var body: some View {
        VStack(spacing: 8) {
            if isLoading {
                Spacer()
                ProgressView("Finding the words…")
                    .tint(.white)
                Spacer()
            } else if let result, !result.lines.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(result.lines.enumerated()), id: \.offset) { idx, line in
                                let active = isActiveLine(idx: idx, lines: result.lines)
                                Button {
                                    if line.timeMs > 0 { player.seek(toMs: line.timeMs) }
                                } label: {
                                    VStack(alignment: line.alignment == .trailing ? .trailing : .leading, spacing: 4) {
                                        Text(line.flattened())
                                            .font(.system(size: active ? 24 : 20, weight: active ? .bold : .semibold))
                                            .foregroundStyle(active ? .white : .white.opacity(0.42))
                                            .multilineTextAlignment(line.alignment == .trailing ? .trailing : .leading)
                                        if let bg = line.background {
                                            Text(bg.flattened())
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(active ? .white.opacity(0.75) : .white.opacity(0.32))
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: line.alignment == .trailing ? .trailing : .leading)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.vertical, 24)
                    }
                    .onChange(of: player.currentTimeMs) { _, _ in
                        if let activeIdx = result.lines.indices.last(where: { result.lines[$0].timeMs <= player.currentTimeMs + offsetMs }) {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                proxy.scrollTo(activeIdx, anchor: .center)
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
            result = await LyricsRepository.shared.fetchLyrics(for: song, durationMsOverride: player.durationMs, preferredSource: preferredSource)
            isLoading = false
        }
    }

    private func isActiveLine(idx: Int, lines: [LyricLine]) -> Bool {
        let now = player.currentTimeMs + offsetMs
        let start = lines[idx].timeMs
        let nextStart = idx + 1 < lines.count ? lines[idx + 1].timeMs : Int64.max
        return start > 0 && now >= start && now < nextStart
    }
}
