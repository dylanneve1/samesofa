import Foundation
import Security

// GIF search (not switched on yet). Searching needs a provider's API key (Tenor or GIPHY),
// which SameSofa doesn't ship: no key is ever kept in the code or the repository. To add one:
//
//  1. Write a `GifSearchProvider` for the service (search → `GifSearchResult`s whose `gifURL`
//     is a direct https link to a GIF of at most `ChatLimits.gifMaxBytes`).
//  2. Register it: `GifSearch.makeProvider = { key in MyProvider(key: key) }` (e.g. in AppModel).
//  3. Store the person's key with `GifSearchKey.save(_:)` (a field in Settings): it lives in the
//     login Keychain, never in UserDefaults or the repo.
//  4. Show a search field in the chat's GIF menu when `GifSearch.provider()` isn't nil; send a
//     picked result with `ChatSession.sendGif(from:)`, which fetches it on this Mac and sends the
//     bytes over the call (the partner's Mac never contacts the provider).
//
// Only the words typed into the search go to the provider, from this Mac; never the chat.

/// One search result.
public struct GifSearchResult: Equatable, Sendable, Identifiable {
    public var id: String
    /// A small preview to show in the picker.
    public var previewURL: URL
    /// The GIF to send (fetched on this Mac when picked).
    public var gifURL: URL
    public var description: String

    public init(id: String, previewURL: URL, gifURL: URL, description: String) {
        self.id = id
        self.previewURL = previewURL
        self.gifURL = gifURL
        self.description = description
    }
}

/// A GIF search service.
public protocol GifSearchProvider: Sendable {
    /// Shown under results ("Powered by GIPHY"), as the services require.
    var attribution: String { get }
    func search(_ query: String, limit: Int) async throws -> [GifSearchResult]
}

public enum GifSearch {
    /// Makes the provider from a key; nil until a provider is written and registered.
    nonisolated(unsafe) public static var makeProvider: ((String) -> GifSearchProvider)?

    /// The search to use, or nil (no provider registered, or no key saved): then there is no search, only files, pasting and links.
    public static func provider() -> GifSearchProvider? {
        guard let make = makeProvider, let key = GifSearchKey.load(), !key.isEmpty else { return nil }
        return make(key)
    }
}

/// The GIF search key, in the login Keychain (a generic password for this app).
public enum GifSearchKey {
    static let service = "app.samesofa.gif-search"
    static let account = "api-key"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public static func save(_ key: String) -> Bool {
        let data = Data(key.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    public static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
