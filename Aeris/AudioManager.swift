import Foundation
import AVFoundation
import MediaPlayer
import UIKit

@MainActor
final class PlayerStore: ObservableObject {
    @Published var queue: [Track] = []
    @Published var currentIndex: Int? = nil
    @Published var isPlaying: Bool = false
    @Published var isLoading: Bool = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var repeatMode: RepeatMode = .off
    @Published var lyrics: [LyricLine] = []
    @Published var showNowPlaying: Bool = false
    @Published var showLogin: Bool = false
    @Published var isSignedIn: Bool = YouTubeMusicClient.shared.isSignedIn
    @Published var homeTracks: [Track] = []
    @Published var libraryTracks: [Track] = []
    @Published var searchResults: [Track] = []
    @Published var errorMessage: String? = nil

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var artworkImage: UIImage? = nil
    private var artworkForId: String = ""

    var currentTrack: Track? {
        guard let idx = currentIndex, idx >= 0, idx < queue.count else { return nil }
        return queue[idx]
    }

    init() {
        configureAudioSession()
        configureRemoteCommands()
        Task {
            await refreshHome()
            if isSignedIn {
                await refreshLibrary()
            }
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
            try session.setActive(true)
        } catch {
            errorMessage = "No se pudo iniciar la sesión de audio: \(error.localizedDescription)"
        }
    }

    private func configureRemoteCommands() {
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        cc.changePlaybackPositionCommand.isEnabled = true
        cc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: posEvent.positionTime) }
            return .success
        }
    }

    func refreshHome() async {
        homeTracks = await YouTubeMusicClient.shared.fetchHome()
    }

    func refreshLibrary() async {
        libraryTracks = await YouTubeMusicClient.shared.fetchLibrary()
    }

    func search(_ query: String) async {
        searchResults = await YouTubeMusicClient.shared.search(query: query)
    }

    func onSignedIn(cookie: String) {
        YouTubeMusicClient.shared.cookieHeader = cookie
        isSignedIn = YouTubeMusicClient.shared.isSignedIn
        showLogin = false
        Task {
            await refreshHome()
            await refreshLibrary()
        }
    }

    func signOut() {
        YouTubeMusicClient.shared.signOut()
        isSignedIn = false
        libraryTracks = []
    }

    func play(track: Track, in list: [Track]) {
        queue = list.isEmpty ? [track] : list
        currentIndex = queue.firstIndex(where: { $0.id == track.id }) ?? 0
        Task { await loadCurrent() }
    }

    func loadCurrent() async {
        guard let track = currentTrack else { return }
        isLoading = true
        errorMessage = nil
        position = 0
        duration = track.durationSeconds
        lyrics = []
        artworkImage = nil
        artworkForId = ""
        updateNowPlayingInfo()

        Task {
            let loadedLyrics = await YouTubeMusicClient.shared.fetchLyrics(for: track)
            if self.currentTrack?.id == track.id {
                self.lyrics = loadedLyrics
            }
        }

        Task {
            if let url = track.highResCoverURL,
               let (data, _) = try? await URLSession.shared.data(from: url),
               let img = UIImage(data: data),
               self.currentTrack?.id == track.id {
                self.artworkImage = img
                self.artworkForId = track.id
                self.updateNowPlayingInfo()
            }
        }

        guard let streamURL = await YouTubeMusicClient.shared.resolveStreamURL(videoId: track.id) else {
            isLoading = false
            errorMessage = "No se pudo obtener el audio de '\(track.title)'."
            return
        }

        guard currentTrack?.id == track.id else { return }
        cleanupObservers()

        let item = AVPlayerItem(url: streamURL)
        if player == nil {
            player = AVPlayer(playerItem: item)
        } else {
            player?.replaceCurrentItem(with: item)
        }

        player?.play()
        isPlaying = true
        isLoading = false

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player?.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let secs = time.seconds
                if secs.isFinite && secs >= 0 {
                    self.position = secs
                }
                if let dur = self.player?.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                    self.duration = dur
                }
                self.updateNowPlayingInfo()
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleTrackEnded()
            }
        }

        updateNowPlayingInfo()
    }

    private func cleanupObservers() {
        if let obs = timeObserver {
            player?.removeTimeObserver(obs)
            timeObserver = nil
        }
        if let endObs = endObserver {
            NotificationCenter.default.removeObserver(endObs)
            endObserver = nil
        }
    }

    private func handleTrackEnded() {
        if repeatMode == .one {
            seek(to: 0)
            resume()
        } else {
            next(autoAdvance: true)
        }
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlayingInfo()
    }

    func resume() {
        configureAudioSession()
        player?.play()
        isPlaying = true
        updateNowPlayingInfo()
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, max(duration, seconds)))
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player?.seek(to: target)
        position = clamped
        updateNowPlayingInfo()
    }

    func next(autoAdvance: Bool = false) {
        guard !queue.isEmpty, let idx = currentIndex else { return }
        if idx + 1 < queue.count {
            currentIndex = idx + 1
            Task { await loadCurrent() }
        } else if repeatMode == .all || !autoAdvance {
            currentIndex = 0
            Task { await loadCurrent() }
        } else {
            pause()
            seek(to: 0)
        }
    }

    func previous() {
        guard !queue.isEmpty, let idx = currentIndex else { return }
        if position > 3 {
            seek(to: 0)
            return
        }
        if idx > 0 {
            currentIndex = idx - 1
        } else {
            currentIndex = queue.count - 1
        }
        Task { await loadCurrent() }
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    private func updateNowPlayingInfo() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let img = artworkImage, artworkForId == track.id {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
