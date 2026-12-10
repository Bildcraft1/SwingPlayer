import AppKit
import SwiftUI
import Observation

enum InspectorMode: Hashable {
    case lyrics, queue
}

@Observable
final class AppModel {
    private(set) var client: SubsonicClient?
    private(set) var playlists: [Playlist] = []
    /// Pages opened on top of the current sidebar section, oldest first.
    var path: [RouteEntry] = []
    /// True while Now Playing covers the window: the toolbar buttons are hidden.
    var toolbarHidden = false
    var inspector: InspectorMode?
    var selection: SidebarItem? = .home
    var showNowPlaying = false
    let player = Player()
    let downloads = DownloadManager()
    let equalizer = Equalizer()
    let discord = DiscordPresence()

    /// Lyrics of the current song, shared by the player bar, inspector and Now Playing.
    private(set) var lyrics: LyricsContent?
    @ObservationIgnored private var lyricsSongID: String?

    var hasLyrics: Bool {
        switch lyrics {
        case .synced, .plain: true
        default: false
        }
    }

    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var clickMonitor: Any?

    // MARK: Accounts

    private(set) var accounts: [SavedAccount] = []
    private(set) var currentAccountID: String?
    var isAddingAccount = false

    var currentAccount: SavedAccount? { accounts.first { $0.id == currentAccountID } }

