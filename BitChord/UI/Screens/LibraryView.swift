import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var downloads: DownloadManager
    @StateObject private var spotifyImports = SpotifyImportStore.shared

    @Binding var showSignIn: Bool
    @State private var showSpotifyImport = false

    private var likedCount: Int {
        repo.combinedLikedSongs.count
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                NavigationLink {
                    LikedSongsDetailView()
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            LinearGradient(
                                colors: [BitChordColors.accent, Color(red: 0.55, green: 0.12, blue: 0.35)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Image(systemName: "heart.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Liked Songs")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("\(likedCount) \(likedCount == 1 ? "song" : "songs")")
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
                                        Text("\(imported.songs.count) \(imported.songs.count == 1 ? "song" : "songs")")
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
                } else if repo.isLoadingLibrary && repo.libraryPage == nil {
                    ProgressView("Loading Library…")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if let page = repo.libraryPage {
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
                                                ShelfCardView(item: item, width: 136)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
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
        .refreshable { await repo.loadLibrary(force: true) }
        .onChange(of: repo.isSignedIn) { _, signedIn in
            if signedIn {
                Task { await repo.loadLibrary(force: true) }
            } else {
                repo.libraryPage = nil
            }
        }
        .task {
            await repo.loadLibrary()
        }
    }
}

private struct LikedSongsDetailView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var downloads: DownloadManager

    private var songs: [Song] {
        repo.combinedLikedSongs
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if songs.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "heart")
                            .font(.system(size: 38))
                            .foregroundStyle(.white.opacity(0.4))
                        Text("No Liked Songs Yet")
                            .font(.headline)
                        Text("Tap the heart on any song in Now Playing to save it here.")
                            .font(.subheadline)
                            .foregroundStyle(BitChordColors.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                    .padding(.horizontal, 24)
                } else {
                    HStack(spacing: 12) {
                        Button {
                            if let first = songs.first {
                                player.playSong(first, in: songs, sourceTitle: "Liked Songs")
                            }
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(BitChordColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            let shuffled = songs.shuffled()
                            if let first = shuffled.first {
                                player.shuffleEnabled = true
                                player.playSong(first, in: shuffled, sourceTitle: "Liked Songs")
                            }
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    ForEach(songs) { song in
                        SongRowView(
                            song: song,
                            isPlaying: player.currentSong?.videoId == song.videoId,
                            onTap: { player.playSong(song, in: songs, sourceTitle: "Liked Songs") },
                            onPlayNext: { player.playNext(song) },
                            onAddToQueue: { player.addToQueue(song) },
                            onDownload: { Task { await downloads.download(song) } }
                        )
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.bottom, player.currentSong == nil ? 24 : 96)
        }
        .background(BitChordColors.surface.ignoresSafeArea())
        .navigationTitle("Liked Songs")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await repo.loadLibrary(force: true) }
    }
}

private struct ImportedPlaylistDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var downloads: DownloadManager
    let playlist: ImportedPlaylist

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if !playlist.songs.isEmpty {
                    HStack(spacing: 12) {
                        Button {
                            if let first = playlist.songs.first {
                                player.playSong(first, in: playlist.songs, sourceTitle: playlist.title)
                            }
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(BitChordColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            let shuffled = playlist.songs.shuffled()
                            if let first = shuffled.first {
                                player.shuffleEnabled = true
                                player.playSong(first, in: shuffled, sourceTitle: playlist.title)
                            }
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }

                ForEach(playlist.songs) { song in
                    SongRowView(
                        song: song,
                        isPlaying: player.currentSong?.videoId == song.videoId,
                        onTap: { player.playSong(song, in: playlist.songs, sourceTitle: playlist.title) },
                        onPlayNext: { player.playNext(song) },
                        onAddToQueue: { player.addToQueue(song) },
                        onDownload: { Task { await downloads.download(song) } }
                    )
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, player.currentSong == nil ? 24 : 96)
        }
        .background(BitChordColors.surface.ignoresSafeArea())
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    SpotifyImportStore.shared.remove(id: playlist.id)
                    dismiss()
                } label: {
                    Image(systemName: "trash")
                }
            }
        }
    }
}
