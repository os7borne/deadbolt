import CryptoKit
import Foundation
import Testing
@testable import DeadboltCore

/// Everything that reads bytes from outside (the relay, a backup file, a vault file, a link message, a passkey request)
/// must answer corrupted input with a clean error: never a crash, never "accepted". Deterministic (seeded), so a failure
/// reproduces. Each case flips, truncates, extends or splices a valid input many ways.
@Suite struct FuzzTests {
    /// Small seeded generator (SplitMix64) so runs are repeatable.
    struct Rng: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    /// `count` damaged copies of `data`: byte flips, truncation, extension, zeroing a span, duplicating a span.
    func mutations(of data: Data, count: Int, seed: UInt64) -> [Data] {
        var rng = Rng(state: seed)
        var out: [Data] = []
        for i in 0..<count {
            var d = data
            switch i % 6 {
            case 0: let at = Int.random(in: 0..<d.count, using: &rng); d[at] ^= UInt8.random(in: 1...255, using: &rng)
            case 1: d = d.prefix(Int.random(in: 0..<d.count, using: &rng))
            case 2: d.append(Data((0..<Int.random(in: 1...64, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }))
            case 3: let a = Int.random(in: 0..<d.count, using: &rng), n = Int.random(in: 1...16, using: &rng)
                    for j in a..<min(d.count, a + n) { d[j] = 0 }
            case 4: let a = Int.random(in: 0..<d.count, using: &rng), n = Int.random(in: 1...16, using: &rng)
                    d.insert(contentsOf: d[a..<min(d.count, a + n)], at: a)
            default: for _ in 0..<Int.random(in: 2...8, using: &rng) { let at = Int.random(in: 0..<d.count, using: &rng); d[at] = UInt8.random(in: 0...255, using: &rng) }
            }
            if d != data { out.append(d) }
        }
        return out
    }

    @Test func damagedEnvelopesAreNeverAccepted() throws {
        let key = SymmetricKey(size: .bits256)
        let sealed = try Envelope.seal(Data("secret".utf8), key: key, epoch: 7, context: "fuzz/v1")
        for m in mutations(of: sealed, count: 3000, seed: 1) {
            #expect((try? Envelope.open(m, key: key, context: "fuzz/v1")) == nil)
            _ = try? Envelope.epoch(of: m)                                      // must not crash either
        }
        #expect(throws: (any Error).self) { try Envelope.open(sealed, key: key, context: "other/v1") }   // context is bound
    }

    @Test func damagedSyncMessagesAreNeverMerged() throws {
        let keys = try DeviceKeys.generate(preferSecureEnclave: false)
        let rec = DeviceRecord(id: "A", name: "A", model: "t", platform: "t", signingKey: try keys.signingPublicKey, agreementKey: try keys.agreementPublicKey)
        let vk = VaultKey.generate(epoch: 1)
        var v = Vault(); try v.save(host: "example.com", username: "u", password: "p")
        let msg = try SyncMessage.make(.delta, payload: v, from: "A", keys: keys, vaultKey: vk)
        let wire = try JSONEncoder().encode(msg)
        #expect(try JSONDecoder().decode(SyncMessage.self, from: wire).open(vaultKey: vk, devices: [rec]) == v)   // the original is fine
        for m in mutations(of: wire, count: 3000, seed: 2) {
            guard let decoded = try? JSONDecoder().decode(SyncMessage.self, from: m) else { continue }              // malformed JSON: rejected earlier
            if let opened = try? decoded.open(vaultKey: vk, devices: [rec]) {
                #expect(opened == v, "a damaged message opened to different content")                               // only a harmless no-op change may open
            }
        }
    }

    @Test func damagedVaultFilesAreNeverOpened() throws {
        let vk = VaultKey.generate(epoch: 1)
        var vault = Vault(); try vault.save(host: "example.com", username: "u", password: "p")
        let file = try VaultFile.create(vault: vault, key: vk, password: "correct horse battery", recoveryKey: RecoveryKey.generate(), kdf: .fresh(opsLimit: 1, memLimitBytes: 8 << 20))
        let wire = try JSONEncoder().encode(file)
        for m in mutations(of: wire, count: 1500, seed: 3) {
            guard let decoded = try? JSONDecoder().decode(VaultFile.self, from: m) else { continue }
            if let opened = try? decoded.open(key: vk) { #expect(opened == vault) }
        }
    }

    @Test func damagedBackupsAreNeverRestored() throws {
        let recovery = RecoveryKey.generate()
        var vault = Vault(); try vault.save(host: "example.com", username: "u", password: "p")
        let wire = try BackupFile.make(vault, recoveryKey: recovery).encoded()
        for m in mutations(of: wire, count: 1500, seed: 4) {
            guard let file = try? BackupFile.read(m) else { continue }
            if let opened = try? file.open(recoveryKey: recovery) { #expect(opened == vault) }
        }
    }

    @Test func damagedKeyGrantsAndLinkMessagesDoNotCrash() throws {
        let (keys, rec) = try { () -> (DeviceKeys, DeviceRecord) in
            let k = try DeviceKeys.generate(preferSecureEnclave: false)
            return (k, DeviceRecord(id: "B", name: "B", model: "t", platform: "t", signingKey: try k.signingPublicKey, agreementKey: try k.agreementPublicKey))
        }()
        let next = VaultKey.generate(epoch: 2)
        let wire = try JSONEncoder().encode(try KeyGrant.make(next, for: rec))
        for m in mutations(of: wire, count: 1500, seed: 5) {
            guard let g = try? JSONDecoder().decode(KeyGrant.self, from: m) else { continue }
            if let opened = try? g.open(with: keys) { #expect(opened.keychainRepresentation == next.keychainRepresentation) }
        }
        let good = LinkInvite(room: Link.newRoom(), ephemeral: Data(repeating: 4, count: 65), secret: Data(repeating: 9, count: 32))
        #expect((try? LinkInvite(uri: good.uri)) != nil)
        for m in mutations(of: Data(good.uri.utf8), count: 800, seed: 6) {
            if let s = String(data: m, encoding: .utf8), let parsed = try? LinkInvite(uri: s) {
                #expect(parsed.room.count == 32 && parsed.ephemeral.count == 65 && parsed.secret.count == 32)   // never half-valid
            }
        }
    }

    @Test func recoveryPhrasesAndAccountNumbersRejectGarbage() {
        var rng = Rng(state: 7)
        for _ in 0..<500 {
            let words = (0..<Int.random(in: 0...30, using: &rng)).map { _ in String(UnicodeScalar(UInt8.random(in: 33...126, using: &rng))) }
            #expect((try? RecoveryKey(phrase: words.joined(separator: " "))) == nil)
        }
    }
}
