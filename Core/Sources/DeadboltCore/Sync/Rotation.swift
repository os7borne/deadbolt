import CryptoKit
import Foundation

/// The next vault key, sealed to one remaining device's key-agreement key (ephemeral ECDH + HKDF + AES-GCM).
/// Only that device's private agreement key — in its Secure Enclave — can open it.
public struct KeyGrant: Codable, Equatable, Sendable {
    public let device: String
    public let ephemeral: Data
    public let sealed: Data

    static func info(_ device: String, _ epoch: UInt32) -> Data { Data("deadbolt/rotate/v1/\(device)/\(epoch)".utf8) }

    public static func make(_ key: VaultKey, for device: DeviceRecord) throws -> KeyGrant {
        let eph = P256.KeyAgreement.PrivateKey()
        let shared = try eph.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: device.agreementKey))
        let k = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: eph.publicKey.x963Representation, sharedInfo: info(device.id, key.epoch), outputByteCount: 32)
        var raw = withUnsafeBytes(of: key.epoch.bigEndian) { Data($0) }
        raw.append(key.keychainRepresentation)
        return KeyGrant(device: device.id, ephemeral: eph.publicKey.x963Representation,
                        sealed: try Envelope.seal(raw, key: k, epoch: key.epoch, context: "rotate/v1/grant"))
    }

    public func open(with keys: DeviceKeys) throws -> VaultKey {
        let epoch = try Envelope.epoch(of: sealed)
        let shared = try keys.sharedSecret(with: ephemeral)
        let k = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeral, sharedInfo: Self.info(device, epoch), outputByteCount: 32)
        let raw = try Envelope.open(sealed, key: k, context: "rotate/v1/grant")
        guard raw.count == 36, raw.prefix(4).reduce(UInt32(0), { $0 << 8 | UInt32($1) }) == epoch else { throw DeadboltError.malformed }
        return try VaultKey(epoch: epoch, rawBytes: raw.suffix(32))
    }
}

/// Sent in the OLD mailbox (sealed under the old key and signed) after a device is removed.
public struct RotatePayload: Codable, Equatable, Sendable {
    public let epoch: UInt32
    public let removed: String
    public let grants: [KeyGrant]
    /// The new key wrapped by the master password and by the recovery key, so every device can still unlock.
    public let wrapped: [WrappedVaultKey]

    public init(epoch: UInt32, removed: String, grants: [KeyGrant], wrapped: [WrappedVaultKey]) {
        self.epoch = epoch; self.removed = removed; self.grants = grants; self.wrapped = wrapped
    }
}

extension VaultFile {
    /// The vault-key epoch this file is sealed under (read from its wrapped keys, so no unlocking is needed).
    public var epoch: UInt32? { wrapped.first?.epoch }

    /// The same vault sealed under a new key, with that key's wrapped copies.
    public static func rekeyed(_ vault: Vault, key: VaultKey, wrapped: [WrappedVaultKey]) throws -> VaultFile {
        guard !wrapped.isEmpty, wrapped.allSatisfy({ $0.epoch == key.epoch }) else { throw DeadboltError.malformed }
        var file = VaultFile(format: format, wrapped: wrapped, sealedVault: Data())
        try file.update(vault, key: key)
        return file
    }
}

/// Everything needed to finish a key rotation after a crash or a lost connection. Written to disk BEFORE anything
/// changes, so the removing device can always finish the job: the other devices only learn the new key from the
/// announcement, and the new mailbox must exist and list them first. Holds no plaintext key: the announcement is sealed
/// under the old key and signed, and the file is the vault under the new key, wrapped by the master password and the
/// recovery key.
public struct RotationJournal: Codable, Equatable, Sendable {
    public struct Member: Codable, Equatable, Sendable {
        public let id: String
        public let signingKey: Data
        public init(id: String, signingKey: Data) { self.id = id; self.signingKey = signingKey }
    }

    public let removed: String
    public let oldMailbox: String
    public let newMailbox: String
    public let members: [Member]
    public let announcement: SyncMessage
    public let file: VaultFile
    /// True once the relay accepted the announcement (it accepts only ONE per mailbox, so this is the moment this
    /// device's key wins if another device removed someone at the same time).
    public var announced = false

    public init(removed: String, oldMailbox: String, newMailbox: String, members: [Member], announcement: SyncMessage, file: VaultFile) {
        self.removed = removed; self.oldMailbox = oldMailbox; self.newMailbox = newMailbox
        self.members = members; self.announcement = announcement; self.file = file
    }

    /// The vault-key epoch this rotation moves to.
    public var epoch: UInt32? { file.epoch }

    public enum Step: Equatable, Sendable {
        /// Crashed before the local re-seal and before the announcement was confirmed: announce, then write `file`
        /// and ask for the master password (the Face ID copy of the key is the old one).
        case announceThenCommit
        /// The announcement went out but the local vault was never re-sealed: write `file`, ask for the master password.
        case commitLocally
        /// The local vault is on the new key; only the announcement is unconfirmed.
        case announceOnly
        /// Already past this rotation (or the journal is damaged): drop it.
        case discard
    }

    /// What to do now, given the epoch of the vault file on disk.
    public func step(storedEpoch: UInt32) -> Step {
        guard let target = epoch else { return .discard }
        if storedEpoch + 1 == target { return announced ? .commitLocally : .announceThenCommit }
        if storedEpoch == target { return announced ? .discard : .announceOnly }
        return .discard
    }
}
