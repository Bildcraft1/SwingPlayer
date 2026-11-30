import Foundation
import CryptoKit

nonisolated struct ServerConfig: Codable, Equatable, Sendable {
    var url: String
    var username: String
    var password: String
}

nonisolated struct SavedAccount: Codable, Identifiable, Hashable, Sendable {
    var url: String
    var username: String
    /// Subsonic login code (random salt + MD5 of password and salt). Stored in
    /// place of the password so the app never has to ask the keychain, which
    /// prompted at every new build. It is not the password, but it does grant
    /// access to this server.
    var salt: String?
    var token: String?

    /// Also the keychain account name older versions used for this login's password.
    var id: String { "\(username)@\(url)" }

    var host: String {
        let raw = url.lowercased().hasPrefix("http") ? url : "http://" + url
        return URL(string: raw)?.host() ?? url
    }
}

nonisolated enum ClientError: LocalizedError {
    case invalidURL
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL: String(localized: "L'indirizzo del server non è valido.")
        case .http(let code): String(localized: "Il server ha risposto con errore HTTP \(code).")
        }
    }
}

extension Error {
    /// True for task/URL cancellations, which happen whenever the user navigates
    /// away mid-load and must never be shown as an error.
    nonisolated var isCancellation: Bool {
        if self is CancellationError { return true }
        if let url = self as? URLError, url.code == .cancelled { return true }
        return (self as NSError).domain == NSURLErrorDomain && (self as NSError).code == NSURLErrorCancelled
    }
}

