import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var downloads: DownloadManager
    @StateObject private var spotifyImports = SpotifyImportStore.shared

    @Binding var showSignIn: Bool
    @State private var showSpotifyImport = false
    @State private var libraryPage: LibraryPage?
    @State private var isLoading = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                Button {
                    showSpotifyImport = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "square.and.arrow.down.on.square.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Import Spotify")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("From a playlist link")
                                .font(.system(size: 13))
                                .foregroundStyle(BitChordColors.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .padding(14)
                    .background(BitChordColors.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)

                if !spotifyImports.playlists.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Imported from Spotify")
                            .font(.system(size: 20, weight: .bold))
                            .padding(.horizontal, 16)
                        ForEach(spotifyImports.playlists) { imported in
                            NavigationLink {
                                ImportedPlaylistDetailView(playlist: imported)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkImage(urlString: imported.songs.first?.artworkAt(ArtSize.row), cornerRadius: 8, size: 52)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(imported.title)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.white)
                                        Text("\(imported.songs.count) songs")
                                            .font(.system(size: 13))
                                            .foregroundStyle(BitChordColors.secondaryText)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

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

                let combinedLikes: [Song] = {
                    let remote = libraryPage?.likedSongs ?? []
                    var seen = Set(repo.likedSongs.map(\.videoId))
                    return repo.likedSongs + remote.filter { seen.insert($0.videoId).inserted }
                }()
                if !combinedLikes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Liked Music")
                            .font(.system(size: 20, weight: .bold))
                            .padding(.horizontal, 16)
                        ForEach(combinedLikes) { song in
                            SongRowView(
                                song: song,
                                isPlaying: player.currentSong?.videoId == song.videoId,
                                onTap: { player.playSong(song, in: combinedLikes) },
                                onPlayNext: { player.playNext(song) },
                                onAddToQueue: { player.addToQueue(song) },
                                onDownload: { Task { await downloads.download(song) } }
                            )
                            .padding(.horizontal, 16)
                        }
                    }
                }

                if !repo.isSignedIn {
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
        .sheet(isPresented: $showSpotifyImport) {
            SpotifyImportSheet()
        }
        .refreshable { await loadLibrary() }
        .onChange(of: repo.isSignedIn) { _, signedIn in
            if signedIn {
                Task { await loadLibrary() }
            } else {
                libraryPage = nil
            }
        }
        .task {
            if repo.isSignedIn && libraryPage == nil {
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

private struct ImportedPlaylistDetailView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var downloads: DownloadManager
    let playlist: ImportedPlaylist

    var body: some View {
        List(playlist.songs) { song in
            SongRowView(
                song: song,
                isPlaying: player.currentSong?.videoId == song.videoId,
                onTap: { player.playSong(song, in: playlist.songs, sourceTitle: playlist.title) },
                onPlayNext: { player.playNext(song) },
                onAddToQueue: { player.addToQueue(song) },
                onDownload: { Task { await downloads.download(song) } }
            )
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .background(BitChordColors.surface.ignoresSafeArea())
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
