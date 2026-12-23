import Foundation

/// The relay refuses any message over ~1.5 MB (`MAX_BODY` in `relay/src/index.js`; each message is also stored base64-encoded in a
/// Durable Object row that must stay under 2 MB). A snapshot of a big vault, or the changes from a big import, can pass that,
/// so a delta or snapshot is split into several messages. Merging is commutative, associative and idempotent, so the receiver just
/// merges each piece as it arrives, in any order, and a retry that resends pieces is harmless.
extension Vault {
    /// Plain (unsealed, unencoded) JSON bytes per piece. Sealing and base64 add about a third, so a piece stays well under 1.5 MB.
    public static let syncPieceBytes = 800_000

    /// `self` as one or more vaults that merge back into `self`. Vault-level fields (tombstones, devices, recovery phrase,
    /// account number, generator, clocks) travel in the first piece; items are packed in order until a piece is full.
    /// One oversized item still gets a piece of its own.
    public func syncPieces(maxBytes: Int = Vault.syncPieceBytes) throws -> [Vault] {
        let enc = JSONEncoder.deadbolt
        if try enc.encode(self).count <= maxBytes { return [self] }

        var first = self
        first.logins = []; first.passkeys = []; first.cards = []; first.identities = []; first.notes = []
        var empty = Vault(); empty.schema = schema
        let emptySize = try enc.encode(empty).count

        var pieces: [Vault] = []
        var cur = first
        var size = try enc.encode(first).count
        var count = 0

        func place<T: Encodable>(_ items: [T], _ path: WritableKeyPath<Vault, [T]>) throws {
            for item in items {
                let bytes = try enc.encode(item).count + 1
                if count > 0, size + bytes > maxBytes {
                    pieces.append(cur)
                    cur = empty; size = emptySize; count = 0
                }
                cur[keyPath: path].append(item)
                size += bytes; count += 1
            }
        }
        try place(logins, \.logins)
        try place(passkeys, \.passkeys)
        try place(cards, \.cards)
        try place(identities, \.identities)
        try place(notes, \.notes)
        pieces.append(cur)
        return pieces
    }
}

extension SyncMessage {
    /// One message per piece of `payload` (see `Vault.syncPieces`); a payload that fits makes exactly one, as before.
    public static func makeAll(_ kind: Kind, payload: Vault, from device: String, keys: DeviceKeys, vaultKey: VaultKey,
                               maxBytes: Int = Vault.syncPieceBytes) throws -> [SyncMessage] {
        try payload.syncPieces(maxBytes: maxBytes).map { try make(kind, payload: $0, from: device, keys: keys, vaultKey: vaultKey) }
    }
}
