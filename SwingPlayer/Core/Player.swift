import AVFoundation
import AppKit
import MediaPlayer
import Observation

enum RepeatMode {
    case off, all, one
}

@Observable
final class Player {
    var client: SubsonicClient?

    private(set) var queue: [Song] = []
    private(set) var currentIndex: Int?
    private(set) var radio: RadioStation?
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var shuffle = false
    var repeatMode: RepeatMode = .off
    var volume: Double {
        didSet {
            avPlayer.volume = Float(volume)
            UserDefaults.standard.set(volume, forKey: "volume")
        }
    }

    @ObservationIgnored let avPlayer = AVPlayer()
    @ObservationIgnored private var originalQueue: [Song] = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var scrobbled = false
    @ObservationIgnored private var artwork: NSImage?

    var currentSong: Song? {
        guard let currentIndex, queue.indices.contains(currentIndex) else { return nil }
        return queue[currentIndex]
    }

    var hasContent: Bool { currentSong != nil || radio != nil }

    var upNext: [(index: Int, song: Song)] {
        guard let currentIndex else { return queue.enumerated().map { ($0.offset, $0.element) } }
        return queue.enumerated().filter { $0.offset > currentIndex }.map { ($0.offset, $0.element) }
    }

    init() {
        volume = UserDefaults.standard.object(forKey: "volume") as? Double ?? 0.8
        avPlayer.volume = Float(volume)

        timeObserver = avPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }

        NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.avPlayer.currentItem else { return }
                self.trackEnded()
            }
        }

        setupRemoteCommands()
    }

    // MARK: Queue management

    func play(_ songs: [Song], startAt index: Int = 0, shuffled: Bool = false) {
        guard !songs.isEmpty else { return }
        radio = nil
        originalQueue = songs
        if shuffled {
            queue = songs.shuffled()
            currentIndex = 0
            shuffle = true
        } else {
            queue = songs
            currentIndex = min(max(index, 0), songs.count - 1)
            shuffle = false
        }
        startCurrent()
    }

    func playNext(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        if currentIndex == nil || radio != nil { play(songs); return }
        let insertAt = (currentIndex ?? -1) + 1
        queue.insert(contentsOf: songs, at: insertAt)
        originalQueue.append(contentsOf: songs)
    }

    func addToQueue(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        if currentIndex == nil || radio != nil { play(songs); return }
        queue.append(contentsOf: songs)
        originalQueue.append(contentsOf: songs)
    }

    func jump(to index: Int) {
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        startCurrent()
    }

    func remove(at index: Int) {
        guard queue.indices.contains(index), index != currentIndex else { return }
        queue.remove(at: index)
        if let current = currentIndex, index < current { currentIndex = current - 1 }
    }

    func clearUpNext() {
        guard let currentIndex else { queue = []; return }
        queue = Array(queue.prefix(currentIndex + 1))
    }

    func playRadio(_ station: RadioStation) {
        guard let url = URL(string: station.streamUrl) else { return }
        queue = []
        originalQueue = []
        currentIndex = nil
        radio = station
        artwork = nil
        let item = AVPlayerItem(url: url)
        avPlayer.replaceCurrentItem(with: item)
        attachEqualizer(to: item)
        avPlayer.play()
        isPlaying = true
        currentTime = 0
        duration = 0
        updateNowPlaying()
    }

    func stop() {
        avPlayer.replaceCurrentItem(with: nil)
        queue = []
        originalQueue = []
        currentIndex = nil
        radio = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        updateNowPlaying()
    }

    // MARK: Transport

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func pause() {
        avPlayer.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        guard hasContent else { return }
        if avPlayer.currentItem == nil {
            startCurrent()
            return
        }
        avPlayer.play()
        isPlaying = true
        updateNowPlaying()
    }

    func next() {
        guard let i = currentIndex else { return }
        if i + 1 < queue.count {
            currentIndex = i + 1
            startCurrent()
        } else if repeatMode != .off, !queue.isEmpty {
            currentIndex = 0
            startCurrent()
        } else {
            pause()
            seek(to: 0)
        }
    }

    func previous() {
        if currentTime > 3 || (currentIndex ?? 0) == 0 {
            seek(to: 0)
        } else if let i = currentIndex {
            currentIndex = i - 1
            startCurrent()
        }
    }

    func seek(to seconds: Double) {
        avPlayer.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        currentTime = seconds
        updateNowPlaying()
    }

    func toggleShuffle() {
        guard let current = currentSong else { shuffle.toggle(); return }
        if shuffle {
            queue = originalQueue
            currentIndex = originalQueue.firstIndex(of: current) ?? 0
            shuffle = false
        } else {
            originalQueue = queue
            var rest = queue
            rest.remove(at: currentIndex!)
            queue = [current] + rest.shuffled()
            currentIndex = 0
            shuffle = true
        }
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    func changeVolume(by delta: Double) {
        volume = min(max(volume + delta, 0), 1)
    }

    // MARK: Internals

    private func startCurrent() {
        guard let song = currentSong, let client else { return }
        radio = nil
        let item = AVPlayerItem(url: client.streamURL(for: song.id))
        avPlayer.replaceCurrentItem(with: item)
        attachEqualizer(to: item)
        avPlayer.play()
        isPlaying = true
        currentTime = 0
        duration = Double(song.duration ?? 0)
        scrobbled = false
        artwork = nil
        updateNowPlaying()
        loadArtwork(for: song)
        Task { try? await client.scrobble(song.id, submission: false) }
    }

    /// Inserts the EQ processing tap once the item's audio track is known.
    private func attachEqualizer(to item: AVPlayerItem) {
        Task {
            guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
            item.audioMix = EQTap.makeAudioMix(for: track)
        }
    }

    private func trackEnded() {
        submitScrobbleIfNeeded()
        if repeatMode == .one {
            seek(to: 0)
            avPlayer.play()
            scrobbled = false
        } else {
            next()
        }
    }

    private func tick(_ time: CMTime) {
        guard avPlayer.currentItem != nil else { return }
        let seconds = time.seconds
        currentTime = seconds.isFinite ? seconds : 0
        if let d = avPlayer.currentItem?.duration.seconds, d.isFinite, d > 0 {
            duration = d
        }
        if duration > 0, currentTime > min(duration / 2, 240) {
            submitScrobbleIfNeeded()
        }
    }

    private func submitScrobbleIfNeeded() {
        guard !scrobbled, let song = currentSong, let client else { return }
        scrobbled = true
        Task { try? await client.scrobble(song.id, submission: true) }
    }

    private func loadArtwork(for song: Song) {
        guard let client, let cover = song.coverArt else { return }
        Task {
            let image = await ImageCache.shared.image(for: client.coverURL(id: cover, size: 600), key: "\(cover)@600")
            guard currentSong?.id == song.id else { return }
            artwork = image
            updateNowPlaying()
        }
    }

    // MARK: Now Playing / media keys

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        var info: [String: Any] = [:]
        if let song = currentSong {
            info[MPMediaItemPropertyTitle] = song.title
            info[MPMediaItemPropertyArtist] = song.artistName
            info[MPMediaItemPropertyAlbumTitle] = song.albumName
            info[MPMediaItemPropertyPlaybackDuration] = duration
        } else if let radio {
            info[MPMediaItemPropertyTitle] = radio.name
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        } else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        if let artwork {
            let image = artwork
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = e.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }
}
