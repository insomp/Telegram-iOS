import CryptoKit
import Foundation
import Security

/// The web client supplies opaque records. Protect even configuration records
/// under a device-local key. Serialize generation and writes on one queue.
enum Vault {
    private enum Failure: Error { case unavailable }
    private static let queue = DispatchQueue(label: "chat.vault")
    private static let maximum = 32 * 1024 * 1024

    static func perform(action: String, key: String, value: Any?, completion: @escaping (Bool, Any) -> Void) {
        queue.async {
            do {
                guard !key.isEmpty, key.utf8.count <= 1024 else { throw Failure.unavailable }
                let id = Data(SHA256.hash(data: Data(key.utf8)))
                let name = id.map { String(format: "%02x", $0) }.joined()
                let store = FileManager.default
                var directory = try store.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true)
                    .appendingPathComponent("ChatVault", isDirectory: true)
                try store.createDirectory(at: directory, withIntermediateDirectories: true)
                var attributes = URLResourceValues()
                attributes.isExcludedFromBackup = true
                try directory.setResourceValues(attributes)
                let path = directory.appendingPathComponent(name)
                if action == "save" {
                    guard let text = value as? String, text.utf8.count <= maximum else { throw Failure.unavailable }
                    let box = try AES.GCM.seal(Data(text.utf8), using: deviceKey(), authenticating: id)
                    guard let data = box.combined else { throw Failure.unavailable }
                    try data.write(to: path, options: [.atomic, .completeFileProtection])
                    completion(true, true)
                } else if store.fileExists(atPath: path.path) {
                    let sealed = try Data(contentsOf: path)
                    guard sealed.count <= maximum + 28 else { throw Failure.unavailable }
                    let box = try AES.GCM.SealedBox(combined: sealed)
                    let data = try AES.GCM.open(box, using: deviceKey(), authenticating: id)
                    guard let text = String(data: data, encoding: .utf8) else { throw Failure.unavailable }
                    completion(true, text)
                } else {
                    completion(true, NSNull())
                }
            } catch {
                completion(false, "storage")
            }
        }
    }

    private static func deviceKey() throws -> SymmetricKey {
        let identity: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Bundle.main.bundleIdentifier ?? "org.desktopchat.phase4",
            kSecAttrAccount: "local-vault-v1",
            kSecAttrSynchronizable: false
        ]
        var query = identity
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let bytes = result as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        guard status == errSecItemNotFound else { throw Failure.unavailable }
        let key = SymmetricKey(size: .bits256)
        var item = identity
        item[kSecValueData] = key.withUnsafeBytes { Data($0) }
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Failure.unavailable }
        return key
    }
}
