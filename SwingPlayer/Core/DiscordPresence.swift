import Foundation
import Observation
import os

/// Keys of the Discord settings in UserDefaults.
nonisolated enum DiscordPrefs {
    static let enabled = "discord.enabled"
    static let clientID = "discord.clientID"
    static let imageKey = "discord.imageKey"
    static let showCover = "discord.showCover"
}

/// Talks to the Discord desktop app over its local socket (the "Rich Presence"
/// IPC protocol): frames of [opcode: Int32 LE][length: Int32 LE][JSON].
/// Everything runs on a private queue because the socket calls block.
nonisolated final class DiscordIPC: @unchecked Sendable {
    enum Status: Equatable, Sendable {
        case off, discordNotRunning, connected, rejected(String)
    }

    private let queue = DispatchQueue(label: "cc.bruschetta.SwingPlayer.discord")
    /// Read with: log show --last 5m --predicate 'subsystem == "cc.bruschetta.SwingPlayer"'
    private let log = Logger(subsystem: "cc.bruschetta.SwingPlayer", category: "discord")
    private var fd: Int32 = -1
    private var connectedID: String?
    private var lastAttempt = Date.distantPast
    private var desired: Data?          // activity JSON we want Discord to show
    private var desiredID = ""
    private var sent: Data?
    private var status = Status.off
    private let onStatus: @Sendable (Status) -> Void

    init(onStatus: @escaping @Sendable (Status) -> Void) {
        self.onStatus = onStatus
    }

    /// Sets what should be shown. Called often; only changes are sent.
    func show(activity: Data, clientID: String) {
        queue.async {
            self.desired = activity
            self.desiredID = clientID
            self.flush()
        }
    }

    /// Removes the presence and closes the connection.
    func clear() {
        queue.async {
            self.desired = nil
            if self.fd >= 0 {
                _ = self.sendActivity(nil)
                self.close()
            }
            self.report(.off)
        }
    }

    private func flush() {
        guard let desired else { return }
        if fd >= 0, connectedID != desiredID { close() }
        if fd >= 0 {
            // Notice when Discord quit or dropped us: a closed socket reads as zero
            // bytes. Without this the presence stayed lost until the next song.
            var byte: UInt8 = 0
            let n = recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
            if n == 0 || (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK) {
                log.notice("connection lost, will reconnect")
                close()
                report(.discordNotRunning)
            }
        }
        if fd < 0 {
            // Discord may simply not be running: retry quietly every few seconds.
            guard Date().timeIntervalSince(lastAttempt) > 8 else { return }
            lastAttempt = Date()
            guard connect(clientID: desiredID) else { return }
        }
        guard sent != desired else { return }
        if sendActivity(desired) {
            sent = desired
        } else {
            close()
            report(.discordNotRunning)
        }
    }

    private func report(_ new: Status) {
        guard new != status else { return }
        status = new
        log.notice("status: \(String(describing: new), privacy: .public)")
        onStatus(new)
    }

    // MARK: Socket

    private func connect(clientID: String) -> Bool {
        for path in Self.socketPaths() {
            let handle = socket(AF_UNIX, SOCK_STREAM, 0)
            guard handle >= 0 else { continue }
            var on: Int32 = 1
            setsockopt(handle, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(handle, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(handle, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(path.utf8CString)
            guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { Darwin.close(handle); continue }
            withUnsafeMutableBytes(of: &address.sun_path) { raw in
                for (i, byte) in bytes.enumerated() { raw[i] = UInt8(bitPattern: byte) }
            }
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(handle, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard result == 0 else {
                log.notice("connect failed, errno \(errno)")
                Darwin.close(handle)
                continue
            }

            fd = handle
            let hello = try? JSONSerialization.data(withJSONObject: ["v": 1, "client_id": clientID])
            guard let hello, write(opcode: 0, payload: hello), let (opcode, reply) = read() else {
                log.notice("handshake got no answer, errno \(errno)")
                close()
                continue
            }
            let json = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any]
            log.notice("handshake answer: opcode \(opcode), \(json?["evt"] as? String ?? json?["message"] as? String ?? "?", privacy: .public)")
            if opcode == 1, json?["evt"] as? String == "READY" {
                connectedID = clientID
                sent = nil
                report(.connected)
                return true
            }
            // Discord answered but refused us (typically a wrong Application ID).
            close()
            report(.rejected(json?["message"] as? String ?? "Discord ha rifiutato la connessione"))
            return false
        }
        report(.discordNotRunning)
        return false
    }

    /// Discord's sockets live in the user's real temporary folder
    /// (/var/folders/xx/yyyy/T/discord-ipc-N). Inside the sandbox every API that
    /// returns "the temporary folder" points at the app's own container instead, so
    /// the real one is found by looking for sockets owned by this user.
    private static func socketPaths() -> [String] {
        let root = "/private/var/folders"
        let files = FileManager.default
        var found: [String] = []
        for first in (try? files.contentsOfDirectory(atPath: root)) ?? [] {
            for second in (try? files.contentsOfDirectory(atPath: "\(root)/\(first)")) ?? [] {
                for index in 0..<10 {
                    let path = "\(root)/\(first)/\(second)/T/discord-ipc-\(index)"
                    var info = stat()
                    if stat(path, &info) == 0, info.st_uid == getuid() { found.append(path) }
                }
            }
        }
        return found
    }

    private func close() {
        if fd >= 0 { Darwin.close(fd) }
        fd = -1
        connectedID = nil
        sent = nil
    }

    private func sendActivity(_ activity: Data?) -> Bool {
        let activityObject: Any = activity.flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? NSNull()
        let command: [String: Any] = [
            "cmd": "SET_ACTIVITY",
            "args": ["pid": Int(ProcessInfo.processInfo.processIdentifier), "activity": activityObject],
            "nonce": UUID().uuidString,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: command),
              write(opcode: 1, payload: data), let (_, reply) = read() else {
            log.notice("activity got no answer, errno \(errno)")
            return false
        }
        log.notice("activity answer: \(String(data: reply.prefix(300), encoding: .utf8) ?? "?", privacy: .public)")
        if let json = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any],
           json["evt"] as? String == "ERROR" {
            let message = (json["data"] as? [String: Any])?["message"] as? String
            report(.rejected(message ?? "Discord ha rifiutato l'attività"))
        }
        return true
    }

    private func write(opcode: Int32, payload: Data) -> Bool {
        var frame = Data()
        withUnsafeBytes(of: opcode.littleEndian) { frame.append(contentsOf: $0) }
        withUnsafeBytes(of: Int32(payload.count).littleEndian) { frame.append(contentsOf: $0) }
        frame.append(payload)
        return frame.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }

    private func read() -> (Int32, Data)? {
        guard let header = readExactly(8) else { return nil }
        let opcode = header.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(as: Int32.self)) }
        let length = header.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: Int32.self)) }
        guard length >= 0, length < 1 << 20, let body = readExactly(Int(length)) else { return nil }
        return (opcode, body)
    }

    private func readExactly(_ count: Int) -> Data? {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let n = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + offset, count - offset) }
            if n <= 0 { return nil }
            offset += n
        }
        return data
    }
}

