import SwiftUI

struct QueueSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: AudioPlayerManager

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
            }
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
