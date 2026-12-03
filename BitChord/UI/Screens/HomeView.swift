import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var party: ListenTogetherClient

    @Binding var showListenTogether: Bool
    @Binding var showSignIn: Bool

    @State private var shelves: [HomeShelf] = []
    @State private var isLoading = true
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                moodStrip

                if isLoading && shelves.isEmpty {
                    ProgressView("Loading Home…")
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else if let errorText, shelves.isEmpty {
                    VStack(spacing: 12) {
                        Text(errorText).foregroundStyle(.secondary)
                        Button("Retry") { Task { await loadHome() } }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    ForEach(shelves) { shelf in
                        shelfSection(shelf)
                    }
                }
            }
            .padding(.bottom, player.currentSong == nil ? 24 : 96)
        }
        .background(BitChordColors.surface.ignoresSafeArea())
        .navigationTitle("BitChord")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                BitChordLogoMark(size: 26)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showListenTogether = true
                } label: {
                    Image(systemName: party.connectionState == .live ? "person.2.wave.2.fill" : "person.2")
                        .foregroundStyle(party.connectionState == .live ? BitChordColors.accent : .white)
                }
                Button {
                    showSignIn = true
                } label: {
                    if let thumb = repo.account?.thumbnailUrl {
                        ArtworkImage(urlString: thumb, cornerRadius: 14, size: 28)
                    } else {
                        Image(systemName: "person.crop.circle")
                    }
                }
            }
        }
        .refreshable { await loadHome() }
        .task {
            if shelves.isEmpty { await loadHome() }
        }
    }

    private var moodStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TopPickMood.allCases.filter(\.isCoreMood)) { mood in
                    NavigationLink {
                        DetailView(browseId: TopPickMood.categoryBrowseId, params: mood.params, titleHint: mood.title)
                    } label: {
                        Text(mood.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.white.opacity(0.1), in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func shelfSection(_ shelf: HomeShelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if !shelf.subtitle.isEmpty {
                    Text(shelf.subtitle.uppercased())
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                Text(shelf.title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 16)

            if shelf.layout == .list {
                VStack(spacing: 2) {
                    ForEach(shelf.items.prefix(8)) { item in
                        if let vid = item.videoId {
                            let song = Song(videoId: vid, title: item.title, artist: item.subtitle, thumbnailUrl: item.thumbnailUrl, isVideo: item.isVideo)
                            SongRowView(
                                song: song,
                                isPlaying: player.currentSong?.videoId == vid,
                                onTap: { player.playSong(song) },
                                onPlayNext: { player.playNext(song) },
                                onAddToQueue: { player.addToQueue(song) }
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(shelf.items) { item in
                            if let browseId = item.browseId {
                                NavigationLink {
                                    DetailView(browseId: browseId, titleHint: item.title)
                                } label: {
                                    ShelfCardView(item: item)
                                }
                                .buttonStyle(.plain)
                            } else if let vid = item.videoId {
                                let song = Song(videoId: vid, title: item.title, artist: item.subtitle, thumbnailUrl: item.thumbnailUrl, isVideo: item.isVideo)
                                Button {
                                    player.playSong(song)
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
    }

    private func loadHome() async {
        isLoading = true
        errorText = nil
        do {
            let feed = try await repo.fetchHome()
            shelves = feed.shelves
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }
}
