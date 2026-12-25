import Foundation
import Security

public protocol CredentialStoring: Sendable {
    func loadCredentials() throws -> StoredCredentials?
    func saveCredentials(_ credentials: StoredCredentials) throws
    func clearCredentials() throws
}

public enum KeychainStoreError: Error, LocalizedError {
    case unexpectedStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "Keychain error (\(status))"
        }
    }
}

public final class KeychainCredentialStore: CredentialStoring, @unchecked Sendable {
    private let service: String
    private let account: String
    private let lock = NSLock()

    public init(service: String = "com.hang.OpenCodeRemote", account: String = "active-session") {
        self.service = service
        self.account = account
    }

    public func loadCredentials() throws -> StoredCredentials? {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
        guard let data = item as? Data else {
            return nil
        }
        return try JSONDecoder().decode(StoredCredentials.self, from: data)
    }

    public func saveCredentials(_ credentials: StoredCredentials) throws {
        lock.lock()
        defer { lock.unlock() }

        let data = try JSONEncoder().encode(credentials)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            for (k, v) in attributes {
                addQuery[k] = v
            }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainStoreError.unexpectedStatus(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw KeychainStoreError.unexpectedStatus(updateStatus)
        }
    }

    public func clearCredentials() throws {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }
}

public final class InMemoryCredentialStore: CredentialStoring, @unchecked Sendable {
    private var stored: StoredCredentials?
    private let lock = NSLock()

    public init(initial: StoredCredentials? = nil) {
        self.stored = initial
    }

    public func loadCredentials() throws -> StoredCredentials? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    public func saveCredentials(_ credentials: StoredCredentials) throws {
        lock.lock()
        defer { lock.unlock() }
        stored = credentials
    }

    public func clearCredentials() throws {
        lock.lock()
        defer { lock.unlock() }
        stored = nil
    }
}
