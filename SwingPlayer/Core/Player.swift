import AVFoundation
import AppKit
import MediaPlayer
import Observation

enum RepeatMode {
    case off, all, one
}

/// Keys of the playback settings in UserDefaults.
nonisolated enum PlaybackPrefs {
    static let gapless = "playback.gapless"
    /// How much of the next song is buffered ahead of time, in seconds.
    static let preloadSeconds: Double = 20
    /// How long before the end of a song the next one is queued up.
    static let preloadLead: Double = 30

    static var gaplessEnabled: Bool {
        UserDefaults.standard.object(forKey: gapless) as? Bool ?? true
    }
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
            standby.volume = Float(volume)
            UserDefaults.standard.set(volume, forKey: "volume")
        }
    }

    /// The player you hear. Gapless playback uses two: near the end of a song
    /// the other one loads the next song and is started on the exact instant
    /// the current one ends, then the two swap roles.
    private(set) var avPlayer = AVPlayer()
    @ObservationIgnored private var standby = AVPlayer()
    /// The next song, loaded in the standby player.
    @ObservationIgnored private var preloaded: (index: Int, songID: String, item: AVPlayerItem)?
    @ObservationIgnored private var prerolled = false
    /// The standby player has been told when to start by itself.
    @ObservationIgnored private var handoverScheduled = false
    /// Called when the next song is queued up, so its cover can be fetched too.
    @ObservationIgnored var onPreload: ((Song) -> Void)?
    @ObservationIgnored private var originalQueue: [Song] = []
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

        for player in [avPlayer, standby] {
            player.volume = Float(volume)
            player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
            ) { [weak self, weak player] time in
                MainActor.assumeIsolated {
                    guard let self, let player, player === self.avPlayer else { return }
                    self.tick(time)
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, let item, item === self.avPlayer.currentItem else { return }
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
        discardPreload()
        avPlayer.replaceCurrentItem(with: item)
        attachEqualizer(to: item)
        avPlayer.play()
        isPlaying = true
        currentTime = 0
        duration = 0
        updateNowPlaying()
    }

    func stop() {
        discardPreload()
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
        cancelHandover()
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
        cancelHandover()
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
        if let ready = preloaded, ready.songID == song.id, ready.index == currentIndex {
            // Already loaded in the other player: switch to it.
            cancelHandover()
            adoptStandby()
        } else {
            discardPreload()
            avPlayer.replaceCurrentItem(with: makeItem(for: song, client: client))
        }
        avPlayer.play()
        isPlaying = true
        didStart(song, client: client)
    }

    private func makeItem(for song: Song, client: SubsonicClient) -> AVPlayerItem {
        // By default a stream's length and positions are only estimated (FLAC
        // was off by about a second, more after a jump): the end came late or
        // early, jumps landed in the wrong place and the time ran past the end.
        // Precise timing fixes all of that for a slightly slower start.
        let asset = AVURLAsset(url: client.streamURL(for: song.id),
                               options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let item = AVPlayerItem(asset: asset)
        attachEqualizer(to: item)
        return item
    }

    /// Resets everything that belongs to the song that just started.
    private func didStart(_ song: Song, client: SubsonicClient) {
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

    /// The song that plays when the current one ends by itself.
    private var upcomingIndex: Int? {
        guard let i = currentIndex, queue.indices.contains(i) else { return nil }
        if repeatMode == .one { return i }
        if i + 1 < queue.count { return i + 1 }
        return repeatMode == .all ? 0 : nil
    }

    private func trackEnded() {
        submitScrobbleIfNeeded()
        if let ready = preloaded, let client, ready.index == upcomingIndex,
           queue[ready.index].id == ready.songID {
            // Gapless: when scheduled, the other player has just started by itself.
            let alreadyPlaying = handoverScheduled && standby.rate != 0
            adoptStandby()
            if !alreadyPlaying { avPlayer.play() }
            currentIndex = ready.index
            isPlaying = true
            didStart(queue[ready.index], client: client)
        } else if repeatMode == .one {
            startCurrent()
        } else {
            next()
        }
    }

    // MARK: Gapless

    /// Makes the standby player (holding the preloaded song) the current one.
    private func adoptStandby() {
        let old = avPlayer
        avPlayer = standby
        standby = old
        old.pause()
        old.replaceCurrentItem(with: nil)
        preloaded = nil
        prerolled = false
        handoverScheduled = false
        avPlayer.currentItem?.preferredForwardBufferDuration = 0
        avPlayer.automaticallyWaitsToMinimizeStalling = true
    }

    private func discardPreload() {
        guard preloaded != nil else { return }
        standby.pause()
        standby.replaceCurrentItem(with: nil)
        preloaded = nil
        prerolled = false
        handoverScheduled = false
    }

    /// Takes back a scheduled start (pause or seek near the end of a song).
    private func cancelHandover() {
        guard handoverScheduled else { return }
        standby.pause()
        standby.seek(to: .zero)
        prerolled = false
        handoverScheduled = false
    }

    /// Near the end of a song: loads the next one in the standby player with a
    /// small buffer, then schedules its start for the instant this one ends.
    private func updatePreload() {
        guard radio == nil, let client else { return }
        var wanted: Int?
        if PlaybackPrefs.gaplessEnabled, duration > 0, duration - currentTime <= PlaybackPrefs.preloadLead {
            wanted = upcomingIndex
        }
        if let ready = preloaded, wanted != ready.index || queue[ready.index].id != ready.songID {
            discardPreload()
        }
        guard let wanted else { return }
        guard let ready = preloaded else {
            let song = queue[wanted]
            let item = makeItem(for: song, client: client)
            item.preferredForwardBufferDuration = PlaybackPrefs.preloadSeconds
            // Needed to preroll and to start at an exact time.
            standby.automaticallyWaitsToMinimizeStalling = false
            standby.replaceCurrentItem(with: item)
            preloaded = (wanted, song.id, item)
            onPreload?(song)
            return
        }
        guard ready.item.status == .readyToPlay, !handoverScheduled else { return }
        if !prerolled {
            prerolled = true
            standby.preroll(atRate: 1, completionHandler: nil)
            return
        }
        guard isPlaying, avPlayer.rate == 1, let end = avPlayer.currentItem?.duration, end.isNumeric else { return }
        let remaining = CMTimeSubtract(end, avPlayer.currentTime())
        guard remaining.seconds > 0.3, remaining.seconds <= 3, let timebase = avPlayer.currentItem?.timebase else { return }
        // The instant, on the machine's clock, at which this song reaches its end.
        let host = CMSyncConvertTime(end, from: timebase, to: CMClockGetHostTimeClock())
        guard host.isNumeric else { return }
        standby.setRate(1, time: .zero, atHostTime: host)
        handoverScheduled = true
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
        updatePreload()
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
