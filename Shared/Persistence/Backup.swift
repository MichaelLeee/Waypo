import CommonCrypto
import CryptoKit
import Foundation

/// A password-encrypted copy of every profile, including server secrets.
enum Backup {
    private static let magic = Data("WAYPOBK1".utf8)
    private static let saltLength = 16
    static let minimumPasswordLength = 8

    static func seal(_ set: ProfileSet, password: String) throws -> Data {
        var generator = SystemRandomNumberGenerator()
        let salt = Data((0..<saltLength).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        let box = try AES.GCM.seal(JSONEncoder().encode(set), using: key(password, salt: salt))
        guard let sealed = box.combined else { throw CocoaError(.fileWriteUnknown) }
        return magic + salt + sealed
    }

    /// Throws for a wrong password, a damaged file, or a file of another kind.
    static func open(_ data: Data, password: String) throws -> ProfileSet {
        guard data.prefix(magic.count) == magic, data.count > magic.count + saltLength else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let salt = data.dropFirst(magic.count).prefix(saltLength)
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(magic.count + saltLength))
        let plain = try AES.GCM.open(box, using: key(password, salt: Data(salt)))
        return try JSONDecoder().decode(ProfileSet.self, from: plain)
    }

    /// PBKDF2, deliberately slow so passwords are costly to guess.
    private static func key(_ password: String, salt: Data) throws -> SymmetricKey {
        var derived = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { bytes in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count,
                bytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000,
                &derived, derived.count)
        }
        guard status == kCCSuccess else { throw CocoaError(.coderInvalidValue) }
        return SymmetricKey(data: derived)
    }
}
