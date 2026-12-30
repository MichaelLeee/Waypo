import CryptoKit
import Foundation
import Security

/// Persists tunnel configuration in the App Group container so both the app
/// and the packet tunnel extension read the same source of truth.
struct TunnelStore {
    static let appGroupID = "group.org.waypo"

    private let suiteName: String

    private let secrets: any SecretStore

    init(suiteName: String = TunnelStore.appGroupID, secrets: any SecretStore = KeychainSecretStore()) {
        self.suiteName = suiteName
        self.secrets = secrets
    }

    private var defaults: UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    // MARK: - Active configuration (what the provider extension reads)

    func loadConfiguration() -> TunnelConfiguration {
        guard let data = storedData(forKey: Keys.configuration),
              let config = try? JSONDecoder().decode(TunnelConfiguration.self, from: data)
        else {
            return .default
        }
        return config
    }

    /// For the tunnel. Falling back to the placeholder there would report a
    /// connection that bypasses the user's server, so unreadable data throws.
    func loadConfigurationForTunnel() throws -> TunnelConfiguration {
        guard defaults?.data(forKey: Keys.configuration) != nil else { return .default }
        guard let data = storedData(forKey: Keys.configuration) else {
            throw NSError(domain: "Waypo", code: 4, userInfo: [NSLocalizedDescriptionKey:
                "The saved configuration or its credentials could not be read."])
        }
        return try JSONDecoder().decode(TunnelConfiguration.self, from: data)
    }

    func saveConfiguration(_ config: TunnelConfiguration) throws {
        let data = SecretSealer(store: secrets).seal(try JSONEncoder().encode(config))
        defaults?.set(data, forKey: Keys.configuration)
        try writeMirror(data)
    }

    // MARK: - Profiles

    /// Loads the profile set, migrating a legacy single configuration into a
    /// "Default" profile on first read so nothing the user configured is lost.
    func loadProfileSet() -> ProfileSet {
        if var set = storedProfileSet() {
            // A dangling selection is repairable; the profiles are intact.
            if set.activeProfile == nil {
                set.activeProfileID = set.profiles[0].id
            }
            return set
        }
        let migrated = TunnelProfile(name: "Default", configuration: loadConfiguration())
        return ProfileSet(profiles: [migrated], activeProfileID: migrated.id)
    }

    func saveProfileSet(_ set: ProfileSet) throws {
        guard set.activeProfile != nil else {
            throw NSError(domain: "Waypo", code: 2, userInfo: [NSLocalizedDescriptionKey: "profile set has no active profile"])
        }
        // `load` falls back to a default when it cannot read what is stored.
        // Writing that fallback back would destroy the user's data.
        guard !hasUnreadableData else {
            throw NSError(domain: "Waypo", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "Saved profiles could not be read, so changes are not being saved."])
        }
        let oldReferences = storedReferences()
        let data = SecretSealer(store: secrets).seal(try JSONEncoder().encode(set))
        defaults?.set(data, forKey: Keys.profiles)
        // The provider extension still reads the single-configuration key;
        // mirror the active profile into it so the tunnel path is unchanged.
        try saveConfiguration(set.activeProfile!.configuration)
        // Drop secrets that nothing refers to any more.
        for reference in oldReferences.subtracting(storedReferences()) {
            secrets.remove(reference)
        }
    }

    /// Stored JSON with its secrets put back; nil when absent or a secret is missing.
    private func storedData(forKey key: String) -> Data? {
        defaults?.data(forKey: key).flatMap { SecretSealer(store: secrets).unseal($0) }
    }

    private func storedReferences() -> Set<String> {
        [Keys.profiles, Keys.configuration].reduce(into: Set<String>()) { result, key in
            if let data = defaults?.data(forKey: key) {
                result.formUnion(SecretSealer.references(in: data))
            }
        }
    }

    /// The persisted profile set, or nil when absent, unreadable, or empty.
    private func storedProfileSet() -> ProfileSet? {
        guard let data = storedData(forKey: Keys.profiles),
              let set = try? JSONDecoder().decode(ProfileSet.self, from: data),
              !set.profiles.isEmpty
        else { return nil }
        return set
    }

    /// True when something is stored but cannot be read back. Before the first
    /// profile save, the legacy single configuration is what has to be kept.
    private var hasUnreadableData: Bool {
        if defaults?.data(forKey: Keys.profiles) != nil {
            return storedProfileSet() == nil
        }
        guard defaults?.data(forKey: Keys.configuration) != nil else { return false }
        guard let legacy = storedData(forKey: Keys.configuration) else { return true }
        return (try? JSONDecoder().decode(TunnelConfiguration.self, from: legacy)) == nil
    }

    /// Also mirrors the configuration to a plain JSON file under the user's
    /// Application Support directory so the harness CLI (running outside the
    /// App Group sandbox) can read the same configuration. Only the real App
    /// Group suite mirrors; test suites must not touch the user's file.
    private func writeMirror(_ data: Data) throws {
        guard suiteName == TunnelStore.appGroupID else { return }
        let fileManager = FileManager.default
        guard let directory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Waypo", isDirectory: true) as URL?
        else { return }
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try data.write(to: directory.appendingPathComponent("tunnel-configuration.json"), options: .atomic)
    }

    // MARK: - Connection status mirror

    /// The app and the provider extension write the live status here so the
    /// widget can render it without loading the profile manager, which a
    /// widget process cannot do.
    func saveStatusMirror(_ rawValue: Int) {
        defaults?.set(rawValue, forKey: Keys.statusMirror)
    }

    func loadStatusMirror() -> Int? {
        defaults?.object(forKey: Keys.statusMirror) as? Int
    }

    private enum Keys {
        static let configuration = "tunnelConfiguration"
        static let profiles = "tunnelProfiles"
        static let statusMirror = "tunnelStatusMirror"
    }
}