    private static let accountsKey = "accounts"
    private static let currentAccountKey = "accounts.current"
    // Single-account keys used by earlier versions.
    private static let legacyURLKey = "server.url"
    private static let legacyUserKey = "server.username"

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.accountsKey),
           let saved = try? JSONDecoder().decode([SavedAccount].self, from: data) {
            accounts = saved
        } else if let url = defaults.string(forKey: Self.legacyURLKey),
                  let user = defaults.string(forKey: Self.legacyUserKey) {
            let legacy = SavedAccount(url: url, username: user)
            if Keychain.get(account: legacy.id) != nil { accounts = [legacy] }
        }
        // Drop logins that can no longer work: no saved login code and nothing in the keychain.
        accounts.removeAll { $0.token == nil && !Keychain.exists(account: $0.id) }
        let preferred = defaults.string(forKey: Self.currentAccountKey)
        if let account = accounts.first(where: { $0.id == preferred }) ?? accounts.first {
            _ = activate(account)
        }
        persistAccounts()
        installSpaceBarShortcut()
        installSidebarReselect()
        // When the next song is queued up, fetch its cover too, so the change
        // of song swaps the artwork instantly instead of loading it.
        player.onPreload = { [weak self] song in
            guard let self, let client = self.client, let cover = song.coverArt else { return }
            Task {
                for size in [120, 800, 100] {
                    _ = await ImageCache.shared.image(for: client.coverURL(id: cover, size: size),
                                                      key: "\(client.displayHost)/\(cover)@\(size)")
                }
                await CoverBackdrop.warm(cover, client: client)
            }
        }
        Task { [weak self] in
            while let self {
                self.discord.update(player: self.player, client: self.client)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: Session

    /// Verifies the credentials, saves them as an account and switches to it.
    func login(_ config: ServerConfig) async throws {
        let newClient = try SubsonicClient(config: config)
        try await newClient.ping()
        let account = SavedAccount(url: config.url, username: config.username,
                                   salt: newClient.salt, token: newClient.token)
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        install(newClient)
        currentAccountID = account.id
        persistAccounts()
        isAddingAccount = false
        await refreshPlaylists()
    }

    func switchTo(_ account: SavedAccount) {
        guard account.id != currentAccountID else { return }
        if activate(account) {
            Task { await refreshPlaylists() }
        }
    }

    /// Forgets an account (and its password). Switches to another one if it was active.
    func remove(_ account: SavedAccount) {
        Keychain.delete(account: account.id)
        accounts.removeAll { $0.id == account.id }
        if currentAccountID == account.id {
            currentAccountID = nil
            install(nil)
            if let next = accounts.first, activate(next) {
                Task { await refreshPlaylists() }
            }
        }
        persistAccounts()
    }

    func logout() {
        if let account = currentAccount { remove(account) } else { install(nil) }
    }

    private func activate(_ account: SavedAccount) -> Bool {
        let newClient: SubsonicClient
        if let salt = account.salt, let token = account.token,
           let saved = try? SubsonicClient(config: ServerConfig(url: account.url, username: account.username, password: ""),
                                           savedLogin: (salt, token)) {
            newClient = saved
        } else if let password = Keychain.get(account: account.id),
                  let migrated = try? SubsonicClient(config: ServerConfig(url: account.url, username: account.username, password: password)) {
            // Login saved by an older version: read the keychain one last time,
            // keep the login code instead and drop the keychain entry.
            newClient = migrated
            if let index = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[index].salt = migrated.salt
                accounts[index].token = migrated.token
            }
            Keychain.delete(account: account.id)
        } else {
            return false
        }
        install(newClient)
        currentAccountID = account.id
        persistAccounts()
        return true
    }

    /// Swaps the active server and resets everything tied to the previous one.
    private func install(_ newClient: SubsonicClient?) {
        player.stop()
        player.volume = UserDefaults.standard.double(forKey: "test.vol")
        client = newClient
        player.client = newClient
        downloads.client = newClient
        playlists = []
        path = []
        selection = .home
        showNowPlaying = false
        lyricsSongID = nil
        lyrics = nil
    }

    private func persistAccounts() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(accounts) { defaults.set(data, forKey: Self.accountsKey) }
        defaults.set(currentAccountID, forKey: Self.currentAccountKey)
    }

    func refreshPlaylists() async {
        guard let client else { return }
        if let lists = try? await client.playlists() { playlists = lists }
    }

    // MARK: Navigation

    func open(_ route: Route) {
        showNowPlaying = false
        path.append(RouteEntry(route: route))
    }

    func goBack() {
        if !path.isEmpty { path.removeLast() }
    }

    @ObservationIgnored private var inspectorChangedAt = Date.distantPast

    /// Rapid clicks used to toggle the inspector again while the split view was
    /// still animating, and the two fought until AppKit aborted the app.
    func toggleInspector(_ mode: InspectorMode) {
        let opening = inspector == nil
        guard Date().timeIntervalSince(inspectorChangedAt) > 0.35 || !opening && inspector != mode else { return }
        inspectorChangedAt = Date()
        inspector = inspector == mode ? nil : mode
    }

    /// Called when the split view itself closes the inspector (drag, lack of room).
    /// Ignored right after an explicit open, while the opening animation settles.
    func inspectorDismissedBySystem() {
        guard Date().timeIntervalSince(inspectorChangedAt) > 0.5 else { return }
        inspectorChangedAt = Date()
        inspector = nil
    }

    // MARK: Playback helpers

    func playAlbum(_ id: String, shuffle: Bool = false) {
        Task {
            guard let songs = try? await client?.album(id)?.song else { return }
            player.play(songs, shuffled: shuffle)
        }
    }

    func enqueueAlbum(_ id: String, next: Bool) {
        Task {
            guard let songs = try? await client?.album(id)?.song else { return }
            next ? player.playNext(songs) : player.addToQueue(songs)
        }
    }

    func playPlaylist(_ id: String, shuffle: Bool = false) {
        Task {
            guard let songs = try? await client?.playlist(id)?.entry else { return }
            player.play(songs, shuffled: shuffle)
        }
    }

    func playArtist(_ artist: Artist, shuffle: Bool = false) {
        guard let client else { return }
        let albums = (artist.album ?? []).sorted { ($0.year ?? 0) < ($1.year ?? 0) }
        Task {
            let songs = await withTaskGroup(of: (Int, [Song]).self) { group in
                for (i, album) in albums.enumerated() {
                    group.addTask { (i, (try? await client.album(album.id)?.song) ?? []) }
                }
                var parts: [(Int, [Song])] = []
                for await part in group { parts.append(part) }
                return parts.sorted { $0.0 < $1.0 }.flatMap(\.1)
            }
            player.play(songs, shuffled: shuffle)
        }
    }

    func playGenre(_ genre: String) {
        Task {
            guard let songs = try? await client?.songsByGenre(genre) else { return }
            player.play(songs, shuffled: true)
        }
    }

    func playRandomMix() {
        Task {
            guard let songs = try? await client?.randomSongs(100) else { return }
            player.play(songs)
        }
    }

    // MARK: Lyrics

    /// Loads lyrics for the playing song once; repeated calls for the same song are no-ops.
    func loadLyrics(for song: Song?) async {
        guard let song else {
            lyricsSongID = nil
            lyrics = .unavailable
            return
        }
        guard lyricsSongID != song.id else { return }
        lyricsSongID = song.id
        lyrics = nil
        var result = await client?.lyrics(for: song) ?? .unavailable
        // Optional online lookup: when the server has nothing, or only unsynced text.
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: LyricsPrefs.lrclibEnabled) {
            let preferSynced = defaults.object(forKey: LyricsPrefs.preferSynced) as? Bool ?? true
            switch result {
            case .unavailable:
                result = await LRCLib.lyrics(for: song)
            case .plain where preferSynced:
                if case .synced(let lines) = await LRCLib.lyrics(for: song) { result = .synced(lines) }
            default:
                break
            }
        }
        if lyricsSongID == song.id { lyrics = result }
    }

    /// Looks the current song's lyrics up again, e.g. after changing the lyrics settings.
    func reloadLyrics() {
        lyricsSongID = nil
        Task { await loadLyrics(for: player.currentSong) }
    }

    // MARK: Keyboard

    /// Space bar toggles playback unless a text field is being edited.
    /// The sidebar list only reports a click when the selection changes, so a
    /// click on the section that is already selected is caught here: it closes
    /// the pages opened from it and shows the section itself again.
    private func installSidebarReselect() {
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.isEmpty, let hit = event.window?.contentView?.superview?.hitTest(event.locationInWindow)
            else { return event }
            var view: NSView? = hit
            while let current = view, !(current is NSTableView) { view = current.superview }
            guard let table = view as? NSTableView, table.style == .sourceList else { return event }
            let row = table.row(at: table.convert(event.locationInWindow, from: nil))
            if row >= 0, row == table.selectedRow {
                MainActor.assumeIsolated {
                    guard let self, !self.path.isEmpty else { return }
                    self.path = []
                }
            }
            return event
        }
    }

    private func installSpaceBarShortcut() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard event.keyCode == 49, flags.isEmpty,
                  !(NSApp.keyWindow?.firstResponder is NSText) else { return event }
            MainActor.assumeIsolated { self?.player.togglePlayPause() }
            return nil
        }
    }
}
