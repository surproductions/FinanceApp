import Foundation
import Security

/// Files on this device, readable only while it is unlocked.
struct FileStore {
    let folder: URL

    init(folder: URL? = nil) {
        self.folder = folder ?? URL.applicationSupportDirectory.appending(path: "Glidepath", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
    }

    func url(_ name: String) -> URL { folder.appending(path: name + ".json") }

    func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            // Never overwrite something the user made: set the unreadable file aside.
            let aside = url(name + "-unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url(name), to: aside)
            return nil
        }
    }

    @discardableResult
    func save<T: Encodable>(_ value: T, _ name: String) -> Bool {
        do {
            try JSONEncoder().encode(value).write(to: url(name), options: [.atomic, .completeFileProtection])
            return true
        } catch {
            return false
        }
    }

    func delete(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }
}

struct ServerCredentials: Codable, Equatable {
    var url: URL
    var key: String
}

/// The server address and access key, in the Keychain, on this device only.
enum Keychain {
    private static let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.glidepath.server",
        kSecAttrAccount as String: "credentials",
    ]

    static func load() -> ServerCredentials? {
        var query = base
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(ServerCredentials.self, from: data)
    }

    static func save(_ credentials: ServerCredentials) -> Bool {
        guard let data = try? JSONEncoder().encode(credentials) else { return false }
        SecItemDelete(base as CFDictionary)
        var item = base
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete() { SecItemDelete(base as CFDictionary) }

    /// 256 random bits, safe to paste anywhere.
    static func randomKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
