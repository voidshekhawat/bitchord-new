import AVFoundation
import Combine
import Foundation
import MediaPlayer
import UIKit

enum RepeatMode: String, CaseIterable, Sendable {
    case off, all, one
}

@MainActor
final class PlaybackProgress: ObservableObject {
    static let shared = PlaybackProgress()
    @Published var currentTimeMs: Int64 = 0
    @Published var durationMs: Int64 = 0
}

@MainActor
final class AudioPlayerManager: ObservableObject {
    static let shared = AudioPlayerManager()

    @Published var timeline: [Song] = []
    @Published var currentIndex: Int = -1
    @Published var isPlaying: Bool = false
    @Published var isBuffering: Bool = false

    var currentTimeMs: Int64 {
        get { PlaybackProgress.shared.currentTimeMs }
        set { PlaybackProgress.shared.currentTimeMs = newValue }
    }

    var durationMs: Int64 {
        get { PlaybackProgress.shared.durationMs }
        set { PlaybackProgress.shared.durationMs = newValue }
    }
    @Published var repeatMode: RepeatMode = .off
    @Published var shuffleEnabled: Bool = false
    @Published var autoplayEnabled: Bool = true
    @Published var crossfadeSeconds: Double = UserDefaults.standard.double(forKey: "crossfade_seconds") {
        didSet { UserDefaults.standard.set(crossfadeSeconds, forKey: "crossfade_seconds") }
    }
    @Published var activeStreamInfo: ResolvedStream?
    @Published var playbackError: String?

    var currentSong: Song? {
        guard currentIndex >= 0 && currentIndex < timeline.count else { return nil }
        return timeline[currentIndex]
    }

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private var resourceLoader: StreamResourceLoader?
    private var isSeeking: Bool = false
    private var seekGeneration: Int = 0
    private var loadGeneration: Int = 0
    private var nowPlayingArtwork: (videoId: String, artwork: MPMediaItemArtwork)?
    private var fetchingArtworkVideoId: String?