// MARK: - Secrets

protocol SecretStore {
    func write(_ data: Data, for reference: String) throws
    func read(_ reference: String) -> Data?
    func remove(_ reference: String)
}

/// Keychain items shared with the extensions through the App Group.
struct KeychainSecretStore: SecretStore {
    private func query(_ reference: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "org.waypo.secrets",
            kSecAttrAccount as String: reference,
            kSecAttrAccessGroup as String: TunnelStore.appGroupID,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    func write(_ data: Data, for reference: String) throws {
        var item = query(reference)
        item[kSecValueData as String] = data
        // The tunnel can be started on demand while the device is locked.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        // The reference is a hash of the content, so a duplicate is identical.
        guard status == errSecSuccess || status == errSecDuplicateItem else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    func read(_ reference: String) -> Data? {
        var request = query(reference)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func remove(_ reference: String) {
        SecItemDelete(query(reference) as CFDictionary)
    }
}

/// Moves server secrets out of encoded JSON and back again.
struct SecretSealer {
    static let secretKeys = ["credentials", "uuid", "obfsPassword", "wgPrivateKey",
                             "wgPresharedKey", "shadowTLSPassword"]
    private static let referenceKey = "secretRef"

    let store: any SecretStore

    /// Returns the input unchanged if any secret cannot be stored.
    func seal(_ data: Data) -> Data {
        (try? transform(data) { server in
            var found: [String: Any] = [:]
            for key in Self.secretKeys {
                found[key] = server.removeValue(forKey: key)
            }
            guard !found.isEmpty else { return }
            let secret = try JSONSerialization.data(withJSONObject: found, options: .sortedKeys)
            let reference = SHA256.hash(data: secret).map { String(format: "%02x", $0) }.joined()
            try store.write(secret, for: reference)
            server[Self.referenceKey] = reference
        }) ?? data
    }

    /// Nil when a referenced secret is unavailable.
    func unseal(_ data: Data) -> Data? {
        try? transform(data) { server in
            guard let reference = server[Self.referenceKey] as? String else { return }
            guard let secret = store.read(reference),
                  let found = try JSONSerialization.jsonObject(with: secret) as? [String: Any]
            else { throw CocoaError(.fileReadUnknown) }
            server.merge(found) { _, stored in stored }
            server[Self.referenceKey] = nil
        }
    }

    static func references(in data: Data) -> Set<String> {
        var result: Set<String> = []
        _ = try? SecretSealer(store: KeychainSecretStore()).transform(data) { server in
            if let reference = server[referenceKey] as? String {
                result.insert(reference)
            }
        }
        return result
    }

    /// Applies `body` to every JSON object that describes a server.
    private func transform(_ data: Data, _ body: (inout [String: Any]) throws -> Void) throws -> Data {
        func visit(_ value: Any) throws -> Any {
            if let array = value as? [Any] {
                return try array.map(visit)
            }
            guard var object = value as? [String: Any] else { return value }
            for (key, child) in object {
                object[key] = try visit(child)
            }
            if object["host"] != nil, object["port"] != nil {
                try body(&object)
            }
            return object
        }
        let json = try JSONSerialization.jsonObject(with: data)
        return try JSONSerialization.data(withJSONObject: try visit(json))
    }
}
