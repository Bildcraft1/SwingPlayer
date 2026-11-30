import Foundation

/// Keys of the online-lyrics settings in UserDefaults.
nonisolated enum LyricsPrefs {
    static let lrclibEnabled = "lyrics.lrclib.enabled"
    static let preferSynced = "lyrics.lrclib.preferSynced"
}

/// Looks lyrics up on LRCLIB (https://lrclib.net), a free community database.
/// Only used when the user turns it on: each lookup sends the song's title,
/// artist, album and length to that service.
nonisolated enum LRCLib {
    private struct Record: Decodable {
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        // LRCLIB asks clients to say who they are.
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        config.httpAdditionalHeaders = ["User-Agent": "SwingPlayer v\(version)"]
        return URLSession(configuration: config)
    }()

    static func lyrics(for song: Song) async -> LyricsContent {
        let artist = song.artistRefs.first?.name ?? song.artistName
        let length = Double(song.durationValue)
        var exact = [
            URLQueryItem(name: "track_name", value: song.title),
            URLQueryItem(name: "artist_name", value: artist),
        ]
        if let album = song.album, !album.isEmpty { exact.append(URLQueryItem(name: "album_name", value: album)) }
        if length >= 1, length <= 3600 { exact.append(URLQueryItem(name: "duration", value: String(Int(length)))) }

        if let record: Record = await get("get", exact), let content = content(of: record) {
            return content
        }

        // No exact match (often a different album name): search by title and artist
        // and keep only results whose length is close to this recording.
        let search = [
            URLQueryItem(name: "track_name", value: song.title),
            URLQueryItem(name: "artist_name", value: artist),
        ]
        let results: [Record] = await get("search", search) ?? []
        let close = results.filter { record in
            guard length > 0, let duration = record.duration else { return false }
            return abs(duration - length) <= 3
        }
        let best = close.first { ($0.syncedLyrics ?? "").isEmpty == false } ?? close.first
        return best.flatMap(content(of:)) ?? .unavailable
    }

    private static func get<T: Decodable>(_ endpoint: String, _ query: [URLQueryItem]) async -> T? {
        var components = URLComponents(string: "https://lrclib.net/api/\(endpoint)")!
        components.queryItems = query
        // "+" must be escaped or the server reads it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url,
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func content(of record: Record) -> LyricsContent? {
        if let synced = record.syncedLyrics {
            let lines = parseLRC(synced)
            if !lines.isEmpty { return .synced(lines) }
        }
        if let plain = record.plainLyrics, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .plain(plain)
        }
        return nil
    }

    /// Parses "[mm:ss.xx] text" lines; a line may carry several timestamps.
    static func parseLRC(_ text: String) -> [TimedLyricLine] {
        var lines: [TimedLyricLine] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                let parts = tag.split(separator: ":")
                guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { break }
                times.append(minutes * 60 + seconds)
                rest = rest[rest.index(after: close)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            for time in times { lines.append(TimedLyricLine(time: time, text: words)) }
        }
        return lines.sorted { $0.time < $1.time }
    }
}
