import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var repo: YtMusicRepository
    @EnvironmentObject private var party: ListenTogetherClient
    @EnvironmentObject private var downloads: DownloadManager

    @Binding var showSignIn: Bool
    @Binding var showListenTogether: Bool

    @State private var downloadsBytes: Int64 = 0
    @State private var cacheBytes: Int64 = 0
    @State private var showRemoveAllConfirm = false
    @State private var preferLossless = true
    @State private var sourceCount = 0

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

            Section {
                Toggle("Prefer Lossless Sources", isOn: $preferLossless)
                    .onChange(of: preferLossless) { _, newValue in
                        Task {
                            await ModuleSourceRunner.shared.setPreferLossless(newValue)
                            await StreamResolver.shared.clearCache()
                        }
                    }
                NavigationLink {
                    LosslessSourcesView()
                } label: {
                    LabeledContent("Custom Lossless Sources", value: "\(sourceCount)")
                }
            } header: {
                Text("Lossless Audio")
            } footer: {
                Text("Add a BitChord/SoundFean addon URL, HTTP JSON resolver, or JavaScript module to stream FLAC/Hi-Res audio before falling back to YouTube Music.")
            }

            Section("Storage & Offline") {
                LabeledContent("Downloaded Songs", value: "\(downloads.downloadedSongs.count) (\(formatBytes(downloadsBytes)))")
                LabeledContent("Artwork & Network Cache", value: formatBytes(cacheBytes))

                Button("Clear Cache") {
                    downloads.clearCache()
                    refreshStorageStats()
                }

                Button("Remove All Downloads", role: .destructive) {
                    showRemoveAllConfirm = true
                }
                .disabled(downloads.downloadedSongs.isEmpty && downloadsBytes == 0)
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
        .onAppear {
            refreshStorageStats()
            Task {
                preferLossless = await ModuleSourceRunner.shared.isPreferLossless()
                sourceCount = await ModuleSourceRunner.shared.getSources().filter(\.isEnabled).count
            }
        }
        .onChange(of: downloads.downloadedSongs.count) { _, _ in
            refreshStorageStats()
        }
        .confirmationDialog(
            "Remove all downloaded songs?",
            isPresented: $showRemoveAllConfirm,
            titleVisibility: .visible
        ) {
            Button("Remove All Downloads", role: .destructive) {
                downloads.removeAllDownloads()
                refreshStorageStats()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes all offline audio files and cached lyrics from this device.")
        }
    }

    private func refreshStorageStats() {
        downloadsBytes = downloads.totalDownloadsBytes()
        cacheBytes = downloads.totalCacheBytes()
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func clearSession() async {
        KeychainStore.set(nil, forKey: "ytm_cookie")
        await repo.refreshAccount()
    }
}

private struct LosslessSourcesView: View {
    @State private var sources: [ModuleSourceConfig] = []
    @State private var showAddSheet = false
    @State private var testResultText: String?
    @State private var isTesting = false

    var body: some View {
        List {
            if sources.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No Custom Sources Configured")
                            .font(.headline)
                        Text("Tap + to paste a BitChord / SoundFean addon URL (e.g. https://host/.../manifest.json or base URL), an HTTP JSON endpoint template, or a JavaScript resolveStream module.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            } else {
                Section("Configured Sources") {
                    ForEach(sources) { src in
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(isOn: Binding(
                                get: { src.isEnabled },
                                set: { enabled in
                                    Task {
                                        await ModuleSourceRunner.shared.setEnabled(name: src.name, enabled: enabled)
                                        await StreamResolver.shared.clearCache()
                                        await reload()
                                    }
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(src.name).font(.headline)
                                    Text(src.kind == .httpEndpoint ? src.endpointTemplate : "JavaScript Module")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Button {
                                Task { await runTest(src) }
                            } label: {
                                Label(isTesting ? "Testing…" : "Test Resolver", systemImage: "waveform.badge.magnifyingglass")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderless)
                            .disabled(isTesting)
                        }
                        .padding(.vertical, 2)
                    }
                    .onDelete { offsets in
                        Task {
                            for idx in offsets {
                                await ModuleSourceRunner.shared.remove(name: sources[idx].name)
                            }
                            await StreamResolver.shared.clearCache()
                            await reload()
                        }
                    }
                }
            }

            if let testResultText {
                Section("Last Test Result") {
                    Text(testResultText)
                        .font(.caption)
                        .foregroundStyle(testResultText.hasPrefix("Success:") ? .green : .red)
                }
            }
        }
        .navigationTitle("Lossless Sources")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            AddLosslessSourceSheet { newSource in
                Task {
                    await ModuleSourceRunner.shared.upsert(newSource)
                    await StreamResolver.shared.clearCache()
                    await reload()
                }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        sources = await ModuleSourceRunner.shared.getSources()
    }

    private func runTest(_ source: ModuleSourceConfig) async {
        isTesting = true
        defer { isTesting = false }
        do {
            let res = try await ModuleSourceRunner.shared.testSource(
                source,
                title: "Blinding Lights",
                artist: "The Weeknd",
                videoId: "4NRXx6U8ABQ"
            )
            testResultText = "Success: \(res.quality) • \(res.mimeType) • \(res.kbps) kbps"
        } catch {
            testResultText = "Error: \(error.localizedDescription)"
        }
    }
}

private struct AddLosslessSourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (ModuleSourceConfig) -> Void

    @State private var name = ""
    @State private var kind: ModuleSourceKind = .httpEndpoint
    @State private var endpointTemplate = ""
    @State private var headersJSON = ""
    @State private var script = """
    function resolveStream(track) {
      // Return { url, quality: "LOSSLESS", mimeType: "audio/flac", kbps: 1411 }
      return null;
    }
    """

    var body: some View {
        NavigationStack {
            Form {
                Section("Source Info") {
                    TextField("Name (e.g. Qobuz Lossless)", text: $name)
                    Picker("Type", selection: $kind) {
                        ForEach(ModuleSourceKind.allCases) { k in
                            Text(k.rawValue).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if kind == .httpEndpoint {
                    Section {
                        TextField("https://addon-host/path or .../manifest.json", text: $endpointTemplate)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        TextField("Optional Headers JSON (e.g. {\"Authorization\":\"Bearer ...\"})", text: $headersJSON)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    } header: {
                        Text("Addon or Endpoint URL")
                    } footer: {
                        Text("Paste a BitChord / SoundFean addon base URL (or /manifest.json) to search and stream automatically, or a custom endpoint template using {title}, {artist}, {videoId}, or {query}.")
                    }
                } else {
                    Section {
                        TextEditor(text: $script)
                            .frame(minHeight: 160)
                            .font(.system(.caption, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    } header: {
                        Text("JavaScript Module")
                    }
                }
            }
            .navigationTitle("Add Lossless Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let config = ModuleSourceConfig(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            kind: kind,
                            endpointTemplate: endpointTemplate.trimmingCharacters(in: .whitespacesAndNewlines),
                            script: script,
                            headersJSON: headersJSON,
                            isEnabled: true
                        )
                        onSave(config)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (kind == .httpEndpoint && endpointTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }
        }
    }
}
