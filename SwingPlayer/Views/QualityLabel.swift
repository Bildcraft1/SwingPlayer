import SwiftUI

/// Keys for the "Qualità audio" settings.
enum QualityPrefs {
    static let inLists = "quality.inLists"
    static let inQueue = "quality.inQueue"
    static let inNowPlaying = "quality.inNowPlaying"
    static let format = "quality.format"
    static let bitrate = "quality.bitrate"
    static let sampleRate = "quality.sampleRate"
    static let size = "quality.size"
}

enum AudioQuality {
    private static let losslessFormats: Set<String> = ["flac", "alac", "wav", "aif", "aiff", "ape", "wv", "dsf", "dff", "tta"]

    static func isLossless(_ song: Song) -> Bool {
        if let s = song.suffix?.lowercased(), losslessFormats.contains(s) { return true }
        return song.contentType?.lowercased().contains("flac") == true
    }

    static func isHiRes(_ song: Song) -> Bool {
        isLossless(song) && ((song.bitDepth ?? 0) > 16 || (song.samplingRate ?? 0) > 48_000)
    }

    /// "LOSSLESS" / "HI-RES LOSSLESS" badge, only for lossless sources.
    static func badge(_ song: Song) -> String? {
        guard isLossless(song) else { return nil }
        return isHiRes(song) ? "HI-RES LOSSLESS" : "LOSSLESS"
    }

    static func details(_ song: Song, format: Bool, bitrate: Bool, sampleRate: Bool, size: Bool) -> [String] {
        var parts: [String] = []
        if format, let s = song.suffix, !s.isEmpty { parts.append(s.uppercased()) }
        if sampleRate, let sr = song.samplingRate, sr > 0 {
            let khz = (Double(sr) / 1000).formatted(.number.precision(.fractionLength(0...1)))
            if let bd = song.bitDepth, bd > 0 {
                parts.append("\(bd)-bit/\(khz) kHz")
            } else {
                parts.append("\(khz) kHz")
            }
        }
        if bitrate, let br = song.bitRate, br > 0 { parts.append("\(br) kbps") }
        if size, let bytes = song.size, bytes > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        }
        return parts
    }
}

/// Compact "LOSSLESS · FLAC · 24-bit/96 kHz · 2304 kbps" label.
struct QualityLabel: View {
    let song: Song
    var large = false

    @AppStorage(QualityPrefs.format) private var showFormat = true
    @AppStorage(QualityPrefs.bitrate) private var showBitrate = true
    @AppStorage(QualityPrefs.sampleRate) private var showSampleRate = true
    @AppStorage(QualityPrefs.size) private var showSize = false

    var body: some View {
        let badge = showFormat ? AudioQuality.badge(song) : nil
        let parts = AudioQuality.details(song, format: showFormat, bitrate: showBitrate,
                                         sampleRate: showSampleRate, size: showSize)
        if badge != nil || !parts.isEmpty {
            HStack(spacing: 6) {
                if let badge {
                    Text(badge)
                        .font(.system(size: large ? 9.5 : 8.5, weight: .bold))
                        .padding(.horizontal, large ? 6 : 4)
                        .padding(.vertical, large ? 2 : 1)
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).stroke(lineWidth: 1))
                }
                if !parts.isEmpty {
                    Text(parts.joined(separator: " · "))
                        .font(.system(size: large ? 11 : 10, weight: .medium).monospacedDigit())
                }
            }
            .lineLimit(1)
            .foregroundStyle(.secondary)
            .help(parts.joined(separator: " · "))
        }
    }
}
