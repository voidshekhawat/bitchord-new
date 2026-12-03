import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var downloads: DownloadManager

    @State private var query = ""
    @State private var filter: SearchFilter = .all
    @State private var suggestions: [String] = []
    @State private var results: [SearchResult] = []
    @State private var isSearching = false

    var body: some View {
        VStack(spacing: 10) {
            PillSegmentedControl(items: SearchFilter.allCases, selection: $filter) { $0.rawValue }
                .padding(.horizontal, 16)
                .onChange(of: filter) { _, _ in
                    if !query.isEmpty { Task { await runSearch() } }
                }

            if isSearching {
                Spacer()
                ProgressView("Searching…")
                Spacer()
            } else if results.isEmpty && !suggestions.isEmpty {
                List(suggestions, id: \.self) { s in
                    Button {
                        query = s
                        Task { await runSearch() }
                    } label: {
                        Label(s, systemImage: "magnifyingglass")
                            .foregroundStyle(.white)
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
            } else if results.isEmpty {
                ContentUnavailableView(
                    "Search YouTube Music",
                    systemImage: "magnifyingglass",
                    description: Text("Artists, Songs, Lyrics and More")
                )
            } else {
                List(results) { row in
                    switch row {
                    case .topTrack(let song), .track(let song):
                        SongRowView(
                            song: song,
                            isPlaying: player.currentSong?.videoId == song.videoId,
                            onTap: { player.playSong(song) },
                            onPlayNext: { player.playNext(song) },
                            onAddToQueue: { player.addToQueue(song) },
                            onDownload: { Task { await downloads.download(song) } }
                        )
                        .listRowBackground(Color.clear)
                    case .browse(let item):
                        NavigationLink {
                            DetailView(browseId: item.browseId, titleHint: item.title)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkImage(urlString: item.thumbnailUrl?.artworkAt(ArtSize.row), cornerRadius: item.type == .artist ? 26 : 8, size: 52)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.white)
                                    Text(item.subtitle)
                                        .font(.system(size: 13))
                                        .foregroundStyle(BitChordColors.secondaryText)
                                }
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
            }
        }
        .background(BitChordColors.surface.ignoresSafeArea())
        .navigationTitle("Search")
        .searchable(text: $query, prompt: "Artists, Songs, Lyrics and More")
        .onSubmit(of: .search) { Task { await runSearch() } }
        .onChange(of: query) { _, newValue in
            if newValue.isEmpty {
                results = []
                suggestions = []
            } else {
                Task {
                    suggestions = (try? await repo.searchSuggestions(input: newValue)) ?? []
                }
            }
        }
    }

    private func runSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        suggestions = []
        if let res = try? await repo.search(query: trimmed, filter: filter) {
            results = res.rows
        }
        isSearching = false
    }
}
