import SwiftUI

struct QueueSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: AudioPlayerManager

    @State private var recommended: [Song] = []
    @State private var isLoadingRecs = false

    var body: some View {
        NavigationStack {
            List {
                if let current = player.currentSong {
                    Section("Now Playing") {
                        SongRowView(song: current, isPlaying: true, onTap: {})
                    }
                }
                let upcoming = player.timeline.enumerated().filter { $0.offset > player.currentIndex }
                if !upcoming.isEmpty {
                    Section("Up Next") {
                        ForEach(upcoming, id: \.element.id) { idx, song in
                            SongRowView(song: song, isPlaying: false) {
                                player.playAt(index: idx)
                            }
                        }
                        .onDelete { offsets in
                            let indices = offsets.map { upcoming[$0].offset }.sorted(by: >)
                            for i in indices { player.timeline.remove(at: i) }
                        }
                    }
                }

                if player.currentSong != nil {
                    Section {
                        if isLoadingRecs && recommended.isEmpty {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Finding similar tracks…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } else if !recommended.isEmpty {
                            ForEach(recommended) { song in
                                HStack(spacing: 12) {
                                    ArtworkImage(urlString: song.artworkAt(ArtSize.row), cornerRadius: 8, size: 46)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(song.title)
                                            .font(.system(size: 14, weight: .medium))
                                            .lineLimit(1)
                                        Text(song.artist)
                                            .font(.system(size: 12))
                                            .foregroundStyle(BitChordColors.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button {
                                        player.addToQueue(song)
                                        recommended.removeAll { $0.videoId == song.videoId }
                                    } label: {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.system(size: 22))
                                            .foregroundStyle(BitChordColors.accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    } header: {
                        HStack {
                            Text("Recommended")
                            Spacer()
                            Button {
                                Task { await loadRecommendations() }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: player.currentSong?.videoId) {
                await loadRecommendations()
            }
        }
    }

    private func loadRecommendations() async {
        guard !player.timeline.isEmpty else { return }
        isLoadingRecs = true
        defer { isLoadingRecs = false }
        let seeds: [Song]
        if let cur = player.currentSong {
            seeds = [cur] + Array(player.timeline.prefix(2))
        } else {
            seeds = Array(player.timeline.prefix(2))
        }
        let existing = Set(player.timeline.map(\.videoId))
        recommended = await RecommendationEngine.shared.queueRecommendations(basedOn: seeds, excluding: existing)
    }
}
