import SwiftUI

struct ExploreView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository

    @State private var shelves: [HomeShelf] = []
    @State private var moodSections: [MoodGenreSection] = []
    @State private var isLoading = true

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if isLoading && shelves.isEmpty && moodSections.isEmpty {
                    ProgressView("Loading Explore…")
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    ForEach(shelves) { shelf in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(shelf.title)
                                .font(.system(size: 20, weight: .bold))
                                .padding(.horizontal, 16)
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
                                            Button { player.playSong(song) } label: {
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

                    ForEach(moodSections) { section in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(section.title)
                                .font(.system(size: 20, weight: .bold))
                                .padding(.horizontal, 16)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                ForEach(section.items) { mood in
                                    NavigationLink {
                                        DetailView(browseId: mood.browseId, params: mood.params, titleHint: mood.title)
                                    } label: {
                                        HStack {
                                            RoundedRectangle(cornerRadius: 2)
                                                .fill(BitChordColors.accent)
                                                .frame(width: 4, height: 26)
                                            Text(mood.title)
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Spacer()
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 12)
                                        .background(BitChordColors.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
            .padding(.bottom, player.currentSong == nil ? 24 : 96)
        }
        .background(BitChordColors.surface.ignoresSafeArea())
        .navigationTitle("Explore")
        .task {
            guard shelves.isEmpty else { return }
            isLoading = true
            if let res = try? await repo.fetchExplore() {
                shelves = res.shelves
                moodSections = res.moods
            }
            isLoading = false
        }
    }
}
