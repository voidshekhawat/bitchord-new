import SwiftUI

struct RootTabView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var party: ListenTogetherClient

    @State private var selectedTab: Int = 0
    @State private var showNowPlaying = false
    @State private var showListenTogether = false
    @State private var showSignIn = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                NavigationStack {
                    HomeView(showListenTogether: $showListenTogether, showSignIn: $showSignIn)
                }
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(0)

                NavigationStack {
                    ExploreView()
                }
                .tabItem { Label("Explore", systemImage: "safari.fill") }
                .tag(1)

                NavigationStack {
                    SearchView()
                }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag(2)

                NavigationStack {
                    LibraryView(showSignIn: $showSignIn)
                }
                .tabItem { Label("Library", systemImage: "music.note.list") }
                .tag(3)

                NavigationStack {
                    SettingsView(showSignIn: $showSignIn, showListenTogether: $showListenTogether)
                }
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(4)
            }

            if let song = player.currentSong {
                MiniPlayerDock(song: song) {
                    showNowPlaying = true
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 56)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
        .sheet(isPresented: $showListenTogether) {
            ListenTogetherView()
        }
        .sheet(isPresented: $showSignIn) {
            SignInSheet {
                Task { await repo.refreshAccount() }
            }
        }
    }
}

private struct MiniPlayerDock: View {
    @EnvironmentObject private var player: AudioPlayerManager
    let song: Song
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ArtworkImage(urlString: song.artworkAt(ArtSize.row), cornerRadius: 8, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)

                Button {
                    player.skipNext()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
    }
}
