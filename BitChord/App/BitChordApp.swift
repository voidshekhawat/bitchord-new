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
