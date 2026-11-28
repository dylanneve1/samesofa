import CryptoKit
import Foundation
import SameSofaCore
import Security

/// Where this Mac keeps what it needs to remember its partner: its own
/// signing key (secret) and the partner's public key and name (not secret).
///
/// The app keeps the key in the login Keychain and the rest in its
/// preferences; synthetic copies and tests use a folder or memory, so that
/// they never touch the Keychain.
public protocol PairingStore: AnyObject {
    func loadKey() -> Curve25519.Signing.PrivateKey?
    func saveKey(_ key: Curve25519.Signing.PrivateKey) throws
    func deleteKey()
    func loadPartner() -> PairedPartner?
    func savePartner(_ partner: PairedPartner?)
    /// Small settings that go with the pairing (own name, joining by itself, last camera and mic choice).
    func value(_ key: String) -> Any?
    func setValue(_ value: Any?, for key: String)
}

public enum PairingStoreError: Error {
    case keychain(OSStatus)
    case file(Error)
}

/// The app's store: the signing key in the Keychain, everything else in UserDefaults.
public final class KeychainPairingStore: PairingStore {
    private let service = "SameSofa pairing"
    private let account = "device-key"
    private let defaults: UserDefaults
    private let prefix = "pairing."

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func loadKey() -> Curve25519.Signing.PrivateKey? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? Curve25519.Signing.PrivateKey(rawRepresentation: data)
    }

    public func saveKey(_ key: Curve25519.Signing.PrivateKey) throws {
        deleteKey()
        var q = query
        q[kSecValueData as String] = key.rawRepresentation
        q[kSecAttrLabel as String] = "SameSofa pairing key"
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw PairingStoreError.keychain(status) }
    }

    public func deleteKey() { SecItemDelete(query as CFDictionary) }

    public func loadPartner() -> PairedPartner? {
        defaults.data(forKey: prefix + "partner").flatMap { try? JSONDecoder().decode(PairedPartner.self, from: $0) }
    }

    public func savePartner(_ partner: PairedPartner?) {
        if let partner, let data = try? JSONEncoder().encode(partner) { defaults.set(data, forKey: prefix + "partner") } else { defaults.removeObject(forKey: prefix + "partner") }
    }

    public func value(_ key: String) -> Any? { defaults.object(forKey: prefix + key) }
    public func setValue(_ value: Any?, for key: String) { defaults.set(value, forKey: prefix + key) }
}

/// A folder (synthetic copies, screenshots): key.raw (mode 600), partner.json, settings.json.
public final class FolderPairingStore: PairingStore {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private var keyFile: URL { folder.appendingPathComponent("key.raw") }
    private var partnerFile: URL { folder.appendingPathComponent("partner.json") }
    private var settingsFile: URL { folder.appendingPathComponent("settings.json") }

    public func loadKey() -> Curve25519.Signing.PrivateKey? {
        (try? Data(contentsOf: keyFile)).flatMap { try? Curve25519.Signing.PrivateKey(rawRepresentation: $0) }
    }

    public func saveKey(_ key: Curve25519.Signing.PrivateKey) throws {
        do {
            try key.rawRepresentation.write(to: keyFile, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
        } catch { throw PairingStoreError.file(error) }
    }

    public func deleteKey() { try? FileManager.default.removeItem(at: keyFile) }

    public func loadPartner() -> PairedPartner? {
        (try? Data(contentsOf: partnerFile)).flatMap { try? JSONDecoder().decode(PairedPartner.self, from: $0) }
    }

    public func savePartner(_ partner: PairedPartner?) {
        if let partner, let data = try? JSONEncoder().encode(partner) { try? data.write(to: partnerFile, options: .atomic) } else { try? FileManager.default.removeItem(at: partnerFile) }
    }

    private func settings() -> [String: Any] {
        (try? Data(contentsOf: settingsFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    public func value(_ key: String) -> Any? { settings()[key] }

    public func setValue(_ value: Any?, for key: String) {
        var all = settings()
        all[key] = value
        if let data = try? JSONSerialization.data(withJSONObject: all) { try? data.write(to: settingsFile, options: .atomic) }
    }
}

/// Memory only (tests).
public final class MemoryPairingStore: PairingStore {
    private var key: Curve25519.Signing.PrivateKey?
    private var partner: PairedPartner?
    private var values: [String: Any] = [:]

    public init() {}
    public func loadKey() -> Curve25519.Signing.PrivateKey? { key }
    public func saveKey(_ key: Curve25519.Signing.PrivateKey) throws { self.key = key }
    public func deleteKey() { key = nil }
    public func loadPartner() -> PairedPartner? { partner }
    public func savePartner(_ partner: PairedPartner?) { self.partner = partner }
    public func value(_ key: String) -> Any? { values[key] }
    public func setValue(_ value: Any?, for key: String) { values[key] = value }
}
