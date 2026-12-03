import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var party: ListenTogetherClient

    @Binding var showSignIn: Bool
    @Binding var showListenTogether: Bool

    var body: some View {
        Form {
            Section("Account") {
                if let account = repo.account {
                    HStack(spacing: 12) {
                        ArtworkImage(urlString: account.thumbnailUrl, cornerRadius: 20, size: 40)
                        VStack(alignment: .leading) {
                            Text(account.name).font(.headline)
                            Text(account.email).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if repo.channels.count > 1 {
                        ForEach(repo.channels) { ch in
                            Button {
                                Task { await InnertubeClient.shared.selectChannel(pageId: ch.pageId, dataSyncId: ch.dataSyncId) }
                            } label: {
                                HStack {
                                    Text(ch.name)
                                    Spacer()
                                    if ch.activeOnWeb { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                    Button("Sign Out", role: .destructive) {
                        Task {
                            await InnertubeClient.shared.selectChannel(pageId: nil, dataSyncId: nil)
                            await clearSession()
                        }
                    }
                } else {
                    Button("Sign in to YouTube Music") { showSignIn = true }
                }
            }

            Section("Playback") {
                Toggle("AutoPlay", isOn: $player.autoplayEnabled)
                VStack(alignment: .leading) {
                    Text("Crossfade: \(Int(player.crossfadeSeconds))s")
                    Slider(value: $player.crossfadeSeconds, in: 0...12, step: 1)
                }
            }

            Section("Listen Together") {
                TextField("Server URL", text: $party.serverUrl)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                Button("Open Listen Together") { showListenTogether = true }
            }

            Section("About") {
                LabeledContent("Version", value: "1.10.1 (43)")
                LabeledContent("License", value: "GPL-3.0")
            }
        }
        .navigationTitle("Settings")
    }

    private func clearSession() async {
        KeychainStore.set(nil, forKey: "ytm_cookie")
        await repo.refreshAccount()
    }
}
