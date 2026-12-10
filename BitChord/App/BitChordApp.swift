import AppIntents
import SwiftUI

@main
struct BitChordApp: App {
    @StateObject private var player = AudioPlayerManager.shared
    @StateObject private var repo = YtMusicRepository.shared
    @StateObject private var party = ListenTogetherClient.shared
    @StateObject private var downloads = DownloadManager.shared
    @StateObject private var eq = EqualizerDSP.shared

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(player)
                .environmentObject(repo)
                .environmentObject(party)
                .environmentObject(downloads)
                .environmentObject(eq)
                .preferredColorScheme(.dark)
                .tint(BitChordColors.accent)
                .task {
                    BitChordShortcuts.updateAppShortcutParameters()
                    await repo.refreshAccount()
                }
                .onOpenURL { url in
                    if let code = JamInvite.parse(url.absoluteString) {
                        Task {
                            await party.joinParty(code: code, displayName: repo.account?.name ?? "iOS Listener")
                        }
                    }
                }
        }
    }
}

// MARK: - Siri & Shortcuts (AppIntents)

struct PlayLikedSongsIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Liked Songs"
    static var description = IntentDescription("Plays your Liked Songs in BitChord.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let repo = YtMusicRepository.shared
        if repo.combinedLikedSongs.isEmpty && repo.isSignedIn {
            await repo.loadLibrary(force: true)
        }
        let songs = repo.combinedLikedSongs
        guard let first = songs.first else {
            return .result(dialog: "You don't have any Liked Songs yet.")
        }
        AudioPlayerManager.shared.playSong(first, in: songs, sourceTitle: "Liked Songs")
        return .result(dialog: "Playing Liked Songs on BitChord.")
    }
}

struct PlayDailyMixIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Daily Mix"
    static var description = IntentDescription("Plays your personalized Daily Mix in BitChord.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let recs = RecommendationEngine.shared
        if recs.mixes.isEmpty {
            await recs.refreshMixes(force: false)
        }
        guard let mix = recs.mixes.first, let first = mix.songs.first else {
            return .result(dialog: "Play or like a few songs first to build your Daily Mix.")
        }
        AudioPlayerManager.shared.playSong(first, in: mix.songs, sourceTitle: mix.title)
        return .result(dialog: "Playing \(mix.title) on BitChord.")
    }
}

struct TogglePlaybackIntent: AppIntent {
    static var title: LocalizedStringResource = "Play or Pause BitChord"
    static var description = IntentDescription("Toggles playback in BitChord.")

    @MainActor
    func perform() async throws -> some IntentResult {
        AudioPlayerManager.shared.togglePlayPause()
        return .result()
    }
}

struct SkipTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Skip Track in BitChord"
    static var description = IntentDescription("Skips to the next track in BitChord.")

    @MainActor
    func perform() async throws -> some IntentResult {
        AudioPlayerManager.shared.skipNext()
        return .result()
    }
}

struct BitChordShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayLikedSongsIntent(),
            phrases: [
                "Play Liked Songs on \(.applicationName)",
                "Play my Liked Songs in \(.applicationName)"
            ],
            shortTitle: "Play Liked Songs",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: PlayDailyMixIntent(),
            phrases: [
                "Play my Daily Mix on \(.applicationName)",
                "Play Daily Mix in \(.applicationName)"
            ],
            shortTitle: "Play Daily Mix",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: TogglePlaybackIntent(),
            phrases: [
                "Play or pause \(.applicationName)",
                "Pause \(.applicationName)"
            ],
            shortTitle: "Play / Pause",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: SkipTrackIntent(),
            phrases: [
                "Next song on \(.applicationName)",
                "Skip track in \(.applicationName)"
            ],
            shortTitle: "Next Track",
            systemImageName: "forward.fill"
        )
    }
}
