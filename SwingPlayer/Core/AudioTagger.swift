import Foundation
import ImageIO

/// Writes metadata and cover art into downloaded MP3 (ID3v2.3) and FLAC files.
/// Existing tags win: it only fills in what the file is missing.
nonisolated enum AudioTagger {
    struct Metadata: Sendable {
        var title: String?
        var artist: String?
        var album: String?
        var albumArtist: String?
        var track: Int?
        var disc: Int?
        var year: Int?
        var genre: String?
    }

    static func tag(_ file: URL, meta: Metadata, cover: Data?) throws {
        switch file.pathExtension.lowercased() {
        case "mp3": try tagMP3(file, meta: meta, cover: cover)
        case "flac": try tagFLAC(file, meta: meta, cover: cover)
        default: break
        }
    }

    // MARK: MP3 / ID3v2.3

    static func tagMP3(_ file: URL, meta: Metadata, cover: Data?) throws {
        let data = try Data(contentsOf: file)
        var audioStart = 0
        if data.count > 10, data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 {   // "ID3"
            let size = syncsafeDecode(data[6], data[7], data[8], data[9])
            let tagEnd = min(10 + size, data.count)
            let existing = data.subdata(in: 10..<tagEnd)
            // Already carries artwork and a title: treat it as properly tagged.
            if existing.range(of: Data("APIC".utf8)) != nil, existing.range(of: Data("TIT2".utf8)) != nil {
                return
            }
            audioStart = tagEnd + (data[5] & 0x10 != 0 ? 10 : 0)
        }

        var frames = Data()
        func text(_ id: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            var payload = Data([0x01, 0xFF, 0xFE])                 // UTF-16 with BOM
            payload.append(value.data(using: .utf16LittleEndian) ?? Data())
            frames.append(frame(id, payload))
        }
        text("TIT2", meta.title)
        text("TPE1", meta.artist)
        text("TALB", meta.album)
        text("TPE2", meta.albumArtist)
        text("TRCK", meta.track.map(String.init))
        text("TPOS", meta.disc.map(String.init))
        text("TYER", meta.year.map(String.init))
        text("TCON", meta.genre)
        if let cover {
            var payload = Data([0x00])                              // ISO-8859-1
            payload.append(Data(mimeType(of: cover).utf8))
            payload.append(contentsOf: [0x00, 0x03, 0x00])          // NUL, front cover, empty description
            payload.append(cover)
            frames.append(frame("APIC", payload))
        }
        guard !frames.isEmpty else { return }

        let padding = 2048
        var out = Data("ID3".utf8)
        out.append(contentsOf: [0x03, 0x00, 0x00])
        out.append(syncsafeEncode(frames.count + padding))
        out.append(frames)
        out.append(Data(count: padding))
        out.append(data.subdata(in: audioStart..<data.count))
        try out.write(to: file, options: .atomic)
    }

    private static func frame(_ id: String, _ payload: Data) -> Data {
        var d = Data(id.utf8)
        d.append(be32(payload.count))
        d.append(contentsOf: [0x00, 0x00])
        d.append(payload)
        return d
    }

    // MARK: FLAC

    static func tagFLAC(_ file: URL, meta: Metadata, cover: Data?) throws {
        let data = try Data(contentsOf: file)
        guard data.count > 8, data.prefix(4) == Data("fLaC".utf8) else { return }

        var blocks: [(type: UInt8, body: Data)] = []
        var pos = 4
        var last = false
        while !last, pos + 4 <= data.count {
            let header = data[pos]
            last = header & 0x80 != 0
            let length = Int(data[pos + 1]) << 16 | Int(data[pos + 2]) << 8 | Int(data[pos + 3])
            guard pos + 4 + length <= data.count else { return }      // malformed: leave untouched
            blocks.append((header & 0x7F, data.subdata(in: pos + 4..<pos + 4 + length)))
            pos += 4 + length
        }
        guard blocks.first?.type == 0 else { return }                // STREAMINFO must come first
        let audio = data.subdata(in: pos..<data.count)

        var vendor = "SwingPlayer"
        var comments: [String] = []
        if let vc = blocks.first(where: { $0.type == 4 })?.body {
            (vendor, comments) = parseVorbisComment(vc) ?? (vendor, [])
        }
        let presentKeys = Set(comments.compactMap { $0.split(separator: "=", maxSplits: 1).first?.uppercased() })
        let wanted: [(String, String?)] = [
            ("TITLE", meta.title), ("ARTIST", meta.artist), ("ALBUM", meta.album),
            ("ALBUMARTIST", meta.albumArtist), ("TRACKNUMBER", meta.track.map(String.init)),
            ("DISCNUMBER", meta.disc.map(String.init)), ("DATE", meta.year.map(String.init)),
            ("GENRE", meta.genre),
        ]
        let additions = wanted.compactMap { key, value -> String? in
            guard let value, !value.isEmpty, !presentKeys.contains(key) else { return nil }
            return "\(key)=\(value)"
        }
        let addPicture = cover != nil && !blocks.contains { $0.type == 6 }
        guard !additions.isEmpty || addPicture else { return }

        var newBlocks = blocks.filter { $0.type != 4 && $0.type != 1 }   // drop old comment + padding
        newBlocks.insert((4, buildVorbisComment(vendor: vendor, comments: comments + additions)), at: 1)
        if addPicture, let cover { newBlocks.append((6, buildPicture(cover))) }
        newBlocks.append((1, Data(count: 2048)))

        var out = Data("fLaC".utf8)
        for (i, block) in newBlocks.enumerated() {
            let isLast = i == newBlocks.count - 1
            out.append(block.type | (isLast ? 0x80 : 0))
            out.append(contentsOf: [UInt8((block.body.count >> 16) & 0xFF),
                                    UInt8((block.body.count >> 8) & 0xFF),
                                    UInt8(block.body.count & 0xFF)])
            out.append(block.body)
        }
        out.append(audio)
        try out.write(to: file, options: .atomic)
    }

    private static func parseVorbisComment(_ d: Data) -> (String, [String])? {
        var p = d.startIndex
        func le32() -> Int? {
            guard p + 4 <= d.endIndex else { return nil }
            defer { p += 4 }
            return Int(d[p]) | Int(d[p + 1]) << 8 | Int(d[p + 2]) << 16 | Int(d[p + 3]) << 24
        }
        func string(_ n: Int) -> String? {
            guard n >= 0, p + n <= d.endIndex else { return nil }
            defer { p += n }
            return String(data: d[p..<p + n], encoding: .utf8)
        }
        guard let vlen = le32(), let vendor = string(vlen), let count = le32() else { return nil }
        var comments: [String] = []
        for _ in 0..<count {
            guard let len = le32(), let c = string(len) else { break }
            comments.append(c)
        }
        return (vendor, comments)
    }

    private static func buildVorbisComment(vendor: String, comments: [String]) -> Data {
        var d = Data()
        let v = Data(vendor.utf8)
        d.append(le32(v.count)); d.append(v)
        d.append(le32(comments.count))
        for c in comments {
            let b = Data(c.utf8)
            d.append(le32(b.count)); d.append(b)
        }
        return d
    }

    private static func buildPicture(_ image: Data) -> Data {
        let mime = Data(mimeType(of: image).utf8)
        var width = 0, height = 0
        if let src = CGImageSourceCreateWithData(image as CFData, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            width = props[kCGImagePropertyPixelWidth] as? Int ?? 0
            height = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        }
        var d = Data()
        d.append(be32(3))                    // front cover
        d.append(be32(mime.count)); d.append(mime)
        d.append(be32(0))                    // description
        d.append(be32(width)); d.append(be32(height))
        d.append(be32(24)); d.append(be32(0))
        d.append(be32(image.count)); d.append(image)
        return d
    }

    // MARK: Helpers

    static func mimeType(of image: Data) -> String {
        image.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
    }

    private static func be32(_ v: Int) -> Data {
        Data([UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)])
    }

    private static func le32(_ v: Int) -> Data {
        Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
    }

    private static func syncsafeEncode(_ v: Int) -> Data {
        Data([UInt8((v >> 21) & 0x7F), UInt8((v >> 14) & 0x7F), UInt8((v >> 7) & 0x7F), UInt8(v & 0x7F)])
    }

    private static func syncsafeDecode(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Int {
        Int(a & 0x7F) << 21 | Int(b & 0x7F) << 14 | Int(c & 0x7F) << 7 | Int(d & 0x7F)
    }
}
