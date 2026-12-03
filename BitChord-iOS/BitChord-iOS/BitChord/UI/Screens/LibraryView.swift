import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var downloads: DownloadManager

    @Binding var showSignIn: Bool
    @State private var libraryPage: LibraryPage?
    @State private var isLoading = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if !downloads.downloadedSongs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Downloaded")
                            .font(.system(size: 20, weight: .bold))
                            .padding(.horizontal, 16)
                        ForEach(downloads.downloadedSongs) { song in
                            SongRowView(
                                song: song,
                                isPlaying: player.currentSong?.videoId == song.videoId,
                                onTap: { player.playSong(song, in: downloads.downloadedSongs) }
                            )
                            .padding(.horizontal, 16)
                        }
                    }
                }

                if repo.account == nil {
                    VStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.system(size: 44))
                            .foregroundStyle(BitChordColors.accent)
                        Text("Sign in to YouTube Music")
                            .font(.title3.bold())
                        Text("Sign in to your Google account to see your liked songs, playlists, and YouTube Music history.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Sign in with Google") { showSignIn = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity)
                } else if isLoading && libraryPage == nil {
                    ProgressView("Loading Library…")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if let page = libraryPage {
                    ForEach(page.shelves) { shelf in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(shelf.title)
                                .font(.system(size: 20, weight: .bold))
                                .padding(.horizontal, 16)
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 14) {
                                    ForEach(shelf.items) { item in
                                        if let bid = item.browseId {
                                            NavigationLink {
                                                DetailView(browseId: bid, titleHint: item.title)
                                            } label: {
                                                ShelfCardView(item: item)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }

                    if !page.likedSongs.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Liked Music")
                                .font(.system(size: 20, weight: .bold))
                                .padding(.horizontal, 16)
                            ForEach(page.likedSongs) { song in
                                SongRowView(
                                    song: song,
                                    isPlaying: player.currentSong?.videoId == song.videoId,
                                    onTap: { player.playSong(song, in: page.likedSongs) },
                                    onPlayNext: { player.playNext(song) },
                                    onAddToQueue: { player.addToQueue(song) },
                                    onDownload: { Task { await downloads.download(song) } }
                                )
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, player.currentSong == nil ? 24 : 96)
        }
        .background(BitChordColors.surface.ignoresSafeArea())
        .navigationTitle("Library")
        .refreshable { await loadLibrary() }
        .task {
            if repo.account != nil && libraryPage == nil {
                await loadLibrary()
            }
        }
    }

    private func loadLibrary() async {
        isLoading = true
        libraryPage = try? await repo.fetchLibrary()
        isLoading = false
    }
}