/// Minimal client for the Subsonic / OpenSubsonic API exposed by Navidrome.
nonisolated final class SubsonicClient: Sendable {
    let config: ServerConfig
    let baseURL: URL
    let salt: String
    let token: String
    private let session: URLSession

    /// `savedLogin` reuses a stored salt/token pair instead of deriving one from the password.
    init(config: ServerConfig, savedLogin: (salt: String, token: String)? = nil) throws {
        var s = config.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "http://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), url.host() != nil else { throw ClientError.invalidURL }

        self.config = config
        self.baseURL = url
        if let savedLogin {
            self.salt = savedLogin.salt
            self.token = savedLogin.token
        } else {
            let salt = (0..<12).map { _ in String(format: "%x", Int.random(in: 0..<16)) }.joined()
            self.salt = salt
            self.token = Insecure.MD5.hash(data: Data((config.password + salt).utf8))
                .map { String(format: "%02x", $0) }.joined()
        }

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        self.session = URLSession(configuration: cfg)
    }

    var displayHost: String { baseURL.host() ?? baseURL.absoluteString }

    // MARK: URL building

    func url(_ endpoint: String, _ params: [String: String] = [:]) -> URL {
        var comps = URLComponents(url: baseURL.appending(path: "rest/\(endpoint)"), resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "u", value: config.username),
            URLQueryItem(name: "t", value: token),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: "1.16.1"),
            URLQueryItem(name: "c", value: "SwingPlayer"),
            URLQueryItem(name: "f", value: "json"),
        ]
        for (k, v) in params.sorted(by: { $0.key < $1.key }) {
            items.append(URLQueryItem(name: k, value: v))
        }
        comps.queryItems = items
        // URLComponents leaves "+" unescaped, which servers decode as a space.
        comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return comps.url!
    }

    func streamURL(for songID: String) -> URL { url("stream", ["id": songID]) }

    func downloadURL(for id: String) -> URL { url("download", ["id": id]) }

    func coverURL(id: String, size: Int) -> URL { url("getCoverArt", ["id": id, "size": "\(size)"]) }

    // MARK: Requests

    func call(_ endpoint: String, _ params: [String: String] = [:]) async throws -> SubsonicResponse {
        let (data, response) = try await session.data(from: url(endpoint, params))
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(http.statusCode)
        }
        let envelope = try JSONDecoder().decode(SubsonicEnvelope.self, from: data)
        if let error = envelope.response.error { throw error }
        return envelope.response
    }

    func ping() async throws {
        _ = try await call("ping")
    }

    func artists() async throws -> [Artist] {
        let r = try await call("getArtists")
        return (r.artists?.index ?? []).flatMap { $0.artist ?? [] }
    }

    func artist(_ id: String) async throws -> Artist? {
        try await call("getArtist", ["id": id]).artist
    }

    /// Public cover link for an album (no credentials in it), if the server offers one.
    func publicCoverURL(albumID: String) async -> String? {
        guard let info = try? await call("getAlbumInfo2", ["id": albumID]).albumInfo else { return nil }
        return [info.largeImageUrl, info.mediumImageUrl, info.smallImageUrl]
            .compactMap { $0 }
            .first { $0.hasPrefix("https://") && $0.count <= 256 }
    }

    func album(_ id: String) async throws -> Album? {
        try await call("getAlbum", ["id": id]).album
    }

    /// type: newest, recent, frequent, random, alphabeticalByName, alphabeticalByArtist, starred, highest
    func albumList(_ type: String, size: Int = 50, offset: Int = 0, extra: [String: String] = [:]) async throws -> [Album] {
        var params = extra
        params["type"] = type
        params["size"] = "\(size)"
        params["offset"] = "\(offset)"
        return try await call("getAlbumList2", params).albumList2?.album ?? []
    }

    func allAlbums(_ type: String, extra: [String: String] = [:]) async throws -> [Album] {
        // "random" returns a fresh random page on every call, so paging would never end.
        if type == "random" { return try await albumList(type, size: 500, extra: extra) }
        var all: [Album] = []
        var offset = 0
        while true {
            let page = try await albumList(type, size: 500, offset: offset, extra: extra)
            all += page
            if page.count < 500 { break }
            offset += 500
        }
        return all
    }

    func search(_ query: String, artistCount: Int = 10, albumCount: Int = 20, songCount: Int = 50, songOffset: Int = 0) async throws -> SearchResult? {
        try await call("search3", [
            "query": query,
            "artistCount": "\(artistCount)",
            "albumCount": "\(albumCount)",
            "songCount": "\(songCount)",
            "songOffset": "\(songOffset)",
        ]).searchResult3
    }

    /// Navidrome returns the whole library for an empty ("") query.
    func songsPage(offset: Int, size: Int = 500) async throws -> [Song] {
        try await search("\"\"", artistCount: 0, albumCount: 0, songCount: size, songOffset: offset)?.song ?? []
    }

    /// Every artist (including track-only artists), via an empty search3 query.
    func allArtists() async throws -> [Artist] {
        var all: [Artist] = []
        var offset = 0
        while true {
            let page = try await call("search3", [
                "query": "\"\"", "artistCount": "500", "artistOffset": "\(offset)",
                "albumCount": "0", "songCount": "0",
            ]).searchResult3?.artist ?? []
            all += page
            if page.count < 500 { break }
            offset += 500
        }
        return all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func genres() async throws -> [Genre] {
        try await call("getGenres").genres?.genre ?? []
    }

    func songsByGenre(_ genre: String, count: Int = 500) async throws -> [Song] {
        try await call("getSongsByGenre", ["genre": genre, "count": "\(count)"]).songsByGenre?.song ?? []
    }

    func playlists() async throws -> [Playlist] {
        try await call("getPlaylists").playlists?.playlist ?? []
    }

    func playlist(_ id: String) async throws -> Playlist? {
        try await call("getPlaylist", ["id": id]).playlist
    }

    func randomSongs(_ size: Int = 100) async throws -> [Song] {
        try await call("getRandomSongs", ["size": "\(size)"]).randomSongs?.song ?? []
    }

    func topSongs(artist: String, count: Int = 10) async throws -> [Song] {
        try await call("getTopSongs", ["artist": artist, "count": "\(count)"]).topSongs?.song ?? []
    }

    func radioStations() async throws -> [RadioStation] {
        try await call("getInternetRadioStations").internetRadioStations?.internetRadioStation ?? []
    }

    func scrobble(_ id: String, submission: Bool) async throws {
        _ = try await call("scrobble", ["id": id, "submission": submission ? "true" : "false"])
    }

    func lyrics(for song: Song) async -> LyricsContent {
        if let r = try? await call("getLyricsBySongId", ["id": song.id]),
           let list = r.lyricsList?.structuredLyrics, !list.isEmpty {
            let best = list.first(where: { $0.synced }) ?? list[0]
            let lines = best.line ?? []
            if best.synced {
                return .synced(lines.map { TimedLyricLine(time: Double($0.start ?? 0) / 1000, text: $0.value) })
            }
            if !lines.isEmpty { return .plain(lines.map(\.value).joined(separator: "\n")) }
        }
        if let r = try? await call("getLyrics", ["artist": song.artistName, "title": song.title]),
           let value = r.lyrics?.value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .plain(value)
        }
        return .unavailable
    }
}
