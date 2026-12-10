import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var party: ListenTogetherClient
    @StateObject private var recs = RecommendationEngine.shared

    @Binding var showListenTogether: Bool
    @Binding var showSignIn: Bool

    @State private var shelves: [HomeShelf] = []
    @State private var isLoading = true
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                moodStrip

                if !recs.mixes.isEmpty {
                    madeForYouSection
                }

                if !recs.recentHistory.isEmpty {
                    jumpBackInSection
                }

                if isLoading && shelves.isEmpty {
                    ProgressView("Loading Home…")
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else if let errorText, shelves.isEmpty {
                    VStack(spacing: 12) {
                        Text(errorText).foregroundStyle(.secondary)
                        Button("Retry") { Task { await loadHome(forceMixes: true) } }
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
        .refreshable { await loadHome(forceMixes: true) }
        .task {
            if shelves.isEmpty {
                await loadHome(forceMixes: false)
            } else {
                await recs.refreshMixes(force: false)
            }
        }
    }

    private var madeForYouSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("PERSONALIZED")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                    Text("Made For You")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                }
                Spacer()
                if recs.isGeneratingMixes {
                    ProgressView()
                        .scaleEffect(0.8)
                }
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(recs.mixes) { mix in
                        NavigationLink {
                            MixDetailView(mix: mix)
                        } label: {
                            MixCardView(mix: mix)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var jumpBackInSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Jump Back In")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(recs.recentHistory.prefix(12)) { song in
                        Button {
                            player.playSong(song)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ArtworkImage(urlString: song.artworkAt(ArtSize.card), cornerRadius: 12, size: 128)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(song.artist)
                                        .font(.system(size: 12))
                                        .foregroundStyle(BitChordColors.secondaryText)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 128, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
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

    private func loadHome(forceMixes: Bool) async {
        isLoading = true
        errorText = nil
        async let homeTask: () = {
            do {
                let feed = try await repo.fetchHome()
                shelves = feed.shelves
            } catch {
                errorText = error.localizedDescription
            }
        }()
        async let mixTask: () = recs.refreshMixes(force: forceMixes)
        _ = await (homeTask, mixTask)
        isLoading = false
    }
}

private struct MixCardView: View {
    let mix: PersonalizedMix

    private var gradientColors: [Color] {
        switch mix.theme {
        case .dailyMix:
            return [Color(red: 0.14, green: 0.65, blue: 0.48), Color(red: 0.08, green: 0.24, blue: 0.32)]
        case .discoverWeekly:
            return [Color(red: 0.42, green: 0.24, blue: 0.82), Color(red: 0.15, green: 0.12, blue: 0.35)]
        case .onRepeat:
            return [BitChordColors.accent, Color(red: 0.55, green: 0.12, blue: 0.28)]
        case .artistMix:
            return [Color(red: 0.85, green: 0.42, blue: 0.14), Color(red: 0.32, green: 0.14, blue: 0.12)]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing)

                if mix.songs.count >= 4 {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)], spacing: 2) {
                        ForEach(mix.songs.prefix(4)) { s in
                            ArtworkImage(urlString: s.artworkAt(ArtSize.row), cornerRadius: 0, size: 75)
                        }
                    }
                    .opacity(0.82)
                } else if let first = mix.songs.first {
                    ArtworkImage(urlString: first.artworkAt(ArtSize.card), cornerRadius: 0, size: 152)
                        .opacity(0.82)
                }

                LinearGradient(
                    colors: [.clear, .black.opacity(0.75)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(mix.badge)
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.85))
                    Text(mix.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(10)
            }
            .frame(width: 152, height: 152)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text(mix.subtitle)
                .font(.system(size: 12))
                .foregroundStyle(BitChordColors.secondaryText)
                .lineLimit(2)
                .frame(width: 152, alignment: .leading)
        }
    }
}

private struct MixDetailView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var downloads: DownloadManager
    let mix: PersonalizedMix

    @State private var savedToLibrary = false
    @State private var isSaving = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(mix.badge)
                        .font(.caption.bold())
                        .foregroundStyle(BitChordColors.accent)
                    Text(mix.title)
                        .font(.title2.bold())
                    Text("\(mix.subtitle) • \(mix.songs.count) songs")
                        .font(.subheadline)
                        .foregroundStyle(BitChordColors.secondaryText)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                HStack(spacing: 12) {
                    Button {
                        if let first = mix.songs.first {
                            player.playSong(first, in: mix.songs, sourceTitle: mix.title)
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
                        let shuffled = mix.songs.shuffled()
                        if let first = shuffled.first {
                            player.shuffleEnabled = true
                            player.playSong(first, in: shuffled, sourceTitle: mix.title)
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

                ForEach(mix.songs) { song in
                    SongRowView(
                        song: song,
                        isPlaying: player.currentSong?.videoId == song.videoId,
                        onTap: { player.playSong(song, in: mix.songs, sourceTitle: mix.title) },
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
        .navigationTitle(mix.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if repo.isSignedIn {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await saveMixToYouTube() }
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Image(systemName: savedToLibrary ? "checkmark.circle.fill" : "plus.circle")
                                .foregroundStyle(savedToLibrary ? .green : .white)
                        }
                    }
                    .disabled(isSaving || savedToLibrary)
                }
            }
        }
    }

    private func saveMixToYouTube() async {
        isSaving = true
        defer { isSaving = false }
        if let ytId = try? await InnertubeClient.shared.createPlaylist(title: mix.title, description: mix.subtitle) {
            try? await InnertubeClient.shared.addToPlaylist(playlistId: ytId, videoIds: mix.songs.map(\.videoId))
            savedToLibrary = true
        }
    }
}
