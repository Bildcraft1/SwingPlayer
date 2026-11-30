import Foundation

// MARK: - Subsonic / OpenSubsonic response envelope

nonisolated struct SubsonicEnvelope: Decodable, Sendable {
    let response: SubsonicResponse
    enum CodingKeys: String, CodingKey { case response = "subsonic-response" }
}

nonisolated struct SubsonicError: Decodable, LocalizedError, Sendable {
    let code: Int
    let message: String?
    var errorDescription: String? { message ?? String(localized: "Errore del server (\(code))") }
}

nonisolated struct SubsonicResponse: Decodable, Sendable {
    let status: String
    let version: String?
    let error: SubsonicError?
    let artists: ArtistsIndex?
    let artist: Artist?
    let album: Album?
    let albumList2: AlbumList?
    let searchResult3: SearchResult?
    let playlists: PlaylistList?
    let playlist: Playlist?
    let randomSongs: SongsContainer?
    let topSongs: SongsContainer?
    let internetRadioStations: RadioStationList?
    let lyrics: Lyrics?
    let lyricsList: LyricsList?
    let genres: GenresContainer?
    let songsByGenre: SongsContainer?
    let albumInfo: AlbumInfo?
}

/// Navidrome fills these with public links that need no login.
nonisolated struct AlbumInfo: Decodable, Sendable {
    let smallImageUrl: String?
    let mediumImageUrl: String?
    let largeImageUrl: String?
}

nonisolated struct GenresContainer: Decodable, Sendable { let genre: [Genre]? }

nonisolated struct Genre: Decodable, Identifiable, Hashable, Sendable {
    let value: String
    let songCount: Int?
    let albumCount: Int?
    var id: String { value }
}

nonisolated struct ArtistsIndex: Decodable, Sendable {
    let index: [ArtistIndexEntry]?
}

nonisolated struct ArtistIndexEntry: Decodable, Sendable {
    let name: String
    let artist: [Artist]?
}

nonisolated struct AlbumList: Decodable, Sendable { let album: [Album]? }
nonisolated struct PlaylistList: Decodable, Sendable { let playlist: [Playlist]? }
nonisolated struct SongsContainer: Decodable, Sendable { let song: [Song]? }
nonisolated struct RadioStationList: Decodable, Sendable { let internetRadioStation: [RadioStation]? }

nonisolated struct SearchResult: Decodable, Sendable {
    let artist: [Artist]?
    let album: [Album]?
    let song: [Song]?
}

nonisolated struct Lyrics: Decodable, Sendable {
    let artist: String?
    let title: String?
    let value: String?
}

nonisolated struct LyricsList: Decodable, Sendable {
    let structuredLyrics: [StructuredLyrics]?
}

nonisolated struct StructuredLyrics: Decodable, Sendable {
    let synced: Bool
    let line: [StructuredLyricLine]?
}

nonisolated struct StructuredLyricLine: Decodable, Sendable {
    let start: Int?
    let value: String
}

// MARK: - Library entities

/// Artist reference inside songs/albums (OpenSubsonic `artists`), one per credited artist.
nonisolated struct ArtistRef: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

/// One push onto the navigation stack. The UUID makes every push distinct, even
/// when the same page is opened again after going back.
nonisolated struct RouteEntry: Hashable, Identifiable, Sendable {
    let id = UUID()
    let route: Route
}

nonisolated struct Artist: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let albumCount: Int?
    let coverArt: String?
    let artistImageUrl: String?
    let album: [Album]?

    var coverArtID: String { coverArt ?? "ar-\(id)" }
}

nonisolated struct Album: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let artist: String?
    let artistId: String?
    let coverArt: String?
    let songCount: Int?
    let duration: Int?
    let year: Int?
    let genre: String?
    let created: String?
    let song: [Song]?
    let artists: [ArtistRef]?
    let displayArtist: String?

    var artistRefs: [ArtistRef] {
        if let artists, !artists.isEmpty { return artists }
        if let artistId { return [ArtistRef(id: artistId, name: artist ?? "")] }
        return []
    }
    var artistDisplay: String { displayArtist ?? artist ?? "" }
}

nonisolated struct Song: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let album: String?
    let albumId: String?
    let artist: String?
    let artistId: String?
    let track: Int?
    let discNumber: Int?
    let year: Int?
    let genre: String?
    let duration: Int?
    let coverArt: String?
    let suffix: String?
    let bitRate: Int?
    let starred: String?
    // OpenSubsonic extensions (Navidrome)
    let samplingRate: Int?
    let bitDepth: Int?
    let channelCount: Int?
    let size: Int?
    let contentType: String?
    let playCount: Int?
    let artists: [ArtistRef]?
    let displayArtist: String?
    let albumArtists: [ArtistRef]?

    /// Every credited artist; falls back to the single legacy artist field.
    var artistRefs: [ArtistRef] {
        if let artists, !artists.isEmpty { return artists }
        if let artistId { return [ArtistRef(id: artistId, name: artistName)] }
        return []
    }
    var artistDisplay: String { displayArtist ?? artistName }

    var artistName: String { artist ?? "" }
    var albumName: String { album ?? "" }
    var durationValue: Int { duration ?? 0 }
}

nonisolated struct Playlist: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let comment: String?
    let owner: String?
    let songCount: Int?
    let duration: Int?
    let coverArt: String?
    let entry: [Song]?
}

nonisolated struct RadioStation: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let streamUrl: String
    let homePageUrl: String?
}

// MARK: - App-level types

nonisolated enum Route: Hashable, Sendable {
    case album(String)
    case artist(String)
    case playlist(String)
    case genre(String)
}

nonisolated enum SidebarItem: Hashable, Sendable {
    case search, home, radio
    case recentlyAdded, albums, albumArtists, artists, genres, songs
    case playlists
    case playlist(id: String, name: String)
}

nonisolated struct TimedLyricLine: Hashable, Sendable {
    let time: Double
    let text: String
}

nonisolated enum LyricsContent: Sendable {
    case synced([TimedLyricLine])
    case plain(String)
    case unavailable
}

// MARK: - Formatting

nonisolated func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let s = Int(seconds.rounded(.down))
    if s >= 3600 {
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
    return String(format: "%d:%02d", s / 60, s % 60)
}

nonisolated func formatTotalDuration(_ seconds: Int) -> String {
    let minutes = seconds / 60
    if minutes < 60 { return minutes == 1 ? String(localized: "1 minuto") : String(localized: "\(minutes) minuti") }
    let h = minutes / 60, m = minutes % 60
    let hours = h == 1 ? String(localized: "1 ora") : String(localized: "\(h) ore")
    return m == 0 ? hours : String(localized: "\(hours), \(m) min")
}
