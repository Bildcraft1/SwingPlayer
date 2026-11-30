import AppKit
import ImageIO
import Security

/// Tiny wrapper around the macOS keychain for storing the server password.
enum Keychain {
    private static let service = "SwingPlayer"

    static func set(_ value: String, account: String) {
        delete(account: account)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecValueData: Data(value.utf8),
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func get(account: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Checks for an entry without reading its secret, so it never prompts.
    static func exists(account: String) -> Bool {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func delete(account: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Fully decodes image data up front. `NSImage(data:)` decodes lazily on first
/// draw, i.e. on the main thread in the middle of a scroll.
nonisolated enum ImageDecoder {
    struct Box: @unchecked Sendable { let image: NSImage }

    static func decode(_ data: Data) -> Box? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        return Box(image: NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
    }
}

/// In-memory cover art cache with request de-duplication.
final class ImageCache {
    static let shared = ImageCache()

    private let cache = NSCache<NSString, NSImage>()
    private var inflight: [String: Task<NSImage?, Never>] = [:]

    init() {
        cache.countLimit = 800
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
    }

    func cached(_ key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func image(for url: URL, key: String) async -> NSImage? {
        if let image = cached(key) { return image }
        if let task = inflight[key] { return await task.value }
        let task = Task<NSImage?, Never> {
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            return await Task.detached(priority: .userInitiated) { ImageDecoder.decode(data) }.value?.image
        }
        inflight[key] = task
        let image = await task.value
        inflight[key] = nil
        if let image { cache.setObject(image, forKey: key as NSString) }
        return image
    }
}
