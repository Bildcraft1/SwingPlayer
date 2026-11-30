import AppKit
import Observation

/// Saves original audio files from the server to a folder the user picks,
/// filling in missing tags and cover art.
@Observable
final class DownloadManager {
    var client: SubsonicClient?

    /// Progress (0...1) of each running download, keyed by song/album/playlist id.
    private(set) var active: [String: Double] = [:]
    var lastError: String?

    private static let lastFolderKey = "downloads.lastFolder"

    func progress(_ id: String) -> Double? { active[id] }

    func download(song: Song) {
        guard let folder = chooseFolder(for: song.title) else { return }
        Task {
            await download(songs: [song], key: song.id, into: folder, subfolder: nil, albumArtist: nil)
        }
    }

    func download(albumID: String) {
        guard active[albumID] == nil, let client else { return }
        guard let folder = chooseFolder(for: String(localized: "l'album")) else { return }
        active[albumID] = 0
        Task {
            guard let album = try? await client.album(albumID) else {
                active[albumID] = nil
                lastError = String(localized: "Impossibile recuperare l'album dal server.")
                return
            }
            active[albumID] = nil
            let name = [album.artist, album.name].compactMap { $0 }.joined(separator: " - ")
            await download(songs: album.song ?? [], key: albumID, into: folder, subfolder: name, albumArtist: album.artist)
        }
    }

    func download(playlist: Playlist) {
        guard let folder = chooseFolder(for: playlist.name) else { return }
        Task {
            await download(songs: playlist.entry ?? [], key: playlist.id, into: folder, subfolder: playlist.name, albumArtist: nil)
        }
    }

    // MARK: Folder picker

    private func chooseFolder(for item: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Scarica qui")
        panel.message = String(localized: "Scegli dove salvare «\(item)»")
        if let last = UserDefaults.standard.string(forKey: Self.lastFolderKey) {
            panel.directoryURL = URL(filePath: last, directoryHint: .isDirectory)
        } else {
            panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        UserDefaults.standard.set(url.path(percentEncoded: false), forKey: Self.lastFolderKey)
        return url
    }

    // MARK: Download

    private func download(songs: [Song], key: String, into folder: URL, subfolder: String?, albumArtist: String?) async {
        guard let client, !songs.isEmpty, active[key] == nil else { return }
        active[key] = 0
        defer { active[key] = nil }

        let fm = FileManager.default
        var directory = folder
        if let subfolder {
            directory.append(path: sanitize(subfolder), directoryHint: .isDirectory)
        }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            lastError = String(localized: "Impossibile creare la cartella: \(error.localizedDescription)")
            return
        }

        var covers: [String: Data] = [:]
        var saved: [URL] = []
        var failures: [String] = []
        for (i, song) in songs.enumerated() {
            do {
                let (tmp, response) = try await URLSession.shared.download(from: client.downloadURL(for: song.id))
                try Self.validate(response: response, file: tmp)

                let ext = song.suffix ?? response.suggestedFilename.map { ($0 as NSString).pathExtension } ?? "mp3"
                var base = "\(song.artistName) - \(song.title)"
                if subfolder != nil {
                    base = song.track.map { String(format: "%02d ", $0) + song.title } ?? song.title
                }
                let destination = uniqueURL(in: directory, name: sanitize(base), ext: ext)
                try fm.moveItem(at: tmp, to: destination)

                var cover: Data?
                if let id = song.coverArt {
                    if covers[id] == nil {
                        covers[id] = try? await URLSession.shared.data(from: client.url("getCoverArt", ["id": id])).0
                    }
                    cover = covers[id]
                }
                let meta = AudioTagger.Metadata(
                    title: song.title, artist: song.artist, album: song.album,
                    albumArtist: albumArtist ?? song.artist, track: song.track, disc: song.discNumber,
                    year: song.year, genre: song.genre
                )
                try? await Task.detached(priority: .utility) {
                    try AudioTagger.tag(destination, meta: meta, cover: cover)
                }.value
                // Finder/Quick Look never show artwork embedded in FLAC (and many
                // other formats), so also use the cover as the file's Finder icon.
                if let cover, let image = NSImage(data: cover) {
                    NSWorkspace.shared.setIcon(image, forFile: destination.path(percentEncoded: false))
                }
                saved.append(destination)
            } catch {
                failures.append("\(song.title): \(error.localizedDescription)")
            }
            active[key] = Double(i + 1) / Double(songs.count)
        }

        if !failures.isEmpty {
            lastError = String(localized: "\(failures.count) di \(songs.count) brani non scaricati.") + "\n\n" + failures.prefix(5).joined(separator: "\n")
        }
        if !saved.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(subfolder != nil ? [directory] : saved)
        }
    }

    /// Navidrome answers errors (e.g. downloads disabled) with HTTP 200 and a
    /// JSON/XML body, which must not be saved as an audio file.
    private nonisolated static func validate(response: URLResponse, file: URL) throws {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(http.statusCode)
        }
        let type = response.mimeType?.lowercased() ?? ""
        guard type.contains("json") || type.contains("xml") || type.hasPrefix("text/") else { return }
        let data = (try? Data(contentsOf: file)) ?? Data()
        if let envelope = try? JSONDecoder().decode(SubsonicEnvelope.self, from: data), let error = envelope.response.error {
            throw error
        }
        throw DownloadError.notAudio
    }

    private func sanitize(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "_")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    }

    private func uniqueURL(in directory: URL, name: String, ext: String) -> URL {
        var candidate = directory.appending(path: "\(name).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = directory.appending(path: "\(name) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}

nonisolated enum DownloadError: LocalizedError {
    case notAudio
    var errorDescription: String? {
        String(localized: "Il server non ha restituito un file audio. Controlla che i download siano abilitati su Navidrome.")
    }
}