    init() {
        configureAudioSession()
        configureRemoteCommands()
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipNext() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipPrevious() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(toMs: Int64(posEvent.positionTime * 1000)) }
            return .success
        }
    }

    func playSong(_ song: Song, in context: [Song] = [], sourceTitle: String? = nil) {
        if context.isEmpty {
            let entry = QueueTimeline.asQueueEntry(song, tier: .context)
            timeline = [entry]
            currentIndex = 0
            Task { await refillAutoplayIfNeeded(seed: entry) }
        } else {
            timeline = context.map { QueueTimeline.asQueueEntry($0, tier: .context) }
            currentIndex = timeline.firstIndex(where: { $0.videoId == song.videoId }) ?? 0
        }
        Task { await loadAndPlay(at: currentIndex) }
    }

    func startRadio(for song: Song) {
        let entry = QueueTimeline.asQueueEntry(song, tier: .context)
        timeline = [entry]
        currentIndex = 0
        Task {
            await loadAndPlay(at: 0)
            let radio = await RecommendationEngine.shared.buildRadio(for: song)
            let extras = radio.dropFirst().map { QueueTimeline.asQueueEntry($0, tier: .autoplay) }
            let existing = Set(self.timeline.map(\.videoId))
            self.timeline.append(contentsOf: extras.filter { !existing.contains($0.videoId) })
        }
    }

    func playAt(index: Int) {
        guard index >= 0 && index < timeline.count else { return }
        currentIndex = index
        Task { await loadAndPlay(at: index) }
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlayingInfo()
    }

    func resume() {
        player?.play()
        isPlaying = true
        updateNowPlayingInfo()
    }

    func seek(toMs ms: Int64) {
        let clamped = max(0, ms)
        let cmTime = CMTime(value: clamped, timescale: 1000)
        let tol = CMTime(seconds: 0.25, preferredTimescale: 1000)
        seekGeneration += 1
        let gen = seekGeneration
        isSeeking = true
        currentTimeMs = clamped
        updateNowPlayingInfo()
        player?.currentItem?.cancelPendingSeeks()
        player?.seek(to: cmTime, toleranceBefore: tol, toleranceAfter: tol) { [weak self] finished in
            Task { @MainActor in
                guard let self, gen == self.seekGeneration else { return }
                self.isSeeking = false
                if finished, let secs = self.player?.currentTime().seconds, secs.isFinite && secs >= 0 {
                    self.currentTimeMs = Int64(secs * 1000)
                }
                if self.isPlaying && self.player?.timeControlStatus == .paused {
                    self.player?.play()
                }
                self.updateNowPlayingInfo()
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, gen == self.seekGeneration, self.isSeeking else { return }
            self.isSeeking = false
        }
    }

    func skipNext() {
        if let current = currentSong, durationMs > 45_000, currentTimeMs < 20_000 {
            RecommendationEngine.shared.recordSkip(current)
        }
        if repeatMode == .one {
            seek(toMs: 0)
            resume()
            return
        }
        if currentIndex + 1 < timeline.count {
            currentIndex += 1
            Task { await loadAndPlay(at: currentIndex) }
        } else if repeatMode == .all, !timeline.isEmpty {
            currentIndex = 0
            Task { await loadAndPlay(at: 0) }
        }
    }

    func skipPrevious() {
        if currentTimeMs > QueueTimeline.backRestartsAfterMs {
            seek(toMs: 0)
            return
        }
        if currentIndex > 0 {
            currentIndex -= 1
            Task { await loadAndPlay(at: currentIndex) }
        } else {
            seek(toMs: 0)
        }
    }

    func playNext(_ song: Song) {
        QueueTimeline.insertPlayNext(song, into: &timeline, currentIndex: currentIndex)
    }

    func addToQueue(_ song: Song) {
        QueueTimeline.appendToUserQueue(song, into: &timeline, currentIndex: currentIndex)
    }

    private func teardownCurrentPlayer() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        statusObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        resourceLoader = nil
    }

    private func loadAndPlay(at index: Int) async {
        guard index >= 0 && index < timeline.count else { return }
        loadGeneration += 1
        let gen = loadGeneration
        let song = timeline[index]

        teardownCurrentPlayer()
        isSeeking = false
        seekGeneration += 1
        isPlaying = false
        isBuffering = true
        playbackError = nil
        currentTimeMs = 0
        durationMs = song.durationMillis
        updateNowPlayingInfo()

        do {
            let item: AVPlayerItem
            if let localUrl = DownloadManager.shared.localAudioUrl(for: song.videoId) {
                item = AVPlayerItem(url: localUrl)
                activeStreamInfo = nil
            } else {
                let resolved = try await StreamResolver.shared.resolve(videoId: song.videoId, title: song.title, artist: song.artist)
                guard gen == self.loadGeneration else { return }
                activeStreamInfo = resolved
                if resolved.mimeType.contains("mpegURL") {
                    self.resourceLoader = nil
                    item = AVPlayerItem(url: resolved.url)
                } else {
                    let loader = StreamResourceLoader(url: resolved.url, headers: resolved.headers, mimeType: resolved.mimeType)
                    self.resourceLoader = loader
                    let asset = AVURLAsset(url: loader.customAssetURL())
                    asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "com.music.bitchord.loader.delegate"))
                    item = AVPlayerItem(asset: asset)
                }
            }

            if let audioMix = await EqualizerAudioTap.makeAudioMix(for: item.asset) {
                item.audioMix = audioMix
            }
            guard gen == self.loadGeneration else { return }

            let newPlayer = AVPlayer(playerItem: item)
            self.player = newPlayer
            observePlayer(newPlayer, item: item)
            newPlayer.play()
            isPlaying = true
            isBuffering = false
            RecommendationEngine.shared.recordPlay(song)
            updateNowPlayingInfo()

            if index + 1 < timeline.count {
                let nextSong = timeline[index + 1]
                if DownloadManager.shared.localAudioUrl(for: nextSong.videoId) == nil {
                    Task.detached(priority: .utility) {
                        _ = try? await StreamResolver.shared.resolve(videoId: nextSong.videoId, title: nextSong.title, artist: nextSong.artist)
                    }
                }
            }

            if autoplayEnabled && index >= timeline.count - 2 {
                await refillAutoplayIfNeeded(seed: song)
            }
        } catch {
            isBuffering = false
            isPlaying = false
            playbackError = error.localizedDescription
        }
    }

    private func observePlayer(_ player: AVPlayer, item: AVPlayerItem) {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 1000)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.isSeeking && self.isPlaying && player.timeControlStatus != .paused {
                    let secs = time.seconds
                    if secs.isFinite && secs >= 0 {
                        let ms = Int64(secs * 1000)
                        self.currentTimeMs = self.durationMs > 0 ? min(ms, self.durationMs) : ms
                    }
                }
                let prevDur = self.durationMs
                let dur = item.duration.seconds
                if dur.isFinite && dur > 0 {
                    self.durationMs = Int64(dur * 1000)
                } else if let rangeEnd = item.seekableTimeRanges.last?.timeRangeValue.end.seconds,
                          rangeEnd.isFinite && rangeEnd > 0 {
                    self.durationMs = Int64(rangeEnd * 1000)
                }
                if abs(self.durationMs - prevDur) > 500 || (prevDur == 0 && self.durationMs > 0) {
                    self.updateNowPlayingInfo()
                }
            }
        }
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                if item.status == .readyToPlay {
                    let dur = item.duration.seconds
                    if dur.isFinite && dur > 0 {
                        self?.durationMs = Int64(dur * 1000)
                    }
                    self?.updateNowPlayingInfo()
                } else if item.status == .failed {
                    self?.isBuffering = false
                    self?.isPlaying = false
                    if let err = item.error as NSError? {
                        let underlying = (err.userInfo[NSUnderlyingErrorKey] as? NSError)?.localizedDescription
                        self?.playbackError = [err.localizedDescription, underlying, "(\(err.domain): \(err.code))"]
                            .compactMap { $0 }
                            .joined(separator: " ")
                    } else {
                        self?.playbackError = "AVPlayer failed to load stream"
                    }
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                if let current = self?.currentSong {
                    RecommendationEngine.shared.recordCompletion(current)
                }
                self?.skipNext()
            }
        }
    }

    private func refillAutoplayIfNeeded(seed: Song) async {
        guard autoplayEnabled else { return }
        if let candidates = try? await YtMusicRepository.shared.fetchWatchQueue(videoId: seed.videoId) {
            let ranked = RecommendationEngine.shared.rankCandidates(candidates, excluding: Set(timeline.map(\.videoId)))
            let added = QueueTimeline.extendAutoplay(existing: timeline, candidates: ranked)
            timeline.append(contentsOf: added)
        }
    }

    private func updateNowPlayingInfo() {
        guard let song = currentSong else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(currentTimeMs) / 1000.0,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if durationMs > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = Double(durationMs) / 1000.0
        }
        if let album = song.albumName {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if nowPlayingArtwork?.videoId != song.videoId {
            fetchLockScreenArtwork(for: song)
        }
        if let cached = nowPlayingArtwork, cached.videoId == song.videoId {
            info[MPMediaItemPropertyArtwork] = cached.artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func fetchLockScreenArtwork(for song: Song) {
        guard fetchingArtworkVideoId != song.videoId else { return }
        let vid = song.videoId
        if let localArt = DownloadManager.cachedArtworkUrl(for: vid),
           let data = try? Data(contentsOf: localArt),
           let img = UIImage(data: data) {
            let artwork = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            self.nowPlayingArtwork = (vid, artwork)
            return
        }
        guard let urlStr = song.artworkAt(ArtSize.player), let url = URL(string: urlStr) else { return }
        fetchingArtworkVideoId = vid

        Task {
            var req = URLRequest(url: url)
            req.assumesHTTP3Capable = false
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let img = UIImage(data: data) else {
                await MainActor.run {
                    if self.fetchingArtworkVideoId == vid { self.fetchingArtworkVideoId = nil }
                }
                return
            }
            let artwork = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            await MainActor.run {
                self.nowPlayingArtwork = (vid, artwork)
                if self.fetchingArtworkVideoId == vid { self.fetchingArtworkVideoId = nil }
                if self.currentSong?.videoId == vid {
                    self.updateNowPlayingInfo()
                }
            }
        }
    }
}
