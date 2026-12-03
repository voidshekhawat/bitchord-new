import SwiftUI

struct DetailView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var downloads: DownloadManager

    let browseId: String
    var params: String? = nil
    var titleHint: String = ""

    @State private var page: DetailPage?
    @State private var isLoading = true

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if let page {
                    header(page)

                    ForEach(page.songs) { song in
                        SongRowView(
                            song: song,
                            isPlaying: player.currentSong?.videoId == song.videoId,
                            onTap: { player.playSong(song, in: page.songs, sourceTitle: page.title) },
                            onPlayNext: { player.playNext(song) },
                            onAddToQueue: { player.addToQueue(song) },
                            onDownload: { Task { await downloads.download(song) } }
                        )
                        .padding(.horizontal, 16)
                    }

                    ForEach(page.sections) { shelf in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(shelf.title)
                                .font(.system(size: 19, weight: .bold))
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
                } else if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .padding(.bottom, player.currentSong == nil ? 24 : 96)
        }
        .background(BitChordColors.surface.ignoresSafeArea())
        .navigationTitle(page?.title ?? titleHint)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = true
            page = try? await repo.fetchDetail(browseId: browseId, params: params)
            isLoading = false
        }
    }

    private func header(_ page: DetailPage) -> some View {
        VStack(spacing: 14) {
            ArtworkImage(
                urlString: page.thumbnailUrl?.artworkAt(ArtSize.header),
                cornerRadius: page.type == .artist ? 90 : 16,
                size: 190
            )
            .shadow(color: .black.opacity(0.45), radius: 20, y: 8)

            VStack(spacing: 4) {
                Text(page.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                if !page.subtitle.isEmpty {
                    Text(page.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(BitChordColors.secondaryText)
                        .multilineTextAlignment(.center)
                }
            }

            if !page.songs.isEmpty {
                HStack(spacing: 12) {
                    Button {
                        if let first = page.songs.first {
                            player.playSong(first, in: page.songs, sourceTitle: page.title)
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
                        let shuffled = page.songs.shuffled()
                        if let first = shuffled.first {
                            player.shuffleEnabled = true
                            player.playSong(first, in: shuffled, sourceTitle: page.title)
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
                .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
    }
}