/// Mirrors the player onto Discord: song, artist, album and a progress bar.
@Observable
final class DiscordPresence {
    private(set) var status = DiscordIPC.Status.off
    @ObservationIgnored private var ipc: DiscordIPC!
    @ObservationIgnored private var lastStart = 0
    @ObservationIgnored private var lastKey = ""
    @ObservationIgnored private var lastPayload: Data?
    @ObservationIgnored private var active = false
    /// Public cover links by album id; an empty string means "asked, none available".
    @ObservationIgnored private var covers: [String: String] = [:]

    init() {
        ipc = DiscordIPC { [weak self] status in
            Task { @MainActor [weak self] in self?.status = status }
        }
    }

    /// Called about once a second with the player's current state.
    func update(player: Player, client: SubsonicClient?) {
        let defaults = UserDefaults.standard
        let clientID = (defaults.string(forKey: DiscordPrefs.clientID) ?? "").trimmingCharacters(in: .whitespaces)
        guard defaults.bool(forKey: DiscordPrefs.enabled), !clientID.isEmpty else {
            if active { active = false; lastPayload = nil; lastKey = ""; ipc.clear() }
            return
        }
        active = true
        let imageKey = (defaults.string(forKey: DiscordPrefs.imageKey) ?? "").trimmingCharacters(in: .whitespaces)

        let showCover = defaults.object(forKey: DiscordPrefs.showCover) as? Bool ?? true

        var activity: [String: Any] = ["type": 2]   // 2 = "Listening to"
        var assets: [String: Any] = [:]
        var key = clientID + "|" + imageKey
        var start = 0

        if let song = player.currentSong {
            // Cover: the album's public link from the server, else the fixed image.
            var image = imageKey
            if showCover, let albumID = song.albumId, let client {
                if let known = covers[albumID] {
                    if !known.isEmpty { image = known }
                } else {
                    covers[albumID] = ""
                    Task { [weak self] in
                        let url = await client.publicCoverURL(albumID: albumID)
                        self?.covers[albumID] = url ?? ""
                    }
                }
            }
            activity["details"] = Self.field(song.title)
            let album = song.album ?? ""
            if image.isEmpty {
                // Without an image Discord has no third line, so the album shares the second.
                activity["state"] = Self.field([song.artistDisplay, album].filter { !$0.isEmpty }.joined(separator: " — "))
            } else {
                assets["large_image"] = image
                activity["state"] = Self.field(song.artistDisplay)
                if !album.isEmpty { assets["large_text"] = Self.field(album) }
            }
            key += "|" + image
            let length = player.duration > 0 ? player.duration : Double(song.durationValue)
            if player.isPlaying, length > 0 {
                start = Int(Date().timeIntervalSince1970 - player.currentTime)
                // A seek moves the start time; normal playback keeps it steady.
                if abs(start - lastStart) <= 2 { start = lastStart }
                activity["timestamps"] = ["start": start * 1000, "end": (start + Int(length)) * 1000]
            } else if !player.isPlaying {
                assets["small_text"] = String(localized: "In pausa")
            }
            key += "|\(song.id)|\(player.isPlaying)|\(start)"
        } else if let radio = player.radio {
            if !imageKey.isEmpty { assets["large_image"] = imageKey }
            activity["details"] = Self.field(radio.name)
            activity["state"] = String(localized: "Radio")
            key += "|radio|\(radio.id)"
        } else {
            if !imageKey.isEmpty { assets["large_image"] = imageKey }
            activity["details"] = String(localized: "Nessun brano in riproduzione")
            key += "|idle"
        }
        if !assets.isEmpty { activity["assets"] = assets }

        if key != lastKey {
            lastKey = key
            lastStart = start
            lastPayload = try? JSONSerialization.data(withJSONObject: activity, options: [.sortedKeys])
        }
        // Sent every tick: the connection layer ignores repeats and uses the call to
        // retry when Discord was closed and has since been opened.
        if let lastPayload { ipc.show(activity: lastPayload, clientID: clientID) }
    }

    /// Discord wants 2–128 characters per text field.
    private static func field(_ text: String) -> String {
        let trimmed = String(text.prefix(128))
        return trimmed.count < 2 ? trimmed + " " + "\u{200B}" : trimmed
    }
}
